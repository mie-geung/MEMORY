package post

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"time"
)

type blobInfo struct {
	ID     string `json:"id"`
	Size   int64  `json:"size"`
	SHA256 []byte `json:"sha256"`
}

// createBlob은 올릴 자리를 잡는다. 내용은 PUT으로 보낸다.
func (s *Server) createBlob(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	var in blobInfo
	if err := decode(body, &in); err != nil {
		return nil, err
	}
	if in.Size <= 0 || len(in.SHA256) != sha256.Size {
		return nil, errBadRequest
	}
	if in.Size > maxBlob {
		return nil, errTooLarge
	}
	if err := s.checkDisk(); err != nil {
		return nil, err
	}
	ctx := r.Context()
	out := created{ID: newID()}
	return out, s.txAs(ctx, c, func(tx *sql.Tx) error {
		var stored int64
		var count int
		if err := tx.QueryRowContext(ctx, "SELECT coalesce(sum(size), 0), count(*) FROM blobs WHERE owner = ?", c.uid).Scan(&stored, &count); err != nil {
			return err
		}
		if stored+in.Size > maxStored || count >= maxBlobs {
			return errStorageFull
		}
		_, err := tx.ExecContext(ctx, "INSERT INTO blobs (id, owner, size, sha256, created_at) VALUES (?, ?, ?, ?, ?)",
			out.ID, c.uid, in.Size, in.SHA256, s.now().Unix())
		return err
	})
}

// checkDisk는 디스크가 거의 찼으면 새로 맡는 일을 거절한다.
// 받았음과 지우기는 자리를 비우는 일이라 막지 않는다.
func (s *Server) checkDisk() error {
	free, err := s.diskFree()
	if err == nil && free < minDiskFree {
		s.log.Error("disk is almost full: new mail refused")
		err = errServerFull
	}
	return err
}

// startUpload은 한 사람이 동시에 올리는 수를 막는다. 올리는 중인 파일은 200MB에 세지 않기 때문이다.
func (s *Server) startUpload(uid string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.uploads[uid] >= uploadsAtOnce {
		return tooMany(time.Minute)
	}
	s.uploads[uid]++
	return nil
}

func (s *Server) endUpload(uid string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.uploads[uid]--; s.uploads[uid] == 0 {
		delete(s.uploads, uid)
	}
}

func (s *Server) putBlob(w http.ResponseWriter, r *http.Request) {
	if err := s.storeBlob(w, r); err != nil {
		s.fail(w, r, err)
		return
	}
	reply(w, http.StatusOK, nil)
}

