package post

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

var b64 = base64.RawURLEncoding

type office struct {
	t      *testing.T
	server *Server
	log    *bytes.Buffer
	pushed chan string

	mu   sync.Mutex
	now  time.Time
	free float64
}

func (o *office) Write(b []byte) (int, error) {
	o.mu.Lock()
	defer o.mu.Unlock()
	return o.log.Write(b)
}

func (o *office) logged() string {
	o.mu.Lock()
	defer o.mu.Unlock()
	return o.log.String()
}

func (o *office) Notify(_ context.Context, _, token string, news News) error {
	o.pushed <- string(news) + " " + token
	if strings.HasPrefix(token, "dead") {
		return ErrGone
	}
	return nil
}

func (o *office) pass(d time.Duration) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.now = o.now.Add(d)
}

func (o *office) config(dir string) Config {
	return Config{
		Dir: dir, Log: slog.New(slog.NewJSONHandler(o, nil)), Notifier: o,
		Now:      func() time.Time { o.mu.Lock(); defer o.mu.Unlock(); return o.now },
		DiskFree: func() (float64, error) { o.mu.Lock(); defer o.mu.Unlock(); return o.free, nil },
	}
}

func open(t *testing.T) *office {
	t.Helper()
	o := &office{t: t, log: &bytes.Buffer{}, pushed: make(chan string, 100), now: time.Unix(1_800_000_000, 0), free: 0.9}
	s, err := New(o.config(t.TempDir()))
	if err != nil {
		t.Fatal(err)
	}
	o.server = s
	t.Cleanup(func() {
		if err := o.server.Close(); err != nil {
			t.Error(err)
		}
	})
	return o
}

// restart는 서버를 껐다 켠 것과 같다.
func (o *office) restart() {
	o.t.Helper()
	if err := o.server.Close(); err != nil {
		o.t.Fatal(err)
	}
	s, err := New(o.config(o.server.dir))
	if err != nil {
		o.t.Fatal(err)
	}
	o.server = s
}

func (o *office) count(query string, args ...any) int {
	o.t.Helper()
	var n int
	if err := o.server.db.QueryRow(query, args...).Scan(&n); err != nil {
		o.t.Fatal(err)
	}
	return n
}

func (o *office) files() int {
	all, err := os.ReadDir(filepath.Join(o.server.dir, "blobs"))
	if err != nil {
		o.t.Fatal(err)
	}
	return len(all)
}

var nextIP int

type phone struct {
	o       *office
	key     ed25519.PrivateKey
	uid     string
	install string
	ip      string
}

func (o *office) stranger() *phone {
	_, key, _ := ed25519.GenerateKey(rand.Reader)
	nextIP++
	return &phone{o: o, key: key, uid: uidOf(key.Public().(ed25519.PublicKey)), install: newID(),
		ip: fmt.Sprintf("10.0.%d.%d:1234", nextIP/250, nextIP%250+1)}
}

func (p *phone) keyBody() any {
	return map[string]any{"sign_pub": []byte(p.key.Public().(ed25519.PublicKey))}
}

func (o *office) phone() *phone {
	o.t.Helper()
	p := o.stranger()
	p.want(204, "POST", "/v1/devices", p.keyBody())
	return p
}

func (o *office) friends() (*phone, *phone) {
	o.t.Helper()
	a, b := o.phone(), o.phone()
	a.befriend(b)
	return a, b
}

func (p *phone) invite() string {
	p.o.t.Helper()
	return p.want(200, "POST", "/v1/invites", sealedBody{[]byte("hello from " + p.uid)})["id"].(string)
}

func (p *phone) befriend(other *phone) {
	p.o.t.Helper()
	id := p.invite()
	other.want(204, "POST", "/v1/invites/"+id+"/accept", sealedBody{[]byte("hi")})
	for _, m := range p.inbox() {
		p.want(204, "POST", "/v1/inbox/"+m["id"].(string)+"/ack", nil)
	}
}

func (p *phone) inbox() []map[string]any {
	p.o.t.Helper()
	var out []map[string]any
	for _, m := range p.want(200, "GET", "/v1/inbox", nil)["items"].([]any) {
		out = append(out, m.(map[string]any))
	}
	return out
}

// request는 서명까지 마친 요청이다. body가 []byte면 그대로 보낸다.
func (p *phone) request(method, path string, body any) *http.Request {
	raw, ok := body.([]byte)
	if !ok && body != nil {
		raw, _ = json.Marshal(body)
	}
	r := httptest.NewRequest(method, path, bytes.NewReader(raw))
	r.RemoteAddr = p.ip
	hash := sha256.Sum256(raw)
	r.Header.Set("Memory-Uid", p.uid)
	r.Header.Set("Memory-Install", p.install)
	r.Header.Set("Memory-Time", strconv.FormatInt(p.o.server.now().Unix(), 10))
	r.Header.Set("Memory-Nonce", newID())
	r.Header.Set("Memory-Body", b64.EncodeToString(hash[:]))
	p.sign(r)
	return r
}

func (p *phone) sign(r *http.Request) {
	h := r.Header
	text := strings.Join([]string{"memory-request-v1", r.Method, r.URL.RequestURI(), h.Get("Memory-Time"),
		h.Get("Memory-Nonce"), h.Get("Memory-Install"), h.Get("Memory-Body")}, "\n")
	h.Set("Memory-Signature", b64.EncodeToString(ed25519.Sign(p.key, []byte(text))))
}

func (o *office) do(r *http.Request) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	o.server.ServeHTTP(w, r)
	return w
}

func (p *phone) want(status int, method, path string, body any) map[string]any {
	p.o.t.Helper()
	return p.o.expect(p.request(method, path, body), status, "")
}

// refuse는 오류 이름까지 본다.
func (p *phone) refuse(status int, code, method, path string, body any) {
	p.o.t.Helper()
	p.o.expect(p.request(method, path, body), status, code)
}

func (o *office) expect(r *http.Request, status int, code string) map[string]any {
	o.t.Helper()
	w := o.do(r)
	var out map[string]any
	if w.Body.Len() > 0 && strings.HasPrefix(w.Header().Get("Content-Type"), "application/json") {
		if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
			o.t.Fatal(err)
		}
	}
	if w.Code != status || (code != "" && out["error"] != code) {
		o.t.Fatalf("%s %s: got %d %s, want %d %s", r.Method, r.URL.Path, w.Code, w.Body, status, code)
	}
	return out
}

func parcel(size int) []byte {
	b := make([]byte, size)
	rand.Read(b)
	return b
}

func hashOf(b []byte) []byte { h := sha256.Sum256(b); return h[:] }

func (p *phone) reserve(content []byte) string {
	p.o.t.Helper()
	return p.want(200, "POST", "/v1/blobs", blobInfo{Size: int64(len(content)), SHA256: hashOf(content)})["id"].(string)
}

func (p *phone) upload(content []byte) string {
	p.o.t.Helper()
	id := p.reserve(content)
	p.want(204, "PUT", "/v1/blobs/"+id, content)
	return id
}

func letter(mid, blob string, to ...*phone) map[string]any {
	var envelopes []envelope
	for _, p := range to {
		envelopes = append(envelopes, envelope{p.uid, []byte("sealed for " + p.uid)})
	}
	return map[string]any{"mid": mid, "blob": blob, "envelopes": envelopes}
}

func (p *phone) send(mid, blob string, to ...*phone) map[string]any {
	p.o.t.Helper()
	return p.want(200, "POST", "/v1/messages", letter(mid, blob, to...))["results"].(map[string]any)
}

