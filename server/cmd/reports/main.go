// reports는 운영자가 자기 맥에서 신고를 여는 도구다. 신고를 여는 비밀 열쇠는
// 운영자의 맥에만 있고, 서버와 저장소에는 넣지 않는다.
//
//	go run ./cmd/reports keygen ~/memory-report.key
//	go run ./cmd/reports open -key ~/memory-report.key -dir data -out ~/신고
package main

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"

	"golang.org/x/crypto/curve25519"
	"golang.org/x/crypto/nacl/box"
	"golang.org/x/crypto/nacl/secretbox"
	_ "modernc.org/sqlite"
)

var b64 = base64.RawURLEncoding

func main() {
	if err := run(os.Args[1:], os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(args []string, out io.Writer) error {
	if len(args) == 2 && args[0] == "keygen" {
		return keygen(args[1], out)
	}
	if len(args) > 0 && args[0] == "open" {
		flags := flag.NewFlagSet("open", flag.ContinueOnError)
		key := flags.String("key", "", "신고를 여는 비밀 열쇠 파일")
		dir := flags.String("dir", "data", "서버가 맡은 것을 둔 폴더")
		to := flags.String("out", "", "연 신고를 넣을 폴더")
		if err := flags.Parse(args[1:]); err != nil {
			return err
		}
		if *key != "" && *to != "" && flags.NArg() == 0 {
			return openAll(*key, *dir, *to, out)
		}
	}
	return errors.New("쓰는 법:\n  reports keygen 열쇠파일\n  reports open -key 열쇠파일 -dir 서버폴더 -out 넣을폴더")
}

// keygen은 이미 있는 파일을 덮어쓰지 않는다. 옛 열쇠를 잃으면 옛 신고를 못 연다.
func keygen(path string, out io.Writer) error {
	public, private, err := box.GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	_, err = f.WriteString(b64.EncodeToString(private[:]) + "\n")
	if err = errors.Join(err, f.Close()); err != nil {
		return err
	}
	fmt.Fprintf(out, "비밀 열쇠를 %s에 넣었어요. 이 파일은 아무에게도 주지 말고 따로 보관하세요.\n\n", path)
	fmt.Fprintf(out, "앱을 빌드할 때 넣을 공개 열쇠:\n--dart-define=MEMORY_REPORT_KEY=%s\n", b64.EncodeToString(public[:]))
	return nil
}

func readKey(path string) (public, private *[32]byte, err error) {
	text, err := os.ReadFile(path)
	if err != nil {
		return nil, nil, err
	}
	raw, err := b64.DecodeString(strings.TrimSpace(string(text)))
	if err != nil || len(raw) != 32 {
		return nil, nil, errors.New("열쇠 파일이 아니에요")
	}
	private = (*[32]byte)(raw)
	point, err := curve25519.X25519(raw, curve25519.Basepoint)
	if err != nil {
		return nil, nil, err
	}
	return (*[32]byte)(point), private, nil
}

// report는 휴대폰이 잠근 신고의 안쪽이다. 신고한 사람이 적은 것이라 확인된 사실이 아니다.
type report struct {
	V      int    `json:"v"`
	Reason string `json:"reason"`
	From   string `json:"from"`
	Name   string `json:"name"`
	Key    string `json:"key"`
	Sha    string `json:"sha"`
	At     int64  `json:"at"`
}

var reasons = map[string]string{
	"abuse":  "괴롭히거나 겁을 줘요",
	"sexual": "성적인 내용이에요",
	"danger": "폭력적이거나 위험해요",
	"spam":   "광고나 사기예요",
	"other":  "다른 이유예요",
}

func openAll(keyPath, dir, to string, out io.Writer) error {
	public, private, err := readKey(keyPath)
	if err != nil {
		return err
	}
	file := filepath.Join(dir, "memory.db")
	if _, err := os.Stat(file); err != nil {
		return err
	}
	db, err := sql.Open("sqlite", (&url.URL{Scheme: "file", Opaque: url.PathEscape(file), RawQuery: "mode=ro"}).String())
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.Query("SELECT id, sealed, coalesce(blob, ''), created_at FROM reports ORDER BY created_at, id")
	if err != nil {
		return err
	}
	defer rows.Close()
	var opened, known, failed int
	for rows.Next() {
		var id, blob string
		var sealed []byte
		var at int64
		if err := rows.Scan(&id, &sealed, &blob, &at); err != nil {
			return err
		}
		if !validID.MatchString(id) || blob != "" && !validID.MatchString(blob) {
			return errors.New("서버 기록이 이상해요")
		}
		folder := filepath.Join(to, time.Unix(at, 0).Format("2006-01-02")+" "+id)
		if _, err := os.Stat(folder); err == nil {
			known++
			continue
		}
		r, pictures, err := unseal(sealed, filepath.Join(dir, "blobs"), blob, public, private)
		if err != nil {
			// 하나가 이상해도 나머지는 연다.
			fmt.Fprintf(out, "열지 못함 %s: %v\n", id, err)
			failed++
			continue
		}
		if err := write(folder, r, pictures, time.Unix(at, 0)); err != nil {
			return err
		}
		opened++
	}
	if err := rows.Err(); err != nil {
		return err
	}
	fmt.Fprintf(out, "새로 연 신고 %d개, 전에 연 신고 %d개, 열지 못한 신고 %d개\n", opened, known, failed)
	return nil
}

var validID = regexp.MustCompile(`^[A-Za-z0-9_-]{22}$`)

func unseal(sealed []byte, blobs, blob string, public, private *[32]byte) (*report, [][]byte, error) {
	text, ok := box.OpenAnonymous(nil, sealed, public, private)
	if !ok {
		return nil, nil, errors.New("이 열쇠로 잠근 신고가 아니에요")
	}
	var r report
	if err := json.Unmarshal(text, &r); err != nil || r.V != 1 {
		return nil, nil, errors.New("모르는 형식이에요")
	}
	if blob == "" {
		return &r, nil, nil
	}
	locked, err := os.ReadFile(filepath.Join(blobs, blob))
	if err != nil {
		return nil, nil, errors.New("사진 꾸러미가 없어요")
	}
	hash := sha256.Sum256(locked)
	key, err := b64.DecodeString(r.Key)
	if err != nil || len(key) != 32 || len(locked) < 24 || b64.EncodeToString(hash[:]) != r.Sha {
		return nil, nil, errors.New("사진 꾸러미가 신고와 달라요")
	}
	plain, ok := secretbox.Open(nil, locked[24:], (*[24]byte)(locked[:24]), (*[32]byte)(key))
	if !ok {
		return nil, nil, errors.New("사진 꾸러미가 열리지 않아요")
	}
	pictures, err := split(plain)
	return &r, pictures, err
}

// split은 '길이(4바이트) + 그림'이 이어진 것을 나눈다.
func split(b []byte) ([][]byte, error) {
	var all [][]byte
	for len(b) > 0 {
		if len(b) < 4 {
			return nil, errors.New("사진 꾸러미가 잘렸어요")
		}
		size := binary.BigEndian.Uint32(b)
		b = b[4:]
		if uint64(size) > uint64(len(b)) || size < 3 || b[0] != 0xFF || b[1] != 0xD8 || len(all) == 2 {
			return nil, errors.New("사진 꾸러미가 이상해요")
		}
		all = append(all, b[:size])
		b = b[size:]
	}
	return all, nil
}

func write(folder string, r *report, pictures [][]byte, at time.Time) error {
	// 도중에 멈춰도 반쯤 연 것이 '전에 연 신고'로 남지 않게 다 쓴 뒤에 이름을 붙인다.
	temp := folder + ".tmp"
	if err := errors.Join(os.RemoveAll(temp), os.MkdirAll(temp, 0o700)); err != nil {
		return err
	}
	reason, ok := reasons[r.Reason]
	if !ok {
		reason = strconv.Quote(r.Reason)
	}
	text := fmt.Sprintf(`신고한 때: %s
이유: %s
보낸 사람의 이름표: %s
보낸 사람의 이름: %s
사진을 받은 때: %s

신고한 휴대폰이 적은 내용이에요. 서버는 누가 보냈는지 확인할 수 없어요.
`, at.Format("2006-01-02 15:04"), reason, strconv.Quote(r.From), strconv.Quote(r.Name),
		time.UnixMilli(r.At).Format("2006-01-02 15:04"))
	if err := os.WriteFile(filepath.Join(temp, "신고.txt"), []byte(text), 0o600); err != nil {
		return err
	}
	for i, picture := range pictures {
		name := []string{"앞면.jpg", "뒷면.jpg"}[i]
		if err := os.WriteFile(filepath.Join(temp, name), picture, 0o600); err != nil {
			return err
		}
	}
	return os.Rename(temp, folder)
}
