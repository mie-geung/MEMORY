package post

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"sync"
	"time"
)

// ErrGone은 그 알림 주소를 더는 쓸 수 없다는 뜻이다. 앱을 지웠거나 알림 주소가 바뀌었다.
var ErrGone = errors.New("push token is gone")

// APNs는 Apple 알림 서버로 직접 보낸다. 글은 앱 안에 있어서 이름만 넘긴다.
// 그래서 휴대폰의 언어로 보이고, 서버와 Apple은 누가 무엇을 보냈는지 모른다.
type APNs struct {
	key           *ecdsa.PrivateKey
	keyID, teamID string
	topic         string
	client        *http.Client
	hosts         map[string]string
	now           func() time.Time

	mu    sync.Mutex
	pass  string
	until time.Time
}

// NewAPNs는 Apple 개발자 사이트에서 받은 열쇠(.p8)의 내용으로 만든다.
func NewAPNs(p8 []byte, keyID, teamID, topic string) (*APNs, error) {
	block, _ := pem.Decode(p8)
	if block == nil || keyID == "" || teamID == "" {
		return nil, errors.New("bad push key")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, errors.New("bad push key")
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok || key.Curve.Params().BitSize != 256 {
		return nil, errors.New("bad push key")
	}
	return &APNs{
		key: key, keyID: keyID, teamID: teamID, topic: topic,
		client: &http.Client{Timeout: 10 * time.Second},
		hosts: map[string]string{
			"ios":         "https://api.push.apple.com",
			"ios-sandbox": "https://api.sandbox.push.apple.com",
		},
		now: time.Now,
	}, nil
}

// token은 Apple이 알아보는 출입증이다. 20분에서 60분 사이에 한 번 새로 만들어야 한다.
func (a *APNs) token() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := a.now()
	if now.Before(a.until) {
		return a.pass, nil
	}
	part := func(v any) string {
		b, _ := json.Marshal(v)
		return base64.RawURLEncoding.EncodeToString(b)
	}
	body := part(map[string]string{"alg": "ES256", "kid": a.keyID}) + "." +
		part(map[string]any{"iss": a.teamID, "iat": now.Unix()})
	hash := sha256.Sum256([]byte(body))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, hash[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	a.pass = body + "." + base64.RawURLEncoding.EncodeToString(sig)
	a.until = now.Add(50 * time.Minute)
	return a.pass, nil
}

// Notify는 알림 하나를 보낸다. 오류에는 알림 주소가 섞이지 않는다.
func (a *APNs) Notify(ctx context.Context, platform, token string, news News) error {
	host, ok := a.hosts[platform]
	if !ok {
		return fmt.Errorf("unknown platform %q", platform)
	}
	pass, err := a.token()
	if err != nil {
		return err
	}
	body, _ := json.Marshal(map[string]any{
		"aps": map[string]any{
			"alert": map[string]string{"loc-key": string(news)},
			"sound": "default",
		},
	})
	req, err := http.NewRequestWithContext(ctx, "POST", host+"/3/device/"+token, bytes.NewReader(body))
	if err != nil {
		return errors.New("bad push address")
	}
	req.Header.Set("authorization", "bearer "+pass)
	req.Header.Set("apns-topic", a.topic)
	req.Header.Set("apns-push-type", "alert")
	req.Header.Set("apns-priority", "10")
	// 휴대폰이 꺼져 있으면 하루 동안 기다렸다가 전한다.
	req.Header.Set("apns-expiration", strconv.FormatInt(a.now().Add(24*time.Hour).Unix(), 10))
	// 여러 장이 와도 알림은 하나로 겹친다.
	req.Header.Set("apns-collapse-id", string(news))
	res, err := a.client.Do(req)
	if err != nil {
		// 기본 오류에는 알림 주소가 든 URL이 섞인다.
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return errors.New("push server did not answer")
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusOK {
		return nil
	}
	var answer struct {
		Reason string `json:"reason"`
	}
	json.NewDecoder(io.LimitReader(res.Body, 4<<10)).Decode(&answer)
	switch answer.Reason {
	case "BadDeviceToken", "Unregistered", "ExpiredToken":
		return ErrGone
	case "ExpiredProviderToken":
		a.mu.Lock()
		a.until = time.Time{}
		a.mu.Unlock()
	}
	return fmt.Errorf("push refused: %d %.40q", res.StatusCode, answer.Reason)
}
