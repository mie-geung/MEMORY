package post

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/blake2b"
)

// caller는 서명을 확인한 휴대폰이다.
type caller struct {
	uid     string
	install string
}

// handler가 nil을 돌려주면 204로 답한다. 스스로 답을 쓴 경우에는 written을 돌려준다.
type handler func(w http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error)

type writtenType struct{}

var written writtenType

// uidOf는 서명용 공개 열쇠의 이름표다.
func uidOf(pub ed25519.PublicKey) string {
	h, _ := blake2b.New(16, nil)
	h.Write(pub)
	return base64.RawURLEncoding.EncodeToString(h.Sum(nil))
}

// signature는 요청 헤더에 담긴 서명이다.
type signature struct {
	caller
	time     string
	nonce    string
	bodyHash []byte
	sig      []byte
}

func readSignature(r *http.Request) (signature, error) {
	h := r.Header
	sg := signature{
		caller: caller{uid: h.Get("Memory-Uid"), install: h.Get("Memory-Install")},
		time:   h.Get("Memory-Time"),
		nonce:  h.Get("Memory-Nonce"),
	}
	var err1, err2 error
	sg.bodyHash, err1 = base64.RawURLEncoding.Strict().DecodeString(h.Get("Memory-Body"))
	sg.sig, err2 = base64.RawURLEncoding.Strict().DecodeString(h.Get("Memory-Signature"))
	if err1 != nil || err2 != nil || len(sg.bodyHash) != sha256.Size || len(sg.sig) != ed25519.SignatureSize ||
		!validID(sg.uid) || !validID(sg.install) || !validID(sg.nonce) {
		return sg, errUnsigned
	}
	return sg, nil
}

// text는 휴대폰이 서명하는 글이다. docs/protocol.md와 같아야 한다.
func (sg signature) text(r *http.Request) []byte {
	return []byte(strings.Join([]string{
		"memory-request-v1", r.Method, r.URL.RequestURI(), sg.time, sg.nonce, sg.install,
		base64.RawURLEncoding.EncodeToString(sg.bodyHash),
	}, "\n"))
}

// verify는 [pub]으로 서명을 확인하고, 시각을 보고, 같은 요청이 또 온 것인지 본다.
func (s *Server) verify(ctx context.Context, r *http.Request, sg signature, pub ed25519.PublicKey) error {
	if !ed25519.Verify(pub, sg.text(r), sg.sig) {
		return errUnsigned
	}
	sec, err := strconv.ParseInt(sg.time, 10, 64)
	if err != nil {
		return errUnsigned
	}
	now := s.now()
	if d := now.Unix() - sec; d > int64(clockSkew.Seconds()) || d < -int64(clockSkew.Seconds()) {
		return errClock
	}
	res, err := s.db.ExecContext(ctx, `INSERT INTO nonces (uid, nonce, used_at) VALUES (?, ?, ?)
		ON CONFLICT DO NOTHING`, sg.uid, sg.nonce, now.Unix())
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return errReplayed
	}
	return nil
}

// authenticate는 본문을 읽기 전에 누가 보냈는지 확인한다.
func (s *Server) authenticate(r *http.Request) (signature, error) {
	sg, err := readSignature(r)
	if err != nil {
		return sg, err
	}
	var pub []byte
	var install string
	err = s.db.QueryRowContext(r.Context(), "SELECT sign_pub, install FROM devices WHERE uid = ?", sg.uid).
		Scan(&pub, &install)
	if errors.Is(err, sql.ErrNoRows) {
		return sg, errUnknown
	}
	if err != nil {
		return sg, err
	}
	if err := s.verify(r.Context(), r, sg, pub); err != nil {
		return sg, err
	}
	if install != sg.install {
		return sg, errMoved
	}
	return sg, nil
}

func readBody(w http.ResponseWriter, r *http.Request, limit int64, hash []byte) ([]byte, error) {
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if err != nil {
		return nil, err
	}
	if sum := sha256.Sum256(body); !bytes.Equal(sum[:], hash) {
		return nil, errUnsigned
	}
	return body, nil
}