// 서명이 필요한 모든 주소. 주소를 더하면 여기에도 더한다.
var signedRoutes = []struct {
	method, path string
	limit        int // 본문 최대 크기. 0이면 본문이 없다.
}{
	{"DELETE", "/v1/me", 0},
	{"PUT", "/v1/push-token", 1 << 10},
	{"DELETE", "/v1/push-token", 0},
	{"POST", "/v1/invites", int(jsonSize(maxIntro))},
	{"GET", "/v1/invites/{id}", 0},
	{"POST", "/v1/invites/{id}/accept", int(jsonSize(maxIntro))},
	{"DELETE", "/v1/friends/{id}", 0},
	{"PUT", "/v1/blocks/{id}", 0},
	{"DELETE", "/v1/blocks/{id}", 0},
	{"POST", "/v1/blobs", 1 << 10},
	{"PUT", "/v1/blobs/{id}", -1}, // 크기는 자리를 잡을 때 정한다.
	{"GET", "/v1/blobs/{id}", 0},
	{"POST", "/v1/messages", int(jsonSize(maxRecipients * (maxEnvelope + 100)))},
	{"GET", "/v1/inbox", 0},
	{"POST", "/v1/inbox/1/ack", 0},
	{"POST", "/v1/links", 1 << 10},
	{"DELETE", "/v1/links/{id}", 0},
	{"GET", "/v1/links/{id}/blob", 0},
	{"POST", "/v1/reports", int(jsonSize(maxReport))},
}

func TestEverySignedRoute(t *testing.T) {
	o := open(t)
	for _, route := range signedRoutes {
		t.Run(route.method+" "+route.path, func(t *testing.T) {
			path := strings.Replace(route.path, "{id}", newID(), 1)
			parent := o.t
			o.t = t
			defer func() { o.t = parent }()
			p := o.phone()

			// 서명 없음
			r := httptest.NewRequest(route.method, path, nil)
			r.RemoteAddr = p.ip
			o.expect(r, 401, "unsigned")
			// 서명한 뒤 바꾼 것
			for _, change := range []func(*http.Request){
				func(r *http.Request) { r.Method = map[bool]string{true: "GET", false: "POST"}[r.Method != "GET"] },
				func(r *http.Request) { r.URL.RawQuery = "after=5" },
				func(r *http.Request) { r.Header.Set("Memory-Time", strconv.FormatInt(o.server.now().Unix()+1, 10)) },
				func(r *http.Request) { r.Header.Set("Memory-Nonce", newID()) },
				func(r *http.Request) { r.Header.Set("Memory-Install", newID()) },
				func(r *http.Request) { r.Header.Set("Memory-Body", b64.EncodeToString(hashOf([]byte("x")))) },
				func(r *http.Request) { r.Header.Set("Memory-Uid", o.phone().uid) },
			} {
				r := p.request(route.method, path, nil)
				change(r)
				if w := o.do(r); w.Code != 401 && w.Code != 405 && w.Code != 404 {
					t.Errorf("changed request: got %d %s", w.Code, w.Body)
				} else if w.Code == 404 && strings.Contains(w.Body.String(), "not_found") {
					t.Error("changed request reached the handler")
				}
			}
			// 등록하지 않은 휴대폰
			s := o.stranger()
			s.refuse(401, "unknown_device", route.method, path, nil)
			// 시계가 틀린 휴대폰은 서버 시각을 받는다
			for _, off := range []int64{-301, 301} {
				r := p.request(route.method, path, nil)
				r.Header.Set("Memory-Time", strconv.FormatInt(o.server.now().Unix()+off, 10))
				p.sign(r)
				if out := o.expect(r, 401, "clock"); int64(out["now"].(float64)) != o.server.now().Unix() {
					t.Error("no server time")
				}
			}
			// 너무 큼
			if route.limit >= 0 {
				p.refuse(413, "too_large", route.method, path, bytes.Repeat([]byte(" "), route.limit+1))
			}
			// 같은 요청을 다시 보냄. 서버를 다시 켜도 막힌다.
			r = p.request(route.method, path, nil)
			o.do(r.Clone(context.Background()))
			w := o.do(r.Clone(context.Background()))
			// 모두 지우기 뒤에는 이름표가 없다.
			want := map[bool]string{true: "unknown_device", false: "replayed"}[route.path == "/v1/me"]
			if w.Code != 401 || !strings.Contains(w.Body.String(), want) {
				t.Errorf("replay: got %d %s", w.Code, w.Body)
			}
		})
	}
}

func TestReplayAfterRestart(t *testing.T) {
	o := open(t)
	p := o.phone()
	r := p.request("GET", "/v1/inbox", nil)
	o.expect(r.Clone(context.Background()), 200, "")
	o.restart()
	o.expect(r.Clone(context.Background()), 401, "replayed")
	// 청소해도, 아직 통할 시각이면 기억하고 있다.
	o.pass(clockSkew)
	if err := o.server.Sweep(context.Background()); err != nil {
		t.Fatal(err)
	}
	o.expect(r.Clone(context.Background()), 401, "replayed")
}

func TestBodyIsSigned(t *testing.T) {
	o := open(t)
	p := o.phone()
	r := p.request("POST", "/v1/invites", sealedBody{[]byte("a")})
	other := p.request("POST", "/v1/invites", sealedBody{[]byte("b")})
	r.Body = other.Body
	o.expect(r, 401, "unsigned")
}

func TestRegister(t *testing.T) {
	o := open(t)
	p := o.phone()
	p.want(204, "POST", "/v1/devices", p.keyBody()) // 답을 못 받아 다시 보냄
	// 남의 이름표나 엉뚱한 열쇠로는 등록할 수 없다.
	q := o.stranger()
	q.refuse(400, "bad_request", "POST", "/v1/devices", p.keyBody())
	q.refuse(400, "bad_request", "POST", "/v1/devices", map[string]any{"sign_pub": []byte("short")})
	q.refuse(400, "bad_request", "POST", "/v1/devices", []byte("not json"))
	q.refuse(413, "too_large", "POST", "/v1/devices", parcel(2000))
	r := q.request("POST", "/v1/devices", q.keyBody())
	r.Header.Set("Memory-Signature", b64.EncodeToString(make([]byte, 64)))
	o.expect(r, 401, "unsigned")
	r = q.request("POST", "/v1/devices", q.keyBody())
	o.expect(r.Clone(context.Background()), 204, "")
	r.Body = q.request("POST", "/v1/devices", q.keyBody()).Body
	o.expect(r, 401, "replayed")

	// 한 IP에서 한 시간에 10번까지
	one := o.stranger()
	for i := range registersPerHour + 1 {
		n := o.stranger()
		n.ip = one.ip
		w := o.do(n.request("POST", "/v1/devices", n.keyBody()))
		if want := map[bool]int{true: 204, false: 429}[i < registersPerHour]; w.Code != want {
			t.Fatalf("register %d: got %d", i, w.Code)
		} else if want == 429 && w.Header().Get("Retry-After") == "" {
			t.Error("no Retry-After")
		}
	}
	o.pass(time.Hour)
	n := o.stranger()
	n.ip = one.ip
	n.want(204, "POST", "/v1/devices", n.keyBody())
}

func TestClaim(t *testing.T) {
	o := open(t)
	old, friend := o.friends()
	old.want(204, "PUT", "/v1/push-token", map[string]string{"platform": "ios", "token": strings.Repeat("ab", 32)})
	moved := *old
	moved.install = newID()
	moved.refuse(409, "moved", "GET", "/v1/inbox", nil)
	moved.refuse(409, "moved", "POST", "/v1/devices", moved.keyBody())
	moved.want(204, "POST", "/v1/devices/claim", moved.keyBody())
	moved.want(204, "POST", "/v1/devices/claim", moved.keyBody())
	old.refuse(409, "moved", "GET", "/v1/inbox", nil)
	if o.count("SELECT count(*) FROM push_tokens") != 0 {
		t.Error("old phone would still get pushes")
	}
	friend.send(newID(), "", old)
	if len(moved.inbox()) != 1 {
		t.Error("new phone has no mail")
	}
	s := o.stranger()
	s.refuse(401, "unknown_device", "POST", "/v1/devices/claim", s.keyBody())
	s.refuse(400, "bad_request", "POST", "/v1/devices/claim", old.keyBody())
	r := httptest.NewRequest("POST", "/v1/devices/claim", nil)
	o.expect(r, 401, "unsigned")
	s.refuse(413, "too_large", "POST", "/v1/devices/claim", parcel(2000))
}

