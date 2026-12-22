// Package post는 잠긴 사진을 잠깐 맡았다가 전해 주는 우체국이다.
// 내용을 열 열쇠는 휴대폰에만 있다. 주고받는 형식은 docs/protocol.md에 적는다.
package post

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"syscall"
	"time"
)

const (
	clockSkew     = 5 * time.Minute
	inviteAge     = 7 * 24 * time.Hour
	linkAge       = 7 * 24 * time.Hour
	messageAge    = 30 * 24 * time.Hour
	sentAge       = 60 * 24 * time.Hour
	reportAge     = 90 * 24 * time.Hour
	unusedBlobAge = 24 * time.Hour

	maxBlob       = 12 << 20
	maxStored     = 200 << 20
	maxRecipients = 20
	maxEnvelope   = 4 << 10
	maxIntro      = 96 << 10
	maxReport     = 16 << 10
	maxPeople     = 1000
	maxDownloads  = 50
	inboxPage     = 100

	invitesPerDay = 20
	sendsPerDay   = 200
	reportsPerDay = 20
	// 신고한 꾸러미는 누구 것인지 적지 않아 200MB에 세지 못한다. 대신 하루 양을 막는다.
	reportBytesPerDay = 3 * maxBlob
	uploadsAtOnce     = 5
	// 아주 작은 것을 끝없이 맡겨 DB를 채우지 못하게 개수도 막는다.
	maxBlobs = 500
	// 받는 사람이 앱을 열지 않아도 한 친구가 우편함을 끝없이 채우지 못한다.
	maxWaiting = 500

	registersPerHour  = 10
	requestsPerMinute = 600

	minDiskFree = 0.20
	backupsKept = 7

	pushGrace = 3 * time.Second
)

// Config는 서버를 켤 때 정하는 것이다.
type Config struct {
	Dir string
	Log *slog.Logger

	// 앞에 있는 프록시가 진짜 IP를 적어 주는 헤더. 비어 있으면 연결한 주소를 쓴다.
	IPHeader string

	// 링크로 앱을 열기 위한 값. 비어 있으면 그 파일을 주지 않는다.
	AppleAppID         string // "팀ID.app.mie.memory"
	AndroidFingerprint string
	StoreURL           string

	Notifier Notifier
	Now      func() time.Time
	DiskFree func() (float64, error)
}

// News는 무슨 일인지 알리는 이름이다. 앱의 Localizable.strings에 같은 이름의 글이 있다.
type News string

const (
	NewsPhoto  News = "PUSH_PHOTO"
	NewsFriend News = "PUSH_FRIEND"
)

// Notifier는 새 우편이 왔다고 휴대폰에 알린다. 내용과 보낸 사람은 넘기지 않는다.
// 알림 주소를 더는 쓸 수 없으면 ErrGone이다.
type Notifier interface {
	Notify(ctx context.Context, platform, token string, news News) error
}

// LogNotifier는 알림 열쇠가 없을 때 보낸 척하고 기록만 한다.
type LogNotifier struct{ Log *slog.Logger }

func (n LogNotifier) Notify(_ context.Context, platform, _ string, _ News) error {
	n.Log.Info("push skipped: no key", "platform", platform)
	return nil
}

type Server struct {
	cfg       Config
	dir       string
	lock      *os.File
	db        *sql.DB
	log       *slog.Logger
	now       func() time.Time
	diskFree  func() (float64, error)
	requests  *ipLimit
	register  *ipLimit
	mu        sync.Mutex
	uploads   map[string]int // 사람마다 지금 올리고 있는 꾸러미 수
	pushes    chan push
	pushed    chan struct{}
	deletedMu sync.Mutex // 지운 이름표를 적는 파일
	pushCtx   context.Context
	stopPush  context.CancelFunc
	handler   http.Handler
}