func (s *Server) signed(limit int64, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		sg, err := s.authenticate(r)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		body, err := readBody(w, r, limit, sg.bodyHash)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		s.finish(w, r, sg.caller, body, h)
	}
}

func (s *Server) finish(w http.ResponseWriter, r *http.Request, c caller, body []byte, h handler) {
	out, err := h(w, r, c, body)
	switch {
	case err != nil:
		s.fail(w, r, err)
	case out != written:
		reply(w, http.StatusOK, out)
	}
}

// registering은 등록과 이어받기에 쓴다. 공개 열쇠가 본문에 있고 IP마다 횟수를 센다.
func (s *Server) registering(h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.register.allow(s.clientIP(r), s.now()) {
			s.fail(w, r, tooMany(time.Hour))
			return
		}
		sg, err := readSignature(r)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		body, err := readBody(w, r, 1<<10, sg.bodyHash)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		var in struct {
			SignPub []byte `json:"sign_pub"`
		}
		if err := decode(body, &in); err != nil {
			s.fail(w, r, err)
			return
		}
		if len(in.SignPub) != ed25519.PublicKeySize || uidOf(in.SignPub) != sg.uid {
			s.fail(w, r, errBadRequest)
			return
		}
		if err := s.verify(r.Context(), r, sg, in.SignPub); err != nil {
			s.fail(w, r, err)
			return
		}
		s.finish(w, r, sg.caller, in.SignPub, h)
	}
}