func TestPush(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	token := strings.Repeat("ab", 32)
	for _, bad := range []map[string]string{
		{"platform": "ios", "token": "../../3/device"}, {"platform": "pager", "token": token}, {},
	} {
		b.refuse(400, "bad_request", "PUT", "/v1/push-token", bad)
	}
	b.want(204, "PUT", "/v1/push-token", map[string]string{"platform": "ios", "token": token})
	pushed := func(want string) {
		t.Helper()
		select {
		case got := <-o.pushed:
			if got != want {
				t.Errorf("pushed %s", got)
			}
		case <-time.After(5 * time.Second):
			t.Fatal("no push")
		}
	}
	a.send(newID(), "", b)
	pushed("PUSH_PHOTO " + token)
	// 조용한 봉투는 우편함에만 들어간다. 알렸다면 다음 알림보다 먼저 온다.
	a.want(200, "POST", "/v1/messages", map[string]any{"mid": newID(), "quiet": true,
		"envelopes": []envelope{{To: b.uid, Sealed: []byte("x")}}})
	if len(b.inbox()) != 2 {
		t.Error("the quiet envelope is gone")
	}
	c := o.phone()
	c.want(204, "POST", "/v1/invites/"+b.invite()+"/accept", sealedBody{[]byte("x")})
	pushed("PUSH_FRIEND " + token)
	// 앱을 지운 휴대폰에는 다시 보내지 않는다.
	dead := "dead" + token
	c.want(204, "PUT", "/v1/push-token", map[string]string{"platform": "ios", "token": dead})
	b.send(newID(), "", c)
	pushed("PUSH_PHOTO " + dead)
	for i := 0; o.count("SELECT count(*) FROM push_tokens") != 1; i++ {
		if i > 100 {
			t.Fatal("dead token was kept")
		}
		time.Sleep(10 * time.Millisecond)
	}
	// 같은 휴대폰이 새 이름표를 쓰면 옛 이름표로는 알리지 않는다.
	a.want(204, "PUT", "/v1/push-token", map[string]string{"platform": "ios", "token": token})
	if o.count("SELECT count(*) FROM push_tokens") != 1 {
		t.Error("one phone has two owners")
	}
	a.want(204, "DELETE", "/v1/push-token", nil)
	if o.count("SELECT count(*) FROM push_tokens") != 0 {
		t.Error("token was kept")
	}
	if strings.Contains(o.logged(), token) {
		t.Error("token is in the log")
	}
}

func TestInvite(t *testing.T) {
	o := open(t)
	a, b, c := o.phone(), o.phone(), o.phone()
	id := a.invite()
	got := b.want(200, "GET", "/v1/invites/"+id, nil)
	if got["owner"] != a.uid || got["sealed"] != base64.StdEncoding.EncodeToString([]byte("hello from "+a.uid)) {
		t.Errorf("invite: %v", got)
	}
	accept := "/v1/invites/" + id + "/accept"
	hi := sealedBody{[]byte("hi from b")}
	a.refuse(409, "own_invite", "POST", accept, hi)
	b.refuse(400, "bad_request", "POST", accept, sealedBody{})
	b.refuse(413, "too_large", "POST", accept, sealedBody{parcel(maxIntro + 1)})
	b.want(204, "POST", accept, hi)
	b.want(204, "POST", accept, hi) // 답을 못 받아 다시 보냄
	mail := a.inbox()
	if len(mail) != 1 || mail[0]["kind"] != "accept" || mail[0]["mid"] != id || mail[0]["from"] != b.uid ||
		mail[0]["sealed"] != base64.StdEncoding.EncodeToString(hi.Sealed) {
		t.Errorf("inbox: %v", mail)
	}
	c.refuse(410, "ended", "GET", "/v1/invites/"+id, nil)
	c.refuse(410, "ended", "POST", accept, hi)
	b.refuse(409, "already_friends", "POST", "/v1/invites/"+a.invite()+"/accept", hi)
	a.refuse(409, "already_friends", "POST", "/v1/invites/"+b.invite()+"/accept", hi)
	c.refuse(410, "ended", "GET", "/v1/invites/"+newID(), nil)
	c.refuse(404, "not_found", "GET", "/v1/invites/..%2f..%2fmemory.db", nil)
	// 끊은 뒤 옛 초대로 다시 이어지지 않는다.
	a.want(204, "DELETE", "/v1/friends/"+b.uid, nil)
	b.refuse(410, "ended", "POST", accept, hi)

	late := a.invite()
	o.pass(inviteAge)
	c.refuse(410, "ended", "GET", "/v1/invites/"+late, nil)
	c.refuse(410, "ended", "POST", "/v1/invites/"+late+"/accept", hi)
	for range invitesPerDay {
		a.invite()
	}
	a.refuse(429, "too_many", "POST", "/v1/invites", hi)
	o.pass(24 * time.Hour)
	a.invite()
}

func TestOnlyOneAccepts(t *testing.T) {
	o := open(t)
	owner := o.phone()
	id := owner.invite()
	var requests []*http.Request
	for range 20 {
		requests = append(requests, o.phone().request("POST", "/v1/invites/"+id+"/accept", sealedBody{[]byte("me")}))
	}
	codes := make([]int, len(requests))
	var wg sync.WaitGroup
	for i, r := range requests {
		wg.Go(func() { codes[i] = o.do(r).Code })
	}
	wg.Wait()
	won := 0
	for _, code := range codes {
		if code == 204 {
			won++
		} else if code != 410 {
			t.Errorf("got %d", code)
		}
	}
	if won != 1 || o.count("SELECT count(*) FROM friends") != 2 || len(owner.inbox()) != 1 {
		t.Errorf("%d phones were accepted", won)
	}
}

func TestBlock(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	mid := newID()
	blob := b.upload(parcel(1000))
	b.send(newID(), blob, a)
	a.want(204, "PUT", "/v1/blocks/"+b.uid, nil)
	a.want(204, "PUT", "/v1/blocks/"+b.uid, nil)
	if len(a.inbox()) != 0 || o.files() != 0 {
		t.Error("blocked mail was kept")
	}
	// 차단당한 사람은 친구가 아닌 것과 구별할 수 없다.
	stranger := o.phone()
	got := b.send(mid, "", a, stranger)
	if got[a.uid] != "undelivered" || got[stranger.uid] != "undelivered" {
		t.Errorf("results: %v", got)
	}
	if got := a.send(newID(), "", b); got[b.uid] != "undelivered" {
		t.Error("sent to a blocked phone")
	}
	hi := sealedBody{[]byte("hi")}
	a.refuse(409, "you_blocked", "POST", "/v1/invites/"+b.invite()+"/accept", hi) // 아직 친구 줄이 있다
	a.want(204, "DELETE", "/v1/friends/"+b.uid, nil)
	b.refuse(410, "ended", "GET", "/v1/invites/"+a.invite(), nil)
	b.refuse(410, "ended", "POST", "/v1/invites/"+a.invite()+"/accept", hi)
	a.refuse(409, "you_blocked", "POST", "/v1/invites/"+b.invite()+"/accept", hi)
	link := a.want(200, "POST", "/v1/links", blobRef{a.upload(parcel(10))})["id"].(string)
	b.refuse(410, "ended", "GET", "/v1/links/"+link+"/blob", nil)

	a.want(204, "DELETE", "/v1/blocks/"+b.uid, nil)
	a.befriend(b)
	if got := b.send(mid, "", a); got[a.uid] != "sent" {
		t.Error("still blocked")
	}
	a.refuse(400, "bad_request", "PUT", "/v1/blocks/"+a.uid, nil)
	a.refuse(404, "not_found", "PUT", "/v1/blocks/someone", nil)
	a.want(204, "DELETE", "/v1/friends/"+b.uid, nil)
	if got := b.send(newID(), "", a); got[a.uid] != "undelivered" {
		t.Error("still friends")
	}
}