func New(cfg Config) (*Server, error) {
	for _, d := range []string{cfg.Dir, filepath.Join(cfg.Dir, "blobs"), filepath.Join(cfg.Dir, "backups")} {
		if err := os.MkdirAll(d, 0o700); err != nil {
			return nil, err
		}
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Notifier == nil {
		cfg.Notifier = LogNotifier{cfg.Log}
	}
	if cfg.DiskFree == nil {
		cfg.DiskFree = func() (float64, error) { return diskFree(cfg.Dir) }
	}
	lock, err := lockDir(cfg.Dir)
	if err != nil {
		return nil, err
	}
	if err := swapRestored(cfg.Dir, cfg.Now()); err != nil {
		lock.Close()
		return nil, err
	}
	db, err := openDB(filepath.Join(cfg.Dir, "memory.db"))
	if err != nil {
		lock.Close()
		return nil, err
	}
	s := &Server{
		cfg: cfg, dir: cfg.Dir, lock: lock, db: db, log: cfg.Log, now: cfg.Now, diskFree: cfg.DiskFree,
		requests: newIPLimit(requestsPerMinute, time.Minute),
		register: newIPLimit(registersPerHour, time.Hour),
		uploads:  map[string]int{},
		pushes:   make(chan push, 1000),
		pushed:   make(chan struct{}),
	}
	if err := errors.Join(s.eraseAgain(context.Background()), s.reconcile(context.Background())); err != nil {
		db.Close()
		lock.Close()
		return nil, err
	}
	s.handler = s.routes()
	s.pushCtx, s.stopPush = context.WithCancel(context.Background())
	go s.push()
	return s, nil
}

// Close는 요청을 모두 끝낸 뒤에 부른다. 줄에 선 알림은 [pushGrace]까지만 보내고 나머지는
// 버린다. 앱을 열면 어차피 우편함을 본다.
func (s *Server) Close() error {
	close(s.pushes)
	defer time.AfterFunc(pushGrace, s.stopPush).Stop()
	<-s.pushed
	s.stopPush()
	return errors.Join(s.db.Close(), s.lock.Close())
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.handler.ServeHTTP(w, r) }

func (s *Server) routes() http.Handler {
	mux := http.NewServeMux()
	signed := func(pattern string, limit int64, h handler) {
		mux.HandleFunc(pattern, s.signed(limit, h))
	}
	mux.HandleFunc("POST /v1/devices", s.registering(s.createDevice))
	mux.HandleFunc("POST /v1/devices/claim", s.registering(s.claimDevice))
	signed("DELETE /v1/me", 0, s.deleteMe)
	signed("PUT /v1/push-token", 1<<10, s.putPushToken)
	signed("DELETE /v1/push-token", 0, s.deletePushToken)

	signed("POST /v1/invites", jsonSize(maxIntro), s.createInvite)
	signed("GET /v1/invites/{id}", 0, s.getInvite)
	signed("POST /v1/invites/{id}/accept", jsonSize(maxIntro), s.acceptInvite)
	signed("DELETE /v1/friends/{uid}", 0, s.deleteFriend)
	signed("PUT /v1/blocks/{uid}", 0, s.putBlock)
	signed("DELETE /v1/blocks/{uid}", 0, s.deleteBlock)

	signed("POST /v1/blobs", 1<<10, s.createBlob)
	mux.HandleFunc("PUT /v1/blobs/{id}", s.putBlob)
	signed("GET /v1/blobs/{id}", 0, s.getBlob)
	signed("POST /v1/messages", jsonSize(maxRecipients*(maxEnvelope+100)), s.sendMessages)
	signed("GET /v1/inbox", 0, s.inbox)
	signed("POST /v1/inbox/{id}/ack", 0, s.ack)

	signed("POST /v1/links", 1<<10, s.createLink)
	signed("DELETE /v1/links/{id}", 0, s.deleteLink)
	signed("GET /v1/links/{id}/blob", 0, s.getLinkBlob)
	signed("POST /v1/reports", jsonSize(maxReport), s.createReport)

	s.webRoutes(mux)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		if err := s.db.PingContext(r.Context()); err != nil {
			s.fail(w, r, err)
			return
		}
		reply(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	return s.guard(mux)
}

// jsonSize는 [raw]바이트를 base64로 담은 JSON의 최대 크기다.
func jsonSize(raw int64) int64 { return raw*4/3 + 1<<10 }

// guard는 모든 요청에 걸리는 것: 횟수 제한, 보안 헤더, 기록.
// 기록에는 주소의 모양만 남긴다. 번호, 본문, 서명, IP는 남기지 않는다.
func (s *Server) guard(next *http.ServeMux) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		started := time.Now()
		rec := &recorder{ResponseWriter: w, status: http.StatusOK}
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Cache-Control", "no-store")
		defer func() {
			if p := recover(); p != nil {
				if p == http.ErrAbortHandler {
					panic(p)
				}
				s.log.Error("panic", "type", fmt.Sprintf("%T", p))
				if !rec.wrote {
					reply(rec, http.StatusInternalServerError, errorBody{Error: "internal"})
				}
			}
			_, pattern := next.Handler(r)
			s.log.Info("request", "route", pattern, "status", rec.status,
				"ms", time.Since(started).Milliseconds())
		}()
		if r.URL.Path != "/healthz" && !s.requests.allow(s.clientIP(r), s.now()) {
			s.fail(rec, r, tooMany(time.Minute))
			return
		}
		next.ServeHTTP(rec, r)
	})
}

type recorder struct {
	http.ResponseWriter
	status int
	wrote  bool
}

func (r *recorder) WriteHeader(status int) {
	r.status, r.wrote = status, true
	r.ResponseWriter.WriteHeader(status)
}

func (r *recorder) Write(b []byte) (int, error) {
	r.wrote = true
	return r.ResponseWriter.Write(b)
}