// createDevice의 body는 확인을 마친 공개 열쇠다.
func (s *Server) createDevice(_ http.ResponseWriter, r *http.Request, c caller, pub []byte) (any, error) {
	if err := s.refuseBanned(c.uid); err != nil {
		return nil, err
	}
	ctx := r.Context()
	return nil, s.tx(ctx, func(tx *sql.Tx) error {
		var install string
		err := tx.QueryRowContext(ctx, "SELECT install FROM devices WHERE uid = ?", c.uid).Scan(&install)
		if err == nil {
			if install != c.install {
				return errMoved
			}
			return nil // 답을 못 받아 다시 보낸 것이다.
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		_, err = tx.ExecContext(ctx, "INSERT INTO devices (uid, sign_pub, install, created_at) VALUES (?, ?, ?, ?)",
			c.uid, pub, c.install, s.now().Unix())
		return err
	})
}

// claimDevice는 백업을 복원한 새 휴대폰이 이름표를 이어받는다. 옛 휴대폰은 그 뒤로 거절된다.
func (s *Server) claimDevice(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	ctx := r.Context()
	return nil, s.tx(ctx, func(tx *sql.Tx) error {
		res, err := tx.ExecContext(ctx, "UPDATE devices SET install = ? WHERE uid = ? AND install <> ?",
			c.install, c.uid, c.install)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n > 0 {
			return execAll(ctx, tx, c.uid, "DELETE FROM push_tokens WHERE uid = ?")
		}
		known, err := exists(ctx, tx, "devices WHERE uid = ?", c.uid)
		if err == nil && !known {
			return errUnknown
		}
		return err
	})
}

// deleteMe는 이 이름표가 적힌 모든 줄을 지운다. 백업 파일에는 최대 7일 남는다.
func (s *Server) deleteMe(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	ctx := r.Context()
	var gone []string
	err := s.txAs(ctx, c, func(tx *sql.Tx) (err error) {
		gone, err = erase(ctx, tx, c.uid)
		return err
	})
	if err != nil {
		return nil, err
	}
	s.removeFiles(gone)
	if err := s.remember(c.uid); err != nil {
		// 이미 지웠다. 백업으로 되돌릴 때만 필요한 기록이다.
		s.log.Error("remember deleted failed", "error", err)
	}
	return nil, nil
}

func erase(ctx context.Context, tx *sql.Tx, uid string) ([]string, error) {
	blobs, err := column(ctx, tx, `SELECT id FROM blobs WHERE owner = ?1
		UNION SELECT blob FROM messages WHERE recipient = ?1 AND blob IS NOT NULL`, uid)
	if err != nil {
		return nil, err
	}
	if err := execAll(ctx, tx, uid,
		"DELETE FROM devices WHERE uid = ?",
		"DELETE FROM nonces WHERE uid = ?",
		"DELETE FROM push_tokens WHERE uid = ?",
		"DELETE FROM invites WHERE owner = ?1 OR accepted_by = ?1",
		"DELETE FROM friends WHERE uid = ?1 OR friend = ?1",
		"DELETE FROM blocks WHERE uid = ?1 OR blocked = ?1",
		"DELETE FROM messages WHERE sender = ?1 OR recipient = ?1",
		"DELETE FROM sent WHERE sender = ?1 OR recipient = ?1",
		"DELETE FROM links WHERE owner = ?",
		"DELETE FROM usage WHERE uid = ?"); err != nil {
		return nil, err
	}
	return dropUnused(ctx, tx, blobs)
}

func (s *Server) putPushToken(_ http.ResponseWriter, r *http.Request, c caller, body []byte) (any, error) {
	var in struct {
		Platform string `json:"platform"`
		Token    string `json:"token"`
	}
	if err := decode(body, &in); err != nil {
		return nil, err
	}
	if (in.Platform != "ios" && in.Platform != "ios-sandbox") || !isHex(in.Token) {
		return nil, errBadRequest
	}
	ctx := r.Context()
	return nil, s.txAs(ctx, c, func(tx *sql.Tx) error {
		// 앱을 지웠다 다시 깔면 같은 알림 주소가 새 이름표로 온다.
		if _, err := tx.ExecContext(ctx, "DELETE FROM push_tokens WHERE uid = ? OR token = ?", c.uid, in.Token); err != nil {
			return err
		}
		_, err := tx.ExecContext(ctx, "INSERT INTO push_tokens (uid, platform, token) VALUES (?, ?, ?)",
			c.uid, in.Platform, in.Token)
		return err
	})
}

// isHex는 Apple 알림 주소의 모양인지 본다. 알림 서버 주소에 그대로 들어가므로 꼭 확인한다.
func isHex(token string) bool {
	return len(token) >= 32 && len(token) <= 400 && strings.Trim(token, "0123456789abcdef") == ""
}

func (s *Server) deletePushToken(_ http.ResponseWriter, r *http.Request, c caller, _ []byte) (any, error) {
	_, err := s.db.ExecContext(r.Context(), "DELETE FROM push_tokens WHERE uid = ?", c.uid)
	return nil, err
}

// ipLimit은 IP마다 횟수를 센다. 메모리에만 있고 [every]마다 모두 잊는다.
type ipLimit struct {
	max    int
	every  time.Duration
	mu     sync.Mutex
	until  time.Time
	counts map[string]int
}

func newIPLimit(max int, every time.Duration) *ipLimit {
	return &ipLimit{max: max, every: every}
}

func (l *ipLimit) allow(ip string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if !now.Before(l.until) {
		l.until, l.counts = now.Add(l.every), map[string]int{}
	}
	l.counts[ip]++
	return l.counts[ip] <= l.max
}

// clientIP는 횟수를 셀 때만 쓴다. IPv6는 한 집이 나눠 갖는 /64로 묶는다.
func (s *Server) clientIP(r *http.Request) string {
	host := r.Header.Get(s.cfg.IPHeader)
	if s.cfg.IPHeader == "" || host == "" {
		host, _, _ = net.SplitHostPort(r.RemoteAddr)
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return host
	}
	ip = ip.Unmap().WithZone("")
	if ip.Is6() {
		if p, err := ip.Prefix(64); err == nil {
			return p.String()
		}
	}
	return ip.String()
}