func TestMail(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	c, d := o.phone(), o.phone()
	a.befriend(c)
	content := parcel(300_000)
	blob := a.upload(content)
	a.want(204, "PUT", "/v1/blobs/"+blob, content) // 다시 올려도 괜찮다

	mid := newID()
	got := a.send(mid, blob, b, c, d)
	if got[b.uid] != "sent" || got[c.uid] != "sent" || got[d.uid] != "undelivered" {
		t.Errorf("results: %v", got)
	}
	if got := a.send(mid, blob, b, c); got[b.uid] != "sent" {
		t.Errorf("results: %v", got)
	}
	mail := b.inbox()
	if len(mail) != 1 || mail[0]["from"] != a.uid || mail[0]["mid"] != mid {
		t.Fatalf("inbox: %v", mail)
	}
	info := mail[0]["blob"].(map[string]any)
	if info["id"] != blob || info["size"] != float64(len(content)) {
		t.Errorf("blob: %v", info)
	}

	// 받는 사람만 꾸러미를 받는다. 보낸 사람도 받을 수 없다.
	for _, p := range []*phone{a, d} {
		p.refuse(404, "not_found", "GET", "/v1/blobs/"+blob, nil)
	}
	w := o.do(b.request("GET", "/v1/blobs/"+blob, nil))
	if w.Code != 200 || !bytes.Equal(w.Body.Bytes(), content) {
		t.Errorf("download: %d, %d bytes", w.Code, w.Body.Len())
	}

	// 남의 우편은 지울 수 없다.
	id := mail[0]["id"].(string)
	d.want(204, "POST", "/v1/inbox/"+id+"/ack", nil)
	if len(b.inbox()) != 1 {
		t.Fatal("someone else deleted the mail")
	}
	b.want(204, "POST", "/v1/inbox/"+id+"/ack", nil)
	b.want(204, "POST", "/v1/inbox/"+id+"/ack", nil)
	b.refuse(404, "not_found", "POST", "/v1/inbox/abc/ack", nil)
	b.refuse(404, "not_found", "GET", "/v1/blobs/"+blob, nil)
	if o.files() != 1 {
		t.Error("the other friend still needs the parcel")
	}
	c.want(204, "POST", "/v1/inbox/"+c.inbox()[0]["id"].(string)+"/ack", nil)
	if o.files() != 0 || o.count("SELECT count(*) FROM blobs") != 0 {
		t.Error("the parcel was kept")
	}
	// 받은 뒤에 다시 보내도 두 장이 되지 않는다.
	if got := a.send(mid, blob, b); got[b.uid] != "sent" || len(b.inbox()) != 0 {
		t.Error("delivered twice")
	}
}

func TestSendRules(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	many := make([]*phone, maxRecipients+1)
	for i := range many {
		many[i] = o.stranger()
	}
	for _, bad := range []map[string]any{
		letter(newID(), "", many...), letter(newID(), ""), letter("x", "", b), letter(newID(), "", b, b),
		letter(newID(), "", a), letter(newID(), "../memory.db", b),
	} {
		a.refuse(400, "bad_request", "POST", "/v1/messages", bad)
	}
	a.refuse(413, "too_large", "POST", "/v1/messages",
		map[string]any{"mid": newID(), "envelopes": []envelope{{b.uid, parcel(maxEnvelope + 1)}}})
	// 남의 꾸러미와 아직 안 올린 꾸러미는 보낼 수 없다. 실패하면 횟수도 쓰지 않는다.
	theirs := b.upload(parcel(10))
	unready := a.reserve(parcel(10))
	for _, blob := range []string{theirs, unready, newID()} {
		a.refuse(404, "not_found", "POST", "/v1/messages", letter(newID(), blob, b))
	}
	if o.count("SELECT count(*) FROM usage WHERE kind = 'send'") != 0 {
		t.Error("refused mail was counted")
	}
	for range sendsPerDay {
		a.send(newID(), "", b)
	}
	a.refuse(429, "too_many", "POST", "/v1/messages", letter(newID(), "", b))

	// 우편함은 나눠서 준다.
	seen, after := 0, "0"
	for {
		page := b.want(200, "GET", "/v1/inbox?after="+after, nil)
		items := page["items"].([]any)
		seen += len(items)
		if page["more"] == false {
			break
		}
		after = items[len(items)-1].(map[string]any)["id"].(string)
	}
	if seen != sendsPerDay {
		t.Errorf("%d letters", seen)
	}
	b.refuse(400, "bad_request", "GET", "/v1/inbox?after=x", nil)
}

func TestBlobRules(t *testing.T) {
	o := open(t)
	a, b := o.phone(), o.phone()
	content := parcel(1000)
	a.refuse(413, "too_large", "POST", "/v1/blobs", blobInfo{Size: maxBlob + 1, SHA256: hashOf(content)})
	a.refuse(400, "bad_request", "POST", "/v1/blobs", blobInfo{Size: 0, SHA256: hashOf(content)})
	a.refuse(400, "bad_request", "POST", "/v1/blobs", blobInfo{Size: 5, SHA256: []byte("x")})
	id := a.reserve(content)
	b.refuse(404, "not_found", "PUT", "/v1/blobs/"+id, content)
	a.refuse(422, "mismatch", "PUT", "/v1/blobs/"+id, parcel(1000))
	a.refuse(422, "mismatch", "PUT", "/v1/blobs/"+id, content[:999])
	a.refuse(422, "mismatch", "PUT", "/v1/blobs/"+id, append(content, 1))
	// 서명한 해시는 맞는데 내용이 다르거나, 길거나, 짧다.
	for _, body := range [][]byte{parcel(1000), append(content, 1), content[:10]} {
		r := a.request("PUT", "/v1/blobs/"+id, content)
		r.Body = http.NoBody
		r.Body = a.request("PUT", "/x", body).Body
		r.ContentLength = -1
		if w := o.do(r); w.Code != 422 && w.Code != 413 {
			t.Errorf("got %d %s", w.Code, w.Body)
		}
	}
	if o.files() != 0 {
		t.Error("a broken upload left a file")
	}
	a.want(204, "PUT", "/v1/blobs/"+id, content)

	// 한 사람이 맡길 수 있는 양
	big := blobInfo{Size: maxBlob, SHA256: hashOf(nil)}
	for range maxStored / maxBlob {
		a.want(200, "POST", "/v1/blobs", big)
	}
	a.refuse(507, "storage_full", "POST", "/v1/blobs", big)
	b.want(200, "POST", "/v1/blobs", big)
	// 작은 것을 많이 맡기는 것도 막는다.
	c := o.phone()
	small := blobInfo{Size: 1, SHA256: hashOf(nil)}
	for i := range maxBlobs {
		if i%500 == 0 {
			o.pass(time.Minute)
		}
		c.want(200, "POST", "/v1/blobs", small)
	}
	c.refuse(507, "storage_full", "POST", "/v1/blobs", small)
	o.mu.Lock()
	o.free = 0.19
	o.mu.Unlock()
	b.refuse(503, "server_full", "POST", "/v1/blobs", big)
	if !strings.Contains(o.logged(), "disk is almost full") {
		t.Error("a full disk is not in the log")
	}
}