func (r *recorder) Unwrap() http.ResponseWriter { return r.ResponseWriter }

// apiError는 휴대폰에 알려 줄 오류다. code는 docs/protocol.md에 있는 것만 쓴다.
type apiError struct {
	status int
	code   string
	retry  time.Duration
}

func (e *apiError) Error() string { return e.code }

var (
	errBadRequest  = &apiError{status: http.StatusBadRequest, code: "bad_request"}
	errUnsigned    = &apiError{status: http.StatusUnauthorized, code: "unsigned"}
	errClock       = &apiError{status: http.StatusUnauthorized, code: "clock"}
	errReplayed    = &apiError{status: http.StatusUnauthorized, code: "replayed"}
	errUnknown     = &apiError{status: http.StatusUnauthorized, code: "unknown_device"}
	errMoved       = &apiError{status: http.StatusConflict, code: "moved"}
	errNotFound    = &apiError{status: http.StatusNotFound, code: "not_found"}
	errEnded       = &apiError{status: http.StatusGone, code: "ended"}
	errOwnInvite   = &apiError{status: http.StatusConflict, code: "own_invite"}
	errFriends     = &apiError{status: http.StatusConflict, code: "already_friends"}
	errYouBlocked  = &apiError{status: http.StatusConflict, code: "you_blocked"}
	errTooManyPpl  = &apiError{status: http.StatusConflict, code: "too_many_people"}
	errTooLarge    = &apiError{status: http.StatusRequestEntityTooLarge, code: "too_large"}
	errMismatch    = &apiError{status: http.StatusUnprocessableEntity, code: "mismatch"}
	errStorageFull = &apiError{status: http.StatusInsufficientStorage, code: "storage_full"}
	errServerFull  = &apiError{status: http.StatusServiceUnavailable, code: "server_full", retry: time.Hour}
)

func tooMany(retry time.Duration) error {
	return &apiError{status: http.StatusTooManyRequests, code: "too_many", retry: retry}
}

type errorBody struct {
	Error string `json:"error"`
	Now   int64  `json:"now,omitempty"`
}

func (s *Server) fail(w http.ResponseWriter, r *http.Request, err error) {
	var api *apiError
	var tooBig *http.MaxBytesError
	switch {
	case errors.As(err, &api):
	case errors.As(err, &tooBig):
		api = errTooLarge
	case r.Context().Err() != nil, errors.Is(err, io.ErrUnexpectedEOF):
		// 휴대폰이 도중에 끊었다.
		api = errBadRequest
	default:
		s.log.Error("request failed", "error", err)
		api = &apiError{status: http.StatusInternalServerError, code: "internal"}
	}
	if api.retry > 0 {
		w.Header().Set("Retry-After", strconv.Itoa(int(api.retry.Seconds())))
	}
	body := errorBody{Error: api.code}
	if api == errClock {
		body.Now = s.now().Unix()
	}
	reply(w, api.status, body)
}

func reply(w http.ResponseWriter, status int, body any) {
	if body == nil {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func decode(body []byte, into any) error {
	if err := json.Unmarshal(body, into); err != nil {
		return errBadRequest
	}
	return nil
}

// newID는 짐작할 수 없는 128비트 번호다.
func newID() string {
	b := make([]byte, 16)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

// validID는 휴대폰이 준 번호가 128비트 base64url인지 본다. 파일 이름으로도 쓰므로 꼭 확인한다.
func validID(id string) bool {
	b, err := base64.RawURLEncoding.Strict().DecodeString(id)
	return err == nil && len(b) == 16 && len(id) == 22
}

func pathID(r *http.Request, name string) (string, error) {
	id := r.PathValue(name)
	if !validID(id) {
		return "", errNotFound
	}
	return id, nil
}

func day(t time.Time) int64 { return t.Unix() / 86400 }

// spend는 오늘 쓴 양을 [n]만큼 늘리고, 하루 한도를 넘으면 거절한다.
func (s *Server) spend(ctx context.Context, tx *sql.Tx, uid, kind string, n, limit int64) error {
	now := s.now()
	var count int64
	err := tx.QueryRowContext(ctx, `INSERT INTO usage (uid, kind, day, count) VALUES (?, ?, ?, ?)
		ON CONFLICT DO UPDATE SET count = count + excluded.count RETURNING count`, uid, kind, day(now), n).Scan(&count)
	if err != nil {
		return err
	}
	if count > limit {
		return tooMany(time.Unix((day(now)+1)*86400, 0).Sub(now))
	}
	return nil
}

func diskFree(dir string) (float64, error) {
	var st syscall.Statfs_t
	if err := syscall.Statfs(dir, &st); err != nil {
		return 0, err
	}
	return float64(st.Bavail) / float64(st.Blocks), nil
}
