package post

import (
	"context"
	"database/sql"
	"errors"
	"net/http"
	"time"
)

type sealedBody struct {
	Sealed []byte `json:"sealed"`
}

func readSealed(body []byte, limit int) ([]byte, error) {
	var in sealedBody
	if err := decode(body, &in); err != nil {
		return nil, err
	}
	if len(in.Sealed) == 0 {
		return nil, errBadRequest
	}
	if len(in.Sealed) > limit {
		return nil, errTooLarge
	}
	return in.Sealed, nil
}

type created struct {
	ID        string `json:"id"`
	ExpiresAt int64  `json:"expires_at,omitempty"`
}

func (s *Server) createInvite(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	sealed, err := readSealed(body, maxIntro)
	if err != nil {
		return nil, err
	}
	if err := s.checkDisk(); err != nil {
		return nil, err
	}
	ctx := r.Context()
	out := created{ID: newID(), ExpiresAt: s.now().Add(inviteAge).Unix()}
	return out, s.txAs(ctx, c, func(tx *sql.Tx) error {
		if err := s.spend(ctx, tx, c.uid, "invite", 1, invitesPerDay); err != nil {
			return err
		}
		_, err := tx.ExecContext(ctx, "INSERT INTO invites (id, owner, sealed, expires_at) VALUES (?, ?, ?, ?)",
			out.ID, c.uid, sealed, out.ExpiresAt)
		return err
	})
}

type invite struct {
	owner      string
	sealed     []byte
	acceptedBy string
}

// openInvite는 [c]가 아직 쓸 수 있는 초대만 준다. 막힌 사람에게는 끝난 초대로 보인다.
func (s *Server) openInvite(ctx context.Context, q querier, id string, c caller) (invite, error) {
	var in invite
	var expires int64
	err := q.QueryRowContext(ctx,
		"SELECT owner, sealed, coalesce(accepted_by, ''), expires_at FROM invites WHERE id = ?", id).
		Scan(&in.owner, &in.sealed, &in.acceptedBy, &expires)
	if errors.Is(err, sql.ErrNoRows) {
		return in, errEnded // 끝난 초대는 곧 지우므로 없는 것과 구별할 수 없다.
	}
	if err != nil {
		return in, err
	}
	if in.acceptedBy == c.uid {
		return in, nil
	}
	if in.acceptedBy != "" || expires <= s.now().Unix() {
		return in, errEnded
	}
	blocked, err := exists(ctx, q, "blocks WHERE uid = ? AND blocked = ?", in.owner, c.uid)
	if err == nil && blocked {
		err = errEnded
	}
	return in, err
}

func (s *Server) getInvite(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	id, err := pathID(r, "id")
	if err != nil {
		return nil, err
	}
	in, err := s.openInvite(r.Context(), s.db, id, c)
	if err != nil {
		return nil, err
	}
	return struct {
		Owner  string `json:"owner"`
		Sealed []byte `json:"sealed"`
	}{in.owner, in.sealed}, nil
}

// acceptInvite는 서로 친구로 만들고, 받은 사람의 잠긴 소개를 초대한 사람의 우편함에 넣는다.
func (s *Server) acceptInvite(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	id, err := pathID(r, "id")
	if err != nil {
		return nil, err
	}
	sealed, err := readSealed(body, maxIntro)
	if err != nil {
		return nil, err
	}
	ctx := r.Context()
	var owner string
	err = s.txAs(ctx, c, func(tx *sql.Tx) error {
		in, err := s.openInvite(ctx, tx, id, c)
		if err != nil {
			return err
		}
		if in.owner == c.uid {
			return errOwnInvite
		}
		friends, err := exists(ctx, tx, "friends WHERE uid = ? AND friend = ?", c.uid, in.owner)
		if err != nil {
			return err
		}
		if in.acceptedBy == c.uid {
			if friends {
				return nil // 답을 못 받아 다시 보낸 것이다.
			}
			return errEnded
		}
		// 차단해도 친구 줄은 남아 있으므로 차단을 먼저 본다.
		blocked, err := exists(ctx, tx, "blocks WHERE uid = ? AND blocked = ?", c.uid, in.owner)
		if err != nil {
			return err
		}
		if blocked {
			return errYouBlocked
		}
		if friends {
			return errFriends
		}
		// 다시 보낸 것과 이미 친구인 것은 새로 쌓이지 않으므로 그 뒤에 본다.
		if err := s.checkDisk(); err != nil {
			return err
		}
		for _, uid := range []string{c.uid, in.owner} {
			var n int
			if err := tx.QueryRowContext(ctx, "SELECT count(*) FROM friends WHERE uid = ?", uid).Scan(&n); err != nil {
				return err
			}
			if n >= maxPeople {
				return errTooManyPpl
			}
		}
		if _, err := tx.ExecContext(ctx, "UPDATE invites SET accepted_by = ? WHERE id = ?", c.uid, id); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, "INSERT INTO friends (uid, friend) VALUES (?1, ?2), (?2, ?1)", c.uid, in.owner); err != nil {
			return err
		}
		owner = in.owner
		_, err = tx.ExecContext(ctx, `INSERT INTO messages (kind, mid, sender, recipient, sealed, created_at)
			VALUES ('accept', ?, ?, ?, ?, ?)`, id, c.uid, in.owner, sealed, s.now().Unix())
		return err
	})
	if err == nil && owner != "" {
		s.queuePush(owner, NewsFriend)
	}
	return nil, err
}