// 디스크가 거의 차면 새로 맡지 않는다. 자리를 비우는 일은 계속 된다.
func TestAlmostFullDisk(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	c := o.phone()
	mid, blob, id := newID(), a.upload(parcel(10)), a.invite()
	again := map[string]any{"mid": mid, "blob": blob, "envelopes": []envelope{{b.uid, []byte("x")}}}
	a.want(200, "POST", "/v1/messages", again)
	other := a.upload(parcel(10))
	x := sealedBody{[]byte("x")}
	d, taken := o.phone(), a.invite()
	d.want(204, "POST", "/v1/invites/"+taken+"/accept", x)
	o.mu.Lock()
	o.free = 0.01
	o.mu.Unlock()
	a.refuse(503, "server_full", "POST", "/v1/messages", map[string]any{"mid": newID(), "envelopes": []envelope{{b.uid, []byte("x")}}})
	a.refuse(503, "server_full", "POST", "/v1/links", blobRef{other})
	c.refuse(503, "server_full", "POST", "/v1/blobs", blobInfo{Size: 1, SHA256: hashOf(nil)})
	c.refuse(503, "server_full", "POST", "/v1/invites", x)
	c.refuse(503, "server_full", "POST", "/v1/invites/"+id+"/accept", x)
	c.refuse(503, "server_full", "POST", "/v1/reports", x)
	// 답을 못 받아 다시 보낸 것은 새로 쌓이지 않는다.
	a.want(200, "POST", "/v1/messages", again)
	d.want(204, "POST", "/v1/invites/"+taken+"/accept", x)
	b.want(204, "POST", "/v1/inbox/"+b.inbox()[0]["id"].(string)+"/ack", nil)
	if o.files() != 1 {
		t.Error("the parcel was kept after everyone got it")
	}
	a.want(204, "DELETE", "/v1/friends/"+b.uid, nil)
}

func TestFilesArePrivate(t *testing.T) {
	o := open(t)
	path := filepath.Join(o.server.dir, "memory.db")
	check := func() {
		t.Helper()
		for _, p := range []string{path, path + "-wal", path + "-shm"} {
			if st, err := os.Stat(p); err != nil || st.Mode().Perm() != 0o600 {
				t.Errorf("%s is not private: %v", filepath.Base(p), err)
			}
		}
	}
	check()
	os.Chmod(path, 0o644) // 전에 만든 파일
	o.restart()
	o.phone()
	check()
}

func TestLinks(t *testing.T) {
	o := open(t)
	a, b := o.phone(), o.phone()
	content := parcel(5000)
	blob := a.upload(content)
	b.refuse(404, "not_found", "POST", "/v1/links", blobRef{blob})
	a.refuse(400, "bad_request", "POST", "/v1/links", blobRef{"x"})
	id := a.want(200, "POST", "/v1/links", blobRef{blob})["id"].(string)
	get := "/v1/links/" + id + "/blob"
	if w := o.do(b.request("HEAD", get, nil)); w.Code != 400 {
		t.Errorf("HEAD: %d", w.Code) // 횟수를 쓰면 아래에서 50번을 다 받지 못한다.
	}
	for range maxDownloads {
		r := b.request("GET", get, nil)
		r.Header.Set("Range", "bytes=0-1")
		if w := o.do(r); w.Code != 200 || !bytes.Equal(w.Body.Bytes(), content) {
			t.Fatalf("download: %d", w.Code)
		}
	}
	b.refuse(410, "ended", "GET", get, nil)
	b.want(204, "DELETE", "/v1/links/"+id, nil)
	if o.files() != 1 {
		t.Error("someone else ended the link")
	}
	a.want(204, "DELETE", "/v1/links/"+id, nil)
	if o.files() != 0 {
		t.Error("the parcel was kept")
	}
	b.refuse(410, "ended", "GET", get, nil)

	id = a.want(200, "POST", "/v1/links", blobRef{a.upload(content)})["id"].(string)
	o.pass(linkAge)
	b.refuse(410, "ended", "GET", "/v1/links/"+id+"/blob", nil)
}

func TestReports(t *testing.T) {
	o := open(t)
	a, b := o.phone(), o.phone()
	blob := a.upload(parcel(100))
	report := map[string]any{"sealed": []byte("only the operator can read this"), "blob": blob}
	b.refuse(404, "not_found", "POST", "/v1/reports", report)
	a.refuse(413, "too_large", "POST", "/v1/reports", map[string]any{"sealed": parcel(maxReport + 1)})
	a.want(204, "POST", "/v1/reports", report)
	// 신고한 사람이 떠나도 신고는 남고, 누구인지는 남지 않는다.
	a.want(204, "DELETE", "/v1/me", nil)
	if o.count("SELECT count(*) FROM reports") != 1 || o.files() != 1 {
		t.Error("the report is gone")
	}
	o.empty(a.uid)
	for range reportsPerDay {
		b.want(204, "POST", "/v1/reports", map[string]any{"sealed": []byte("x")})
	}
	b.refuse(429, "too_many", "POST", "/v1/reports", map[string]any{"sealed": []byte("x")})
}

// empty는 모든 표의 모든 칸을 뒤져 [text]가 없는지 본다.
func (o *office) empty(text string) {
	o.t.Helper()
	rows, err := o.server.db.Query(`SELECT m.name, p.name FROM sqlite_master m, pragma_table_info(m.name) p WHERE m.type = 'table'`)
	if err != nil {
		o.t.Fatal(err)
	}
	var columns [][2]string
	for rows.Next() {
		var c [2]string
		if err := rows.Scan(&c[0], &c[1]); err != nil {
			o.t.Fatal(err)
		}
		columns = append(columns, c)
	}
	rows.Close()
	if len(columns) < 40 {
		o.t.Fatalf("only %d columns", len(columns))
	}
	for _, c := range columns {
		if n := o.count(fmt.Sprintf("SELECT count(*) FROM %q WHERE instr(CAST(%q AS TEXT), ?) > 0", c[0], c[1]), text); n > 0 {
			o.t.Errorf("%s.%s still has it", c[0], c[1])
		}
	}
}

func TestDeleteMe(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	c := o.phone()
	a.want(204, "PUT", "/v1/push-token", map[string]string{"platform": "ios", "token": strings.Repeat("cd", 32)})
	a.want(204, "PUT", "/v1/blocks/"+c.uid, nil)
	c.want(204, "PUT", "/v1/blocks/"+a.uid, nil)
	a.invite()
	a.send(newID(), a.upload(parcel(10)), b)
	b.send(newID(), b.upload(parcel(10)), a)
	a.want(200, "POST", "/v1/links", blobRef{a.upload(parcel(10))})
	a.upload(parcel(10))
	a.want(204, "DELETE", "/v1/me", nil)
	a.refuse(401, "unknown_device", "GET", "/v1/inbox", nil)
	if o.files() != 0 {
		t.Errorf("%d files are left", o.files())
	}
	if len(b.inbox()) != 0 {
		t.Error("mail is left")
	}
	o.empty(a.uid)
}

func TestSweep(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	ctx := context.Background()
	sweep := func() {
		t.Helper()
		if err := o.server.Sweep(ctx); err != nil {
			t.Fatal(err)
		}
	}
	a.send(newID(), a.upload(parcel(10)), b)
	a.want(200, "POST", "/v1/links", blobRef{a.upload(parcel(10))})
	a.want(204, "POST", "/v1/reports", map[string]any{"sealed": []byte("x"), "blob": a.upload(parcel(10))})
	a.invite()
	a.upload(parcel(10))
	a.reserve(parcel(10))
	sweep()
	if o.files() != 4 || o.count("SELECT count(*) FROM blobs") != 5 {
		t.Error("swept too early")
	}
	for _, step := range []struct {
		pass  time.Duration
		files int
	}{{unusedBlobAge + time.Second, 3}, {linkAge, 2}, {messageAge, 1}, {reportAge, 0}} {
		o.pass(step.pass)
		sweep()
		if o.files() != step.files || o.count("SELECT count(*) FROM blobs") != step.files {
			t.Errorf("after %v: %d files, want %d", step.pass, o.files(), step.files)
		}
	}
	for _, table := range []string{"nonces", "invites", "links", "messages", "sent", "reports", "usage"} {
		if n := o.count("SELECT count(*) FROM " + table); n != 0 {
			t.Errorf("%s has %d old rows", table, n)
		}
	}
	if o.count("SELECT count(*) FROM friends") != 2 {
		t.Error("friends are gone")
	}
}