// storeBlob은 본문을 메모리에 모으지 않고 파일로 받는다.
// 파일을 디스크에 다 쓴 뒤에만 DB에 '있음'으로 적는다. 도중에 꺼지면 reconcile이 파일을 지운다.
func (s *Server) storeBlob(w http.ResponseWriter, r *http.Request) error {
	sg, err := s.authenticate(r)
	if err != nil {
		return err
	}
	id, err := pathID(r, "id")
	if err != nil {
		return err
	}
	ctx := r.Context()
	var size int64
	var hash []byte
	var ready bool
	err = s.db.QueryRowContext(ctx, "SELECT size, sha256, ready FROM blobs WHERE id = ? AND owner = ?", id, sg.uid).
		Scan(&size, &hash, &ready)
	if errors.Is(err, sql.ErrNoRows) {
		return errNotFound
	}
	if err != nil {
		return err
	}
	// 서명한 해시가 자리를 잡을 때 말한 해시와 같아야 한다.
	if !bytes.Equal(hash, sg.bodyHash) || (r.ContentLength >= 0 && r.ContentLength != size) {
		return errMismatch
	}
	if err := s.startUpload(sg.uid); err != nil {
		return err
	}
	defer s.endUpload(sg.uid)
	body := http.MaxBytesReader(w, r.Body, size)
	if ready {
		// 답을 못 받아 다시 보낸 것이다. 끝까지 읽어야 휴대폰이 답을 받는다.
		_, err := io.Copy(io.Discard, body)
		return err
	}
	if err := s.checkDisk(); err != nil {
		return err
	}

	tmp, err := os.CreateTemp(filepath.Join(s.dir, "blobs"), "up-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	defer tmp.Close()
	sum := sha256.New()
	n, err := io.Copy(io.MultiWriter(tmp, sum), body)
	if err != nil {
		return err
	}
	if n != size || !bytes.Equal(sum.Sum(nil), hash) {
		return errMismatch
	}
	// 여기부터는 휴대폰이 끊어도 끝까지 한다. 파일만 남고 DB에 없는 일을 막는다.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 30*time.Second)
	defer cancel()
	if err := tmp.Sync(); err != nil {
		return err
	}
	if err := os.Rename(tmp.Name(), s.blobPath(id)); err != nil {
		return err
	}
	if err := syncPath(filepath.Join(s.dir, "blobs")); err != nil {
		return err
	}
	res, err := s.db.ExecContext(ctx, "UPDATE blobs SET ready = 1 WHERE id = ?", id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		// 올리는 사이에 지워졌다(모두 지우기 등).
		s.removeFiles([]string{id})
		return errNotFound
	}
	return nil
}

func (s *Server) sendFile(w http.ResponseWriter, r *http.Request, id string) (any, error) {
	f, err := os.Open(s.blobPath(id))
	if os.IsNotExist(err) {
		return nil, errNotFound // 방금 지워졌다.
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	w.Header().Set("Content-Type", "application/octet-stream")
	http.ServeContent(w, r, "", time.Time{}, f)
	return written, nil
}

// getBlob은 이 꾸러미가 든 우편을 아직 확인하지 않은 사람에게만 준다.
func (s *Server) getBlob(w http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	id, err := pathID(r, "id")
	if err != nil {
		return nil, err
	}
	mine, err := exists(r.Context(), s.db, "messages WHERE blob = ? AND recipient = ?", id, c.uid)
	if err != nil {
		return nil, err
	}
	if !mine {
		return nil, errNotFound
	}
	return s.sendFile(w, r, id)
}

// ownBlob은 [uid]가 다 올린 꾸러미인지 본다.
func ownBlob(ctx context.Context, tx *sql.Tx, id, uid string) error {
	if !validID(id) {
		return errBadRequest
	}
	ok, err := exists(ctx, tx, "blobs WHERE id = ? AND owner = ? AND ready = 1", id, uid)
	if err == nil && !ok {
		return errNotFound
	}
	return err
}

type envelope struct {
	To     string `json:"to"`
	Sealed []byte `json:"sealed"`
}

// sendMessages는 받는 사람마다 봉투를 우편함에 넣는다.
// 전하지 못한 까닭(친구가 아님, 차단, 우편함이 가득 참)은 구별해서 말하지 않는다.
func (s *Server) sendMessages(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	var in struct {
		Mid       string     `json:"mid"`
		Blob      string     `json:"blob"`
		Quiet     bool       `json:"quiet"`
		Envelopes []envelope `json:"envelopes"`
	}
	if err := decode(body, &in); err != nil {
		return nil, err
	}
	if !validID(in.Mid) || len(in.Envelopes) == 0 || len(in.Envelopes) > maxRecipients {
		return nil, errBadRequest
	}
	seen := map[string]bool{}
	for _, e := range in.Envelopes {
		if !validID(e.To) || e.To == c.uid || seen[e.To] || len(e.Sealed) == 0 {
			return nil, errBadRequest
		}
		if len(e.Sealed) > maxEnvelope {
			return nil, errTooLarge
		}
		seen[e.To] = true
	}

	ctx := r.Context()
	results := map[string]string{}
	var arrived []string
	err := s.txAs(ctx, c, func(tx *sql.Tx) error {
		var fresh []envelope
		for _, e := range in.Envelopes {
			again, err := exists(ctx, tx, "sent WHERE sender = ? AND mid = ? AND recipient = ?", c.uid, in.Mid, e.To)
			if err != nil {
				return err
			}
			if again {
				results[e.To] = "sent"
				continue
			}
			ok, err := exists(ctx, tx, `friends WHERE uid = ?1 AND friend = ?2
				AND NOT EXISTS (SELECT 1 FROM blocks
					WHERE (uid = ?1 AND blocked = ?2) OR (uid = ?2 AND blocked = ?1))
				AND (SELECT count(*) FROM messages
					WHERE kind = 'envelope' AND sender = ?1 AND recipient = ?2) < ?3`, c.uid, e.To, maxWaiting)
			if err != nil {
				return err
			}
			if !ok {
				results[e.To] = "undelivered"
				continue
			}
			fresh = append(fresh, e)
		}
		if len(fresh) == 0 {
			return nil
		}
		if err := s.checkDisk(); err != nil {
			return err
		}
		if err := s.spend(ctx, tx, c.uid, "send", 1, sendsPerDay); err != nil {
			return err
		}
		blob := sql.NullString{String: in.Blob, Valid: in.Blob != ""}
		if blob.Valid {
			if err := ownBlob(ctx, tx, in.Blob, c.uid); err != nil {
				return err
			}
		}
		now := s.now().Unix()
		for _, e := range fresh {
			if _, err := tx.ExecContext(ctx, `INSERT INTO messages (kind, mid, sender, recipient, sealed, blob, created_at)
				VALUES ('envelope', ?, ?, ?, ?, ?, ?)`, in.Mid, c.uid, e.To, e.Sealed, blob, now); err != nil {
				return err
			}
			if _, err := tx.ExecContext(ctx, "INSERT INTO sent (sender, mid, recipient, sent_at) VALUES (?, ?, ?, ?)",
				c.uid, in.Mid, e.To, now); err != nil {
				return err
			}
			results[e.To] = "sent"
			arrived = append(arrived, e.To)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if !in.Quiet {
		for _, uid := range arrived {
			s.queuePush(uid, NewsPhoto)
		}
	}
	return map[string]any{"results": results}, nil
}

type mail struct {
	ID     string    `json:"id"`
	Kind   string    `json:"kind"`
	Mid    string    `json:"mid"`
	From   string    `json:"from"`
	Sealed []byte    `json:"sealed"`
	Blob   *blobInfo `json:"blob,omitempty"`
	At     int64     `json:"at"`
}

// inbox는 오래된 것부터 준다. more가 true면 마지막 id를 after에 넣어 다시 묻는다.
func (s *Server) inbox(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	var after int64
	if v := r.URL.Query().Get("after"); v != "" {
		var err error
		if after, err = strconv.ParseInt(v, 10, 64); err != nil {
			return nil, errBadRequest
		}
	}
	rows, err := s.db.QueryContext(r.Context(), `SELECT m.id, m.kind, m.mid, m.sender, m.sealed, m.created_at,
			b.id, b.size, b.sha256
		FROM messages m LEFT JOIN blobs b ON b.id = m.blob
		WHERE m.recipient = ? AND m.id > ? ORDER BY m.id LIMIT ?`, c.uid, after, inboxPage+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []mail{}
	for rows.Next() {
		var m mail
		var blob sql.NullString
		var size sql.NullInt64
		var hash []byte
		if err := rows.Scan(&m.ID, &m.Kind, &m.Mid, &m.From, &m.Sealed, &m.At, &blob, &size, &hash); err != nil {
			return nil, err
		}
		if blob.Valid {
			m.Blob = &blobInfo{ID: blob.String, Size: size.Int64, SHA256: hash}
		}
		items = append(items, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	more := len(items) > inboxPage
	if more {
		items = items[:inboxPage]
	}
	return map[string]any{"items": items, "more": more}, nil
}

// ack는 봉투를 지운다. 이미 지웠거나 남의 것이어도 똑같이 답한다.
func (s *Server) ack(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil {
		return nil, errNotFound
	}
	ctx := r.Context()
	var gone []string
	err = s.txAs(ctx, c, func(tx *sql.Tx) error {
		blobs, err := column(ctx, tx, "SELECT coalesce(blob, '') FROM messages WHERE id = ? AND recipient = ?", id, c.uid)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, "DELETE FROM messages WHERE id = ? AND recipient = ?", id, c.uid); err != nil {
			return err
		}
		gone, err = dropUnused(ctx, tx, blobs)
		return err
	})
	if err == nil {
		s.removeFiles(gone)
	}
	return nil, err
}

type blobRef struct {
	Blob string `json:"blob"`
}

func (s *Server) createLink(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	var in blobRef
	if err := decode(body, &in); err != nil {
		return nil, err
	}
	ctx := r.Context()
	out := created{ID: newID(), ExpiresAt: s.now().Add(linkAge).Unix()}
	return out, s.txAs(ctx, c, func(tx *sql.Tx) error {
		if err := ownBlob(ctx, tx, in.Blob, c.uid); err != nil {
			return err
		}
		if err := s.checkDisk(); err != nil {
			return err
		}
		if err := s.spend(ctx, tx, c.uid, "send", 1, sendsPerDay); err != nil {
			return err
		}
		_, err := tx.ExecContext(ctx, "INSERT INTO links (id, owner, blob, expires_at) VALUES (?, ?, ?, ?)",
			out.ID, c.uid, in.Blob, out.ExpiresAt)
		return err
	})
}

func (s *Server) deleteLink(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	id, err := pathID(r, "id")
	if err != nil {
		return nil, err
	}
	ctx := r.Context()
	var gone []string
	err = s.txAs(ctx, c, func(tx *sql.Tx) error {
		blobs, err := column(ctx, tx, "SELECT blob FROM links WHERE id = ? AND owner = ?", id, c.uid)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, "DELETE FROM links WHERE id = ? AND owner = ?", id, c.uid); err != nil {
			return err
		}
		gone, err = dropUnused(ctx, tx, blobs)
		return err
	})
	if err == nil {
		s.removeFiles(gone)
	}
	return nil, err
}

// getLinkBlob은 링크를 아는 앱 사용자에게 준다. 지운 링크와 끝난 링크는 똑같이 '끝남'이다.
func (s *Server) getLinkBlob(w http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	if r.Method != http.MethodGet {
		return nil, errBadRequest // GET 주소는 HEAD도 받는다. 받지도 않고 횟수만 쓰게 하지 않는다.
	}
	id, err := pathID(r, "id")
	if err != nil {
		return nil, err
	}
	var blob string
	err = s.db.QueryRowContext(r.Context(), `UPDATE links SET downloads = downloads + 1
		WHERE id = ?1 AND expires_at > ?2 AND downloads < ?3
			AND NOT EXISTS (SELECT 1 FROM blocks WHERE uid = links.owner AND blocked = ?4)
		RETURNING blob`, id, s.now().Unix(), maxDownloads, c.uid).Scan(&blob)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errEnded
	}
	if err != nil {
		return nil, err
	}
	r.Header.Del("Range") // 한 번에 한 번씩 세려고 나눠 받기를 막는다.
	return s.sendFile(w, r, blob)
}

// createReport는 운영자만 열 수 있게 잠긴 신고를 맡는다. 신고한 사람은 DB에 적지 않는다.
func (s *Server) createReport(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	sealed, err := readSealed(body, maxReport)
	if err != nil {
		return nil, err
	}
	var in blobRef
	if err := decode(body, &in); err != nil {
		return nil, err
	}
	if err := s.checkDisk(); err != nil {
		return nil, err
	}
	ctx := r.Context()
	return nil, s.txAs(ctx, c, func(tx *sql.Tx) error {
		if err := s.spend(ctx, tx, c.uid, "report", 1, reportsPerDay); err != nil {
			return err
		}
		blob := sql.NullString{String: in.Blob, Valid: in.Blob != ""}
		if blob.Valid {
			if err := ownBlob(ctx, tx, in.Blob, c.uid); err != nil {
				return err
			}
			var size int64
			if err := tx.QueryRowContext(ctx, "UPDATE blobs SET owner = '' WHERE id = ? RETURNING size", in.Blob).Scan(&size); err != nil {
				return err
			}
			if err := s.spend(ctx, tx, c.uid, "report-bytes", size, reportBytesPerDay); err != nil {
				return err
			}
		}
		_, err := tx.ExecContext(ctx, "INSERT INTO reports (id, sealed, blob, created_at) VALUES (?, ?, ?, ?)",
			newID(), sealed, blob, s.now().Unix())
		return err
	})
}
