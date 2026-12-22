package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	mrand "math/rand/v2"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"golang.org/x/crypto/blake2b"
)

// 테스트 프로그램이 자기 자신을 서버로 다시 켠다. 그래야 진짜로 강제로 끌 수 있다.
func TestMain(m *testing.M) {
	if os.Getenv("MEMORY_TEST_SERVER") == "1" {
		main()
		return
	}
	os.Exit(m.Run())
}

var b64 = base64.RawURLEncoding

func random(n int) []byte {
	b := make([]byte, n)
	rand.Read(b)
	return b
}

type server struct {
	dir, addr string
	cmd       *exec.Cmd
}

func start(t *testing.T, dir string) *server {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	s := &server{dir: dir, addr: l.Addr().String()}
	l.Close()
	s.cmd = exec.Command(os.Args[0])
	s.cmd.Env = append(os.Environ(), "MEMORY_TEST_SERVER=1", "MEMORY_DIR="+dir, "MEMORY_ADDR="+s.addr)
	s.cmd.Stderr = os.Stderr
	if err := s.cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.cmd.Process.Kill() })
	for range 200 {
		if res, err := http.Get("http://" + s.addr + "/healthz"); err == nil {
			res.Body.Close()
			return s
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("the server did not start")
	return nil
}

type phone struct {
	key          ed25519.PrivateKey
	uid, install string
}

func newPhone() *phone {
	pub, key, _ := ed25519.GenerateKey(rand.Reader)
	h, _ := blake2b.New(16, nil)
	h.Write(pub)
	return &phone{key, b64.EncodeToString(h.Sum(nil)), b64.EncodeToString(random(16))}
}

// call은 서명해서 보내고 답을 [out]에 담는다. 서버가 꺼지면 오류다.
func (p *phone) call(s *server, method, path string, body, out any) error {
	raw, ok := body.([]byte)
	if !ok && body != nil {
		raw, _ = json.Marshal(body)
	}
	hash := sha256.Sum256(raw)
	now, nonce := strconv.FormatInt(time.Now().Unix(), 10), b64.EncodeToString(random(16))
	text := strings.Join([]string{"memory-request-v1", method, path, now, nonce, p.install, b64.EncodeToString(hash[:])}, "\n")
	r, _ := http.NewRequest(method, "http://"+s.addr+path, bytes.NewReader(raw))
	for k, v := range map[string]string{
		"Uid": p.uid, "Install": p.install, "Time": now, "Nonce": nonce, "Body": b64.EncodeToString(hash[:]),
		"Signature": b64.EncodeToString(ed25519.Sign(p.key, []byte(text))),
	} {
		r.Header.Set("Memory-"+k, v)
	}
	res, err := http.DefaultClient.Do(r)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	got, err := io.ReadAll(res.Body)
	if err != nil {
		return err
	}
	if res.StatusCode >= 300 {
		return fmt.Errorf("%s %s: %d %s", method, path, res.StatusCode, got)
	}
	if b, ok := out.(*[]byte); ok {
		*b = got
		return nil
	}
	if out != nil {
		return json.Unmarshal(got, out)
	}
	return nil
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func (p *phone) register(t *testing.T, s *server) {
	t.Helper()
	must(t, p.call(s, "POST", "/v1/devices", map[string]any{"sign_pub": []byte(p.key.Public().(ed25519.PublicKey))}, nil))
}

type mailbox struct {
	Items []struct {
		ID, Mid string
		Blob    *struct {
			ID     string
			SHA256 []byte
		}
	}
	More bool
}

// 올리고 보내는 도중 강제로 끄기를 되풀이한다.
// "보냈다"고 답한 것은 모두 온전히 도착하고, DB와 파일은 언제나 맞아야 한다.
func TestKilledWhileUploading(t *testing.T) {
	dir := t.TempDir()
	var st syscall.Statfs_t
	must(t, syscall.Statfs(dir, &st))
	if float64(st.Bavail)/float64(st.Blocks) < 0.2 {
		t.Skip("this disk is almost full, so the server refuses uploads")
	}
	receiver := newPhone()
	kept, cut := 0, 0
	for round := range 10 {
		s := start(t, dir)
		if round == 0 {
			receiver.register(t, s)
		}
		sender := newPhone()
		sender.register(t, s)
		sealed := map[string]any{"sealed": []byte("hello")}
		var invite struct{ ID string }
		must(t, sender.call(s, "POST", "/v1/invites", sealed, &invite))
		must(t, receiver.call(s, "POST", "/v1/invites/"+invite.ID+"/accept", sealed, nil))

		var mu sync.Mutex
		sent := map[string][32]byte{} // 서버가 "보냈다"고 답한 것
		first := make(chan struct{})  // 첫 편지가 도착한 뒤에 끈다. 느린 디스크에서도 빈 시험이 되지 않는다.
		var once sync.Once
		var wg sync.WaitGroup
		for range 4 {
			wg.Go(func() {
				for {
					content := random(400_000)
					hash := sha256.Sum256(content)
					var blob struct{ ID string }
					mid := b64.EncodeToString(random(16))
					err := sender.call(s, "POST", "/v1/blobs", map[string]any{"size": len(content), "sha256": hash[:]}, &blob)
					if err == nil {
						err = sender.call(s, "PUT", "/v1/blobs/"+blob.ID, content, nil)
					}
					if err == nil {
						err = sender.call(s, "POST", "/v1/messages", map[string]any{"mid": mid, "blob": blob.ID,
							"envelopes": []any{map[string]any{"to": receiver.uid, "sealed": []byte("x")}}}, nil)
					}
					mu.Lock()
					if err != nil {
						cut++
						mu.Unlock()
						return
					}
					sent[mid] = hash
					mu.Unlock()
					once.Do(func() { close(first) })
				}
			})
		}
		select {
		case <-first:
		case <-time.After(time.Minute):
			t.Error("no letter arrived in a minute")
		}
		time.Sleep(time.Duration(mrand.IntN(250)) * time.Millisecond)
		must(t, s.cmd.Process.Kill())
		s.cmd.Wait()
		wg.Wait()

		s = start(t, dir)
		checkFiles(t, dir)
		var box mailbox
		for more, after := true, "0"; more; {
			var page mailbox
			must(t, receiver.call(s, "GET", "/v1/inbox?after="+after, nil, &page))
			box.Items = append(box.Items, page.Items...)
			if more = page.More && len(page.Items) > 0; more {
				after = page.Items[len(page.Items)-1].ID
			}
		}
		for _, m := range box.Items {
			if m.Blob == nil {
				t.Fatal("mail without a parcel")
			}
			var got []byte
			must(t, receiver.call(s, "GET", "/v1/blobs/"+m.Blob.ID, nil, &got))
			hash := sha256.Sum256(got)
			if !bytes.Equal(hash[:], m.Blob.SHA256) {
				t.Fatal("broken parcel")
			}
			if want, ok := sent[m.Mid]; ok && want != hash {
				t.Fatal("wrong parcel")
			}
			delete(sent, m.Mid)
			kept++
			must(t, receiver.call(s, "POST", "/v1/inbox/"+m.ID+"/ack", nil, nil))
		}
		if len(sent) > 0 {
			t.Fatalf("round %d: %d sent letters are lost", round, len(sent))
		}
		checkFiles(t, dir)
		must(t, s.cmd.Process.Signal(syscall.SIGTERM))
		if err := s.cmd.Wait(); err != nil {
			t.Fatalf("did not stop cleanly: %v", err)
		}
	}
	if kept == 0 || cut == 0 {
		t.Fatalf("nothing was tested: %d kept, %d cut", kept, cut)
	}
	t.Logf("%d letters arrived, %d were cut", kept, cut)
}

func checkFiles(t *testing.T, dir string) {
	t.Helper()
	db, err := sql.Open("sqlite", "file:"+filepath.Join(dir, "memory.db"))
	must(t, err)
	defer db.Close()
	var ok string
	must(t, db.QueryRow("PRAGMA integrity_check").Scan(&ok))
	if ok != "ok" {
		t.Fatal(ok)
	}
	rows, err := db.Query("SELECT id, size, sha256 FROM blobs WHERE ready = 1")
	must(t, err)
	defer rows.Close()
	want := 0
	for rows.Next() {
		var id string
		var size int
		var hash []byte
		must(t, rows.Scan(&id, &size, &hash))
		got, err := os.ReadFile(filepath.Join(dir, "blobs", id))
		must(t, err)
		if sum := sha256.Sum256(got); len(got) != size || !bytes.Equal(sum[:], hash) {
			t.Fatal("a ready parcel is broken")
		}
		want++
	}
	files, err := os.ReadDir(filepath.Join(dir, "blobs"))
	must(t, err)
	if len(files) != want {
		t.Fatalf("%d files for %d rows", len(files), want)
	}
}
