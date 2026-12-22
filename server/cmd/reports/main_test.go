package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/crypto/nacl/box"
	"golang.org/x/crypto/nacl/secretbox"
)

func TestKeygenKeepsTheOldKey(t *testing.T) {
	path := filepath.Join(t.TempDir(), "key")
	var out bytes.Buffer
	if err := run([]string{"keygen", path}, &out); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("key file: %v %v", info, err)
	}
	private, _ := os.ReadFile(path)
	if strings.Contains(out.String(), strings.TrimSpace(string(private))) {
		t.Error("the private key was printed")
	}
	public, _, err := readKey(path)
	if err != nil || !strings.Contains(out.String(), "MEMORY_REPORT_KEY="+b64.EncodeToString(public[:])) {
		t.Errorf("printed key does not match: %v", err)
	}
	if err := run([]string{"keygen", path}, &out); err == nil {
		t.Error("the old key was overwritten")
	}
}

func TestOpen(t *testing.T) {
	dir, to := t.TempDir(), t.TempDir()
	path := filepath.Join(dir, "key")
	if err := keygen(path, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	public, _, err := readKey(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(dir, "blobs"), 0o700); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite", filepath.Join(dir, "memory.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.Exec("CREATE TABLE reports (id TEXT, sealed BLOB, blob TEXT, created_at INTEGER)"); err != nil {
		t.Fatal(err)
	}
	add := func(id, name string, broken bool) {
		var key [32]byte
		var nonce [24]byte
		rand.Read(key[:])
		rand.Read(nonce[:])
		front, back := []byte("\xff\xd8front"), []byte("\xff\xd8back")
		plain := append([]byte{0, 0, 0, byte(len(front))}, front...)
		plain = append(append(plain, 0, 0, 0, byte(len(back))), back...)
		locked := secretbox.Seal(nonce[:], plain, &nonce, &key)
		hash := sha256.Sum256(locked)
		if broken {
			locked[30] ^= 1
		}
		text, _ := json.Marshal(report{V: 1, Reason: "abuse", From: "someone", Name: name,
			Key: b64.EncodeToString(key[:]), Sha: b64.EncodeToString(hash[:])})
		sealed, _ := box.SealAnonymous(nil, text, public, rand.Reader)
		if err := os.WriteFile(filepath.Join(dir, "blobs", id), locked, 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := db.Exec("INSERT INTO reports VALUES (?, ?, ?, 1700000000)", id, sealed, id); err != nil {
			t.Fatal(err)
		}
	}
	good, bad := strings.Repeat("a", 22), strings.Repeat("b", 22)
	add(bad, "x", true)
	add(good, "line\nbreak", false)

	var out bytes.Buffer
	open := func() string {
		out.Reset()
		if err := run([]string{"open", "-key", path, "-dir", dir, "-out", to}, &out); err != nil {
			t.Fatal(err)
		}
		return out.String()
	}
	if got := open(); !strings.Contains(got, "새로 연 신고 1개, 전에 연 신고 0개, 열지 못한 신고 1개") {
		t.Errorf("got %q", got)
	}
	found, _ := filepath.Glob(filepath.Join(to, "*", "*"))
	if len(found) != 3 {
		t.Fatalf("files: %v", found)
	}
	for _, f := range found {
		b, _ := os.ReadFile(f)
		switch filepath.Base(f) {
		case "앞면.jpg":
			if string(b) != "\xff\xd8front" {
				t.Errorf("front: %q", b)
			}
		case "신고.txt":
			// 이름에 줄바꿈을 넣어 다른 내용처럼 꾸밀 수 없다.
			if !strings.Contains(string(b), `"line\nbreak"`) {
				t.Errorf("text: %s", b)
			}
		}
	}
	if got := open(); !strings.Contains(got, "전에 연 신고 1개") {
		t.Errorf("got %q", got)
	}

	other := filepath.Join(dir, "other")
	if err := keygen(other, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	out.Reset()
	if err := run([]string{"open", "-key", other, "-dir", dir, "-out", t.TempDir()}, &out); err != nil ||
		!strings.Contains(out.String(), "열지 못한 신고 2개") {
		t.Errorf("the wrong key: %v %q", err, out.String())
	}
}