func TestCopy(t *testing.T) {
	o := open(t)
	path := filepath.Join(o.server.dir, copyFile)
	count := func() int {
		t.Helper()
		if err := checkDB(path); err != nil {
			t.Fatal(err)
		}
		db, err := sql.Open("sqlite", "file:"+path+"?mode=ro&immutable=1")
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		var n int
		if err := db.QueryRow("SELECT count(*) FROM devices").Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	// 켜져 있어도 방금 온 것까지 담기고, 다시 만들면 새것으로 바뀐다. 반쪽이 남아 있어도 된다.
	if err := os.WriteFile(path+".tmp", []byte("half"), 0o600); err != nil {
		t.Fatal(err)
	}
	for want := 1; want <= 2; want++ {
		o.phone()
		if err := Copy(context.Background(), o.server.dir); err != nil {
			t.Fatal(err)
		}
		if n := count(); n != want {
			t.Errorf("%d devices, want %d", n, want)
		}
	}
	if info, err := os.Stat(path); err != nil || info.Mode().Perm() != 0o600 {
		t.Errorf("copy: %v %v", info, err)
	}
	if all, _ := filepath.Glob(filepath.Join(o.server.dir, "backups", "*")); len(all) != 0 {
		t.Errorf("copy among backups: %v", all)
	}

	// 하루가 지나면 지운다.
	for _, c := range []struct {
		age  time.Duration
		kept bool
	}{{copyAge - time.Hour, true}, {copyAge + time.Hour, false}} {
		at := o.now.Add(-c.age)
		if err := os.Chtimes(path, at, at); err != nil {
			t.Fatal(err)
		}
		if err := o.server.Sweep(context.Background()); err != nil {
			t.Fatal(err)
		}
		if _, err := os.Stat(path); (err == nil) != c.kept {
			t.Errorf("after %v: %v", c.age, err)
		}
	}
	if Copy(context.Background(), t.TempDir()) == nil {
		t.Error("copied nothing")
	}
}

func TestBackup(t *testing.T) {
	o := open(t)
	o.friends()
	for range 9 {
		for range 2 {
			if err := o.server.Backup(context.Background()); err != nil {
				t.Fatal(err)
			}
		}
		o.pass(24 * time.Hour)
	}
	all, _ := filepath.Glob(filepath.Join(o.server.dir, "backups", "*"))
	if len(all) != backupsKept {
		t.Errorf("%d backups", len(all))
	}
	db, err := openDB(all[len(all)-1])
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var n int
	if err := db.QueryRow("SELECT count(*) FROM friends").Scan(&n); err != nil || n != 2 {
		t.Errorf("backup has %d friends, %v", n, err)
	}
}

func TestReconcile(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	kept, lost := a.upload(parcel(10)), a.upload(parcel(10))
	a.send(newID(), kept, b)
	a.send(newID(), lost, b)
	dir := filepath.Join(o.server.dir, "blobs")
	os.Remove(filepath.Join(dir, lost))
	os.WriteFile(filepath.Join(dir, "up-1.tmp"), []byte("half"), 0o600)
	os.WriteFile(filepath.Join(dir, newID()), []byte("no row"), 0o600)
	o.restart()
	if o.files() != 1 || len(b.inbox()) != 1 || b.inbox()[0]["blob"].(map[string]any)["id"] != kept {
		t.Error("files and rows do not match")
	}
}

func TestNewerDatabaseIsRefused(t *testing.T) {
	o := open(t)
	if _, err := o.server.db.Exec("PRAGMA user_version = 99"); err != nil {
		t.Fatal(err)
	}
	if db, err := openDB(filepath.Join(o.server.dir, "memory.db")); err == nil {
		db.Close()
		t.Error("opened a newer database")
	}
}

func TestLogHasNoSecrets(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	r := a.request("GET", "/v1/inbox", nil)
	o.do(r)
	link := a.want(200, "POST", "/v1/links", blobRef{a.upload(parcel(10))})["id"].(string)
	o.do(httptest.NewRequest("GET", "/l/"+link, nil))
	log := o.logged()
	if !strings.Contains(log, `"route":"GET /v1/inbox"`) {
		t.Error("requests are not logged")
	}
	for name, secret := range map[string]string{
		"uid": a.uid, "friend": b.uid, "signature": r.Header.Get("Memory-Signature"), "link": link,
		"ip": strings.Split(a.ip, ":")[0], "test ip": "192.0.2.1",
	} {
		if strings.Contains(log, secret) {
			t.Errorf("%s is in the log", name)
		}
	}
}

func TestRequestLimit(t *testing.T) {
	o := open(t)
	p := o.phone()
	for range requestsPerMinute {
		o.do(httptest.NewRequest("GET", "/l/x", nil))
	}
	o.expect(httptest.NewRequest("GET", "/l/x", nil), 429, "too_many")
	p.want(200, "GET", "/v1/inbox", nil)
	o.expect(httptest.NewRequest("GET", "/healthz", nil), 200, "")
	o.pass(time.Minute)
	o.expect(httptest.NewRequest("GET", "/l/x", nil), 200, "")
}

func TestClientIP(t *testing.T) {
	for _, c := range []struct{ header, value, remote, want string }{
		{"", "9.9.9.9", "1.2.3.4:5", "1.2.3.4"},
		{"Real-Ip", "9.9.9.9", "1.2.3.4:5", "9.9.9.9"},
		{"Real-Ip", "", "1.2.3.4:5", "1.2.3.4"},
		{"", "", "[2001:db8:1:2:3:4:5:6]:5", "2001:db8:1:2::/64"},
		{"", "", "[::ffff:1.2.3.4]:5", "1.2.3.4"},
	} {
		r := httptest.NewRequest("GET", "/", nil)
		r.RemoteAddr = c.remote
		r.Header.Set("Real-Ip", c.value)
		if got := (&Server{cfg: Config{IPHeader: c.header}}).clientIP(r); got != c.want {
			t.Errorf("%+v: got %s", c, got)
		}
	}
}

func TestWeb(t *testing.T) {
	o := open(t)
	for path, words := range map[string][2]string{
		"/i/abc": {"친구가 초대했어요", "A friend invited you"},
		"/l/abc": {"사진이 도착했어요", "A photo is here for you"},
	} {
		for i, lang := range []string{"ko-KR,ko;q=0.9", "fr"} {
			r := httptest.NewRequest("GET", path, nil)
			r.Header.Set("Accept-Language", lang)
			w := o.do(r)
			body := w.Body.String()
			if w.Code != 200 || !strings.Contains(body, words[i]) {
				t.Errorf("%s %s: %d", path, lang, w.Code)
			}
			if strings.Contains(body, "http") || strings.Contains(body, " src=") {
				t.Errorf("%s loads something from outside", path)
			}
			// 화면에 나간 글이 보안 규칙의 해시와 같아야 브라우저가 돌린다.
			csp := w.Header().Get("Content-Security-Policy")
			for _, tag := range []string{"style", "script"} {
				_, rest, _ := strings.Cut(body, "<"+tag+">")
				text, _, ok := strings.Cut(rest, "</"+tag+">")
				if !ok || !strings.Contains(csp, sourceHash(text)) {
					t.Errorf("%s: %s is not allowed", path, tag)
				}
			}
		}
	}
	for _, path := range []string{"/.well-known/apple-app-site-association", "/.well-known/assetlinks.json"} {
		o.expect(httptest.NewRequest("GET", path, nil), 404, "not_found")
	}
	cfg := o.config(t.TempDir())
	cfg.AppleAppID, cfg.AndroidFingerprint = "TEAM.app.mie.memory", "AA:BB"
	s, err := New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	for path, want := range map[string]string{
		"/.well-known/apple-app-site-association": "TEAM.app.mie.memory", "/.well-known/assetlinks.json": "AA:BB",
	} {
		w := httptest.NewRecorder()
		s.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != 200 || w.Header().Get("Content-Type") != "application/json" || !strings.Contains(w.Body.String(), want) {
			t.Errorf("%s: %d %s", path, w.Code, w.Body)
		}
	}
}

// slow는 서명 확인을 마치고 본문을 기다리는 요청이다. 돌려준 함수를 부르면 나머지를 보낸다.
func (o *office) slow(r *http.Request) func() *httptest.ResponseRecorder {
	o.t.Helper()
	body := r.Body
	pr, pw := io.Pipe()
	r.Body = pr
	done := make(chan *httptest.ResponseRecorder)
	nonce := r.Header.Get("Memory-Nonce")
	go func() { done <- o.do(r) }()
	for range 500 {
		if o.count("SELECT count(*) FROM nonces WHERE nonce = ?", nonce) == 1 {
			return func() *httptest.ResponseRecorder {
				io.Copy(pw, body)
				pw.Close()
				return <-done
			}
		}
		time.Sleep(time.Millisecond)
	}
	o.t.Fatal("the request did not start")
	return nil
}

func TestRequestsDuringDeleteAndClaim(t *testing.T) {
	o := open(t)
	token := map[string]string{"platform": "ios", "token": strings.Repeat("ab", 32)}
	a, b := o.phone(), o.phone()
	content := parcel(1000)
	finish := []func() *httptest.ResponseRecorder{
		o.slow(a.request("PUT", "/v1/push-token", token)),
		o.slow(a.request("POST", "/v1/invites", sealedBody{[]byte("x")})),
		o.slow(a.request("POST", "/v1/invites/"+b.invite()+"/accept", sealedBody{[]byte("x")})),
		o.slow(a.request("POST", "/v1/blobs", blobInfo{Size: 10, SHA256: hashOf(content)})),
		o.slow(a.request("PUT", "/v1/blobs/"+a.reserve(content), content)),
	}
	a.want(204, "DELETE", "/v1/me", nil)
	for i, f := range finish {
		if w := f(); w.Code != 401 && w.Code != 404 {
			t.Errorf("%d: got %d %s", i, w.Code, w.Body)
		}
	}
	if o.files() != 0 {
		t.Error("the upload was kept")
	}
	o.pass(3 * clockSkew)
	if err := o.server.Sweep(context.Background()); err != nil {
		t.Fatal(err)
	}
	o.empty(a.uid)

	late := o.slow(b.request("PUT", "/v1/push-token", token))
	moved := *b
	moved.install = newID()
	moved.want(204, "POST", "/v1/devices/claim", moved.keyBody())
	if w := late(); w.Code != 409 || o.count("SELECT count(*) FROM push_tokens") != 0 {
		t.Errorf("the old phone could still write: %d", w.Code)
	}
}

func TestAcceptSurvivesBlockAndTime(t *testing.T) {
	o := open(t)
	a, b := o.phone(), o.phone()
	b.want(204, "POST", "/v1/invites/"+a.invite()+"/accept", sealedBody{[]byte("keys of b")})
	b.send(newID(), "", a)
	b.want(204, "PUT", "/v1/blocks/"+a.uid, nil)
	b.want(204, "DELETE", "/v1/blocks/"+a.uid, nil)
	o.pass(messageAge + time.Hour)
	if err := o.server.Sweep(context.Background()); err != nil {
		t.Fatal(err)
	}
	if box := a.inbox(); len(box) != 1 || box[0]["kind"] != "accept" {
		t.Errorf("inbox: %v", box)
	}
	b.want(204, "DELETE", "/v1/friends/"+a.uid, nil)
	if len(a.inbox()) != 0 {
		t.Error("the intro outlived the friendship")
	}
}

func TestReportBytes(t *testing.T) {
	o := open(t)
	a := o.phone()
	report := func(size int) (map[string]any, string) {
		id := a.upload(parcel(size))
		return map[string]any{"sealed": []byte("x"), "blob": id}, id
	}
	for range 3 {
		body, _ := report(maxBlob - 1)
		a.want(204, "POST", "/v1/reports", body)
	}
	body, id := report(1000)
	a.refuse(429, "too_many", "POST", "/v1/reports", body)
	if o.count("SELECT count(*) FROM blobs WHERE id = ? AND owner = ?", id, a.uid) != 1 {
		t.Error("a refused report took the parcel")
	}
	a.want(204, "POST", "/v1/reports", map[string]any{"sealed": []byte("x")})
}

func TestUploadsAtOnce(t *testing.T) {
	o := open(t)
	a, b := o.phone(), o.phone()
	content := parcel(1000)
	id := a.reserve(content)
	var finish []func() *httptest.ResponseRecorder
	for range uploadsAtOnce {
		finish = append(finish, o.slow(a.request("PUT", "/v1/blobs/"+id, content)))
	}
	for range 500 { // 서명 확인 뒤 자리를 차지할 때까지
		o.server.mu.Lock()
		n := o.server.uploads[a.uid]
		o.server.mu.Unlock()
		if n == uploadsAtOnce {
			break
		}
		time.Sleep(time.Millisecond)
	}
	a.refuse(429, "too_many", "PUT", "/v1/blobs/"+id, content)
	b.upload(content)
	for _, f := range finish {
		if w := f(); w.Code != 204 {
			t.Errorf("got %d %s", w.Code, w.Body)
		}
	}
	a.want(204, "PUT", "/v1/blobs/"+id, content)
	if o.files() != 2 || len(o.server.uploads) != 0 {
		t.Error("uploads were left behind")
	}
}

// 답을 못 받아 다시 올릴 때, 본문을 다 읽고 답해야 연결이 끊기지 않는다.
func TestRepeatedUploadIsRead(t *testing.T) {
	o := open(t)
	a := o.phone()
	content := parcel(1_000_000)
	id := a.upload(content)
	r := a.request("PUT", "/v1/blobs/"+id, content)
	body := bytes.NewReader(content)
	r.Body = io.NopCloser(body)
	o.expect(r, 204, "")
	if body.Len() != 0 {
		t.Errorf("%d bytes were not read", body.Len())
	}
}

func TestDisconnectAfterUpload(t *testing.T) {
	o := open(t)
	a := o.phone()
	content := parcel(1000)
	id := a.reserve(content)
	ctx, cancel := context.WithCancel(context.Background())
	r := a.request("PUT", "/v1/blobs/"+id, content).WithContext(ctx)
	// 마지막 바이트를 보내자마자 끊는다.
	r.Body = io.NopCloser(io.MultiReader(bytes.NewReader(content), readFunc(func([]byte) (int, error) {
		cancel()
		return 0, io.EOF
	})))
	o.do(r)
	if o.count("SELECT ready FROM blobs WHERE id = ?", id) != 1 || o.files() != 1 {
		t.Error("the file and the row do not match")
	}
}

type readFunc func([]byte) (int, error)

func (f readFunc) Read(b []byte) (int, error) { return f(b) }

func TestOrphansAreSwept(t *testing.T) {
	o := open(t)
	kept := o.phone().upload(parcel(10))
	dir := filepath.Join(o.server.dir, "blobs")
	for name, age := range map[string]time.Duration{newID(): 25 * time.Hour, "up-1.tmp": 25 * time.Hour, "up-2.tmp": time.Hour, kept: 25 * time.Hour} {
		path := filepath.Join(dir, name)
		if name != kept {
			os.WriteFile(path, []byte("x"), 0o600)
		}
		at := o.server.now().Add(-age)
		os.Chtimes(path, at, at)
	}
	if err := o.server.Sweep(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, kept)); err != nil || o.files() != 2 {
		t.Errorf("%d files, %v", o.files(), err)
	}
}

