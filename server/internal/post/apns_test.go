package post

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestAPNs(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	p8 := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
	status, reason := 200, ""
	var got *http.Request
	var body string
	apple := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		got, body = r, string(b)
		w.WriteHeader(status)
		if status != 200 {
			json.NewEncoder(w).Encode(map[string]string{"reason": reason})
		}
	}))
	apple.EnableHTTP2 = true
	apple.StartTLS()
	defer apple.Close()

	for _, bad := range [][3]string{{"oops", "K", "T"}, {string(p8), "", "T"}, {string(p8), "K", ""}} {
		if _, err := NewAPNs([]byte(bad[0]), bad[1], bad[2], "app"); err == nil {
			t.Error("bad key was taken")
		}
	}
	a, err := NewAPNs(p8, "KEY", "TEAM", "app.mie.memory")
	if err != nil {
		t.Fatal(err)
	}
	now := time.Unix(1_800_000_000, 0)
	a.now = func() time.Time { return now }
	a.client = apple.Client()
	a.hosts = map[string]string{"ios": apple.URL, "ios-sandbox": apple.URL + "/sandbox"}
	token := strings.Repeat("ab", 32)
	send := func(platform string) error { return a.Notify(context.Background(), platform, token, NewsPhoto) }

	if err := send("ios"); err != nil {
		t.Fatal(err)
	}
	if got.ProtoMajor != 2 || got.URL.Path != "/3/device/"+token {
		t.Errorf("sent %s to %s", got.Proto, got.URL.Path)
	}
	for name, want := range map[string]string{
		"apns-topic": "app.mie.memory", "apns-push-type": "alert", "apns-collapse-id": "PUSH_PHOTO",
	} {
		if got.Header.Get(name) != want {
			t.Errorf("%s = %q", name, got.Header.Get(name))
		}
	}
	if body != `{"aps":{"alert":{"loc-key":"PUSH_PHOTO"},"sound":"default"}}` {
		t.Errorf("body %s", body)
	}
	pass := strings.TrimPrefix(got.Header.Get("authorization"), "bearer ")
	parts := strings.Split(pass, ".")
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	hash := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(&key.PublicKey, hash[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Error("signature does not match")
	}
	claims, _ := base64.RawURLEncoding.DecodeString(parts[1])
	if string(claims) != `{"iat":1800000000,"iss":"TEAM"}` {
		t.Errorf("claims %s", claims)
	}

	now = now.Add(49 * time.Minute)
	send("ios-sandbox")
	if got.Header.Get("authorization") != "bearer "+pass || !strings.HasPrefix(got.URL.Path, "/sandbox/") {
		t.Error("the pass was not kept, or it went to the wrong server")
	}
	now = now.Add(2 * time.Minute)
	send("ios")
	if got.Header.Get("authorization") == "bearer "+pass {
		t.Error("the old pass was used")
	}

	status, reason = 410, "Unregistered"
	if err := send("ios"); err != ErrGone {
		t.Errorf("gone: %v", err)
	}
	status, reason = 500, "InternalServerError"
	if err := send("ios"); err == nil || err == ErrGone {
		t.Errorf("failed: %v", err)
	}
	apple.Close()
	if err := send("ios"); err == nil || strings.Contains(err.Error(), token) {
		t.Errorf("no answer: %v", err)
	}
}
