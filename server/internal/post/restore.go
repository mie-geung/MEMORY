package post

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// 백업으로 되돌릴 때 바꿔 끼울 DB. 다음에 켤 때 쓰고 없앤다.
const restoreFile = "restore.db"

// 지운 이름표를 기억하는 동안. 백업 7일과 디스크 사본 며칠을 넉넉히 덮는다.
const deletedAge = 14 * 24 * time.Hour

// 되돌리기 전에 쓰던 DB의 이름은 날짜 뒤에 -before-시각이 붙는다.
const beforeLayout = time.DateOnly + "-before-150405"

// Restore는 [day](2026-12-22 꼴)의 백업을 다음에 켤 때 쓰도록 준비한다. 되돌린 것을 취소할
// 때는 2026-12-22-before-150405 꼴로 쓰던 DB를 고른다. 서버가 켜져 있어도 된다. 그 뒤에
// 서버를 다시 켜면 바뀐다.
func Restore(dir, day string) error {
	_, whole := time.Parse(time.DateOnly, day)
	_, before := time.Parse(beforeLayout, day)
	if whole != nil && before != nil {
		return errors.New("날짜를 2026-12-22나 2026-12-22-before-150405처럼 적어 주세요")
	}
	from := filepath.Join(dir, "backups", "memory-"+day+".db")
	if err := checkDB(from); err != nil {
		return fmt.Errorf("이 백업은 쓸 수 없어요: %w", err)
	}
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	to := filepath.Join(dir, restoreFile)
	tmp := to + ".tmp"
	defer os.Remove(tmp)
	out, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	_, err = io.Copy(out, in)
	if err = errors.Join(err, out.Sync(), out.Close()); err != nil {
		return err
	}
	return os.Rename(tmp, to)
}

func checkDB(path string) error {
	if _, err := os.Stat(path); err != nil {
		return err
	}
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?mode=ro&immutable=1")
	if err != nil {
		return err
	}
	defer db.Close()
	var answer string
	if err := db.QueryRow("PRAGMA quick_check").Scan(&answer); err != nil {
		return err
	}
	if answer != "ok" {
		return errors.New("파일이 깨졌어요")
	}
	return db.QueryRow("SELECT count(*) FROM devices").Scan(new(int))
}

// swapRestored는 준비해 둔 DB가 있으면 바꿔 끼운다. 쓰던 DB는 백업 폴더에 남아 다른 백업처럼
// 오래되면 지워진다.
func swapRestored(dir string, now time.Time) error {
	next := filepath.Join(dir, restoreFile)
	if _, err := os.Stat(next); errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		return err
	}
	path := filepath.Join(dir, "memory.db")
	if _, err := os.Stat(path); err == nil {
		// 열었다 닫으면 아직 옮기지 않은 것(-wal)이 파일 하나로 모인다. 깨졌으면 그대로 둔다.
		if db, err := openDB(path); err == nil {
			db.Close()
		}
		kept := "memory-" + now.UTC().Format(beforeLayout) + ".db"
		if err := os.Rename(path, filepath.Join(dir, "backups", kept)); err != nil {
			return err
		}
	}
	for _, rest := range []string{path + "-wal", path + "-shm"} {
		if err := os.Remove(rest); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	return os.Rename(next, path)
}

func deletedMark(uid string) string {
	sum := sha256.Sum256([]byte(uid))
	return hex.EncodeToString(sum[:])
}

func (s *Server) deletedPath() string { return filepath.Join(s.dir, "deleted") }

// remember는 지운 이름표를 DB 밖에 적는다. 백업으로 되돌려도 다시 지울 수 있다. 이름표
// 대신 해시만 적어서, 이 파일만으로는 누구인지 알 수 없다.
func (s *Server) remember(uid string) error {
	s.deletedMu.Lock()
	defer s.deletedMu.Unlock()
	f, err := os.OpenFile(s.deletedPath(), os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	_, err = fmt.Fprintf(f, "%d %s\n", s.now().Unix(), deletedMark(uid))
	return errors.Join(err, f.Sync(), f.Close())
}

// deleted는 지운 이름표의 해시와 지운 시각이다. [deletedAge]가 지난 것은 뺀다.
func (s *Server) deleted() (map[string]int64, error) {
	text, err := os.ReadFile(s.deletedPath())
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	since := s.now().Add(-deletedAge).Unix()
	marks := map[string]int64{}
	for line := range strings.Lines(string(text)) {
		var at int64
		var mark string
		// 쓰다 만 줄은 건너뛴다.
		if n, _ := fmt.Sscan(line, &at, &mark); n == 2 && at >= since {
			marks[mark] = max(at, marks[mark])
		}
	}
	return marks, nil
}

func (s *Server) forgetDeleted() error {
	s.deletedMu.Lock()
	defer s.deletedMu.Unlock()
	marks, err := s.deleted()
	if err != nil || marks == nil {
		return err
	}
	if len(marks) == 0 {
		return os.Remove(s.deletedPath())
	}
	var text strings.Builder
	for mark, at := range marks {
		fmt.Fprintf(&text, "%d %s\n", at, mark)
	}
	tmp := s.deletedPath() + ".tmp"
	if err := os.WriteFile(tmp, []byte(text.String()), 0o600); err != nil {
		return err
	}
	if err := syncPath(tmp); err != nil {
		return err
	}
	return os.Rename(tmp, s.deletedPath())
}

// eraseAgain은 백업에서 되살아난 지운 이름표를 다시 지운다. 지운 뒤 새로 등록한 것은 둔다.
func (s *Server) eraseAgain(ctx context.Context) error {
	marks, err := s.deleted()
	if err != nil || len(marks) == 0 {
		return err
	}
	var gone []string
	err = s.tx(ctx, func(tx *sql.Tx) error {
		uids, err := column(ctx, tx, "SELECT uid FROM devices")
		if err != nil {
			return err
		}
		for _, uid := range uids {
			at, found := marks[deletedMark(uid)]
			if !found {
				continue
			}
			old, err := exists(ctx, tx, "devices WHERE uid = ? AND created_at < ?", uid, at)
			if err != nil {
				return err
			}
			if !old {
				continue
			}
			files, err := erase(ctx, tx, uid)
			if err != nil {
				return err
			}
			gone = append(gone, files...)
			s.log.Info("erased again")
		}
		return nil
	})
	if err == nil {
		s.removeFiles(gone)
	}
	return err
}