func TestOneServerPerFolder(t *testing.T) {
	o := open(t)
	half := filepath.Join(o.server.dir, "blobs", "up-1.tmp")
	os.WriteFile(half, []byte("still uploading"), 0o600)
	if s, err := New(o.config(o.server.dir)); err == nil {
		s.Close()
		t.Error("two servers share a folder")
	}
	if _, err := os.Stat(half); err != nil {
		t.Error("the second server deleted an upload")
	}
}

func TestHalfBackupIsRemoved(t *testing.T) {
	o := open(t)
	half := filepath.Join(o.server.dir, "backups", "memory-2020-01-01.db.tmp")
	os.WriteFile(half, []byte("half"), 0o600)
	if err := o.server.Backup(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(half); !os.IsNotExist(err) {
		t.Error("the half backup was kept")
	}
}

// 받는 사람이 오래 앱을 열지 않아도 한 친구가 우편함을 끝없이 채우지 못한다.
func TestInboxIsBounded(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	c := o.phone()
	a.befriend(c)
	if _, err := o.server.db.Exec(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ?)
		INSERT INTO messages (kind, mid, sender, recipient, sealed, created_at)
		SELECT 'envelope', 'm' || i, ?, ?, x'00', ? FROM n`, maxWaiting-1, a.uid, b.uid, o.now.Unix()); err != nil {
		t.Fatal(err)
	}
	result := func(p *phone, to *phone) any {
		return p.send(newID(), "", to)[to.uid]
	}
	if got := result(a, b); got != "sent" {
		t.Errorf("last one: %v", got)
	}
	if got := result(a, b); got != "undelivered" {
		t.Errorf("one too many: %v", got)
	}
	if got := result(a, c); got != "sent" {
		t.Errorf("another friend: %v", got)
	}
	b.want(204, "POST", fmt.Sprintf("/v1/inbox/%v/ack", b.inbox()[0]["id"]), nil)
	if got := result(a, b); got != "sent" {
		t.Errorf("after making room: %v", got)
	}
}

type stuckNotifier struct{ asked chan struct{} }

func (n stuckNotifier) Notify(ctx context.Context, _, _ string, _ News) error {
	select {
	case n.asked <- struct{}{}:
	default:
	}
	<-ctx.Done()
	return ctx.Err()
}

// Apple이 답하지 않아도 줄에 선 알림을 하나씩 기다리지 않고 꺼진다.
func TestCloseDoesNotWaitForEveryPush(t *testing.T) {
	o := open(t)
	dir := o.server.dir
	if err := o.server.Close(); err != nil {
		t.Fatal(err)
	}
	stuck := stuckNotifier{make(chan struct{}, 1)}
	cfg := o.config(dir)
	cfg.Notifier = stuck
	s, err := New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	o.server = s
	a, b := o.friends()
	b.want(204, "PUT", "/v1/push-token", map[string]string{"platform": "ios", "token": strings.Repeat("ab", 32)})
	for range 20 {
		a.send(newID(), "", b)
	}
	<-stuck.asked
	started := time.Now()
	o.restart()
	if took := time.Since(started); took > pushGrace+2*time.Second {
		t.Errorf("closing took %v", took)
	}
}

func TestRestoreFromBackup(t *testing.T) {
	o := open(t)
	a, b := o.friends()
	gone, back := o.phone(), o.phone()
	a.befriend(gone)
	if err := o.server.Backup(context.Background()); err != nil {
		t.Fatal(err)
	}
	day := o.now.UTC().Format(time.DateOnly)
	o.pass(time.Hour)
	late := o.phone()
	gone.want(204, "DELETE", "/v1/me", nil)
	back.want(204, "DELETE", "/v1/me", nil)
	o.pass(time.Second)
	back.want(204, "POST", "/v1/devices", back.keyBody())
	text, err := os.ReadFile(o.server.deletedPath())
	if err != nil || strings.Contains(string(text), gone.uid) {
		t.Fatalf("deleted list: %v %s", err, text)
	}

	for _, bad := range []string{"../memory", "2020-01-01", "", day + "-before-", day + "-before-010203"} {
		if Restore(o.server.dir, bad) == nil {
			t.Errorf("restored %q", bad)
		}
	}
	if err := Restore(o.server.dir, day); err != nil {
		t.Fatal(err)
	}
	late.want(200, "GET", "/v1/inbox", nil) // 다시 켜기 전에는 그대로다.
	o.restart()
	late.refuse(401, "unknown_device", "GET", "/v1/inbox", nil)
	for _, table := range []string{"devices WHERE uid", "friends WHERE friend"} {
		if n := o.count("SELECT count(*) FROM "+table+" = ?", gone.uid); n != 0 {
			t.Errorf("%s: %d rows came back", table, n)
		}
	}
	if o.count("SELECT count(*) FROM friends WHERE uid = ? AND friend = ?", a.uid, b.uid) != 1 {
		t.Error("friends are gone")
	}
	if _, err := os.Stat(filepath.Join(o.server.dir, restoreFile)); !os.IsNotExist(err) {
		t.Error("would restore again")
	}
	// 쓰던 DB도 남고, 다시 켜도 또 바뀌지 않는다.
	kept, _ := filepath.Glob(filepath.Join(o.server.dir, "backups", "*-before-*.db"))
	if len(kept) != 1 || checkDB(kept[0]) != nil {
		t.Errorf("old database: %v", kept)
	}
	fresh := o.phone()
	o.restart()
	fresh.want(200, "GET", "/v1/inbox", nil)

	// 되돌린 것도 취소할 수 있다.
	name := strings.TrimSuffix(strings.TrimPrefix(filepath.Base(kept[0]), "memory-"), ".db")
	if err := Restore(o.server.dir, name); err != nil {
		t.Fatal(err)
	}
	o.pass(time.Second)
	o.restart()
	late.want(200, "GET", "/v1/inbox", nil)

	// 지운 뒤 같은 이름표로 다시 등록한 것은 남는다.
	back.want(204, "POST", "/v1/devices", back.keyBody())
	o.restart()
	back.want(200, "GET", "/v1/inbox", nil)

	o.pass(deletedAge + time.Hour)
	if err := o.server.Sweep(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(o.server.deletedPath()); !os.IsNotExist(err) {
		t.Error("the deleted list stays forever")
	}
}

func TestRestoreRefusesBrokenBackup(t *testing.T) {
	o := open(t)
	path := filepath.Join(o.server.dir, "backups", "memory-2026-01-02.db")
	if err := os.WriteFile(path, []byte("not a database, only text that is long enough"), 0o600); err != nil {
		t.Fatal(err)
	}
	if Restore(o.server.dir, "2026-01-02") == nil {
		t.Error("restored a broken file")
	}
}

func TestBan(t *testing.T) {
	o := open(t)
	bad, b := o.friends()
	if Ban(o.server.dir, "../x") == nil {
		t.Error("banned a path")
	}
	for range 2 { // 두 번 해도 같다.
		if err := Ban(o.server.dir, bad.uid); err != nil {
			t.Fatal(err)
		}
	}
	bad.refuse(401, "unknown_device", "GET", "/v1/inbox", nil)
	bad.refuse(429, "too_many", "POST", "/v1/devices", bad.keyBody())
	if o.count("SELECT count(*) FROM friends WHERE uid = ?1 OR friend = ?1", bad.uid) != 0 {
		t.Error("still friends")
	}
	b.want(200, "GET", "/v1/inbox", nil)
	o.restart()
	bad.refuse(429, "too_many", "POST", "/v1/devices", bad.keyBody())
	if Unban(o.server.dir, b.uid) == nil {
		t.Error("unbanned someone who was not banned")
	}
	if err := Unban(o.server.dir, bad.uid); err != nil {
		t.Fatal(err)
	}
	bad.want(204, "POST", "/v1/devices", bad.keyBody())
}