func (s *Server) deleteFriend(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	return s.part(r, c, "", func(ctx context.Context, tx *sql.Tx, other string) error {
		_, err := tx.ExecContext(ctx, `DELETE FROM friends
			WHERE (uid = ?1 AND friend = ?2) OR (uid = ?2 AND friend = ?1)`, c.uid, other)
		return err
	})
}

// putBlock은 친구 줄과 수락 글을 남겨 둔다. 차단을 풀면 다시 친구다.
func (s *Server) putBlock(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	return s.part(r, c, "accept", func(ctx context.Context, tx *sql.Tx, other string) error {
		var n int
		if err := tx.QueryRowContext(ctx, "SELECT count(*) FROM blocks WHERE uid = ? AND blocked <> ?", c.uid, other).Scan(&n); err != nil {
			return err
		}
		if n >= maxPeople {
			return errTooManyPpl
		}
		_, err := tx.ExecContext(ctx, "INSERT INTO blocks (uid, blocked) VALUES (?, ?) ON CONFLICT DO NOTHING", c.uid, other)
		return err
	})
}

// part는 [do]로 사이를 끊고, 둘 사이에 아직 전하지 않은 우편을 [keep] 종류만 빼고 지운다.
func (s *Server) part(r *http.Request, c caller, keep string, do func(context.Context, *sql.Tx, string) error) (any, error) {
	other, err := pathID(r, "uid")
	if err != nil {
		return nil, err
	}
	if other == c.uid {
		return nil, errBadRequest
	}
	ctx := r.Context()
	var gone []string
	err = s.txAs(ctx, c, func(tx *sql.Tx) error {
		if err := do(ctx, tx, other); err != nil {
			return err
		}
		const between = "kind <> ?3 AND ((sender = ?1 AND recipient = ?2) OR (sender = ?2 AND recipient = ?1))"
		blobs, err := column(ctx, tx, "SELECT DISTINCT blob FROM messages WHERE blob IS NOT NULL AND "+between, c.uid, other, keep)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, "DELETE FROM messages WHERE "+between, c.uid, other, keep); err != nil {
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

func (s *Server) deleteBlock(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	other, err := pathID(r, "uid")
	if err != nil {
		return nil, err
	}
	_, err = s.db.ExecContext(r.Context(), "DELETE FROM blocks WHERE uid = ? AND blocked = ?", c.uid, other)
	return nil, err
}

type push struct {
	uid  string
	news News
}

// queuePush는 알림을 줄에 세운다. 줄이 꽉 차면 버린다. 앱을 열면 어차피 우편함을 본다.
func (s *Server) queuePush(uid string, news News) {
	select {
	case s.pushes <- push{uid, news}:
	default:
		s.log.Error("push queue is full")
	}
}

func (s *Server) push() {
	defer close(s.pushed)
	for p := range s.pushes {
		if s.pushCtx.Err() != nil {
			continue
		}
		ctx, cancel := context.WithTimeout(s.pushCtx, 15*time.Second)
		var platform, token string
		err := s.db.QueryRowContext(ctx, "SELECT platform, token FROM push_tokens WHERE uid = ?", p.uid).
			Scan(&platform, &token)
		if err == nil {
			err = s.cfg.Notifier.Notify(ctx, platform, token, p.news)
		}
		if errors.Is(err, ErrGone) {
			_, err = s.db.ExecContext(ctx, "DELETE FROM push_tokens WHERE uid = ? AND token = ?", p.uid, token)
		}
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			s.log.Error("push failed", "error", err)
		}
		cancel()
	}
}
