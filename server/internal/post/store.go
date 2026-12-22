package post

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	_ "modernc.org/sqlite"
)

// 표를 바꾸면 끝에 새 단계를 더한다. 이미 있는 단계는 고치지 않는다.
var migrations = []string{`
CREATE TABLE devices (
  uid        TEXT PRIMARY KEY,
  sign_pub   BLOB NOT NULL,
  install    TEXT NOT NULL,
  created_at INTEGER NOT NULL
) STRICT;
CREATE TABLE nonces (
  uid     TEXT NOT NULL,
  nonce   TEXT NOT NULL,
  used_at INTEGER NOT NULL,
  PRIMARY KEY (uid, nonce)
) STRICT, WITHOUT ROWID;
CREATE INDEX nonces_used ON nonces(used_at);
CREATE TABLE push_tokens (
  uid      TEXT PRIMARY KEY,
  platform TEXT NOT NULL,
  token    TEXT NOT NULL UNIQUE
) STRICT;
CREATE TABLE invites (
  id          TEXT PRIMARY KEY,
  owner       TEXT NOT NULL,
  sealed      BLOB NOT NULL,
  accepted_by TEXT,
  expires_at  INTEGER NOT NULL
) STRICT;
CREATE INDEX invites_owner ON invites(owner);
-- 친구 한 쌍은 두 줄이다.
CREATE TABLE friends (
  uid    TEXT NOT NULL,
  friend TEXT NOT NULL,
  PRIMARY KEY (uid, friend)
) STRICT, WITHOUT ROWID;
CREATE TABLE blocks (
  uid     TEXT NOT NULL,
  blocked TEXT NOT NULL,
  PRIMARY KEY (uid, blocked)
) STRICT, WITHOUT ROWID;
CREATE TABLE blobs (
  id         TEXT PRIMARY KEY,
  owner      TEXT NOT NULL,
  size       INTEGER NOT NULL,
  sha256     BLOB NOT NULL,
  ready      INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
) STRICT;
CREATE INDEX blobs_owner ON blobs(owner);
CREATE TABLE messages (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  kind       TEXT NOT NULL,
  mid        TEXT NOT NULL,
  sender     TEXT NOT NULL,
  recipient  TEXT NOT NULL,
  sealed     BLOB NOT NULL,
  blob       TEXT,
  created_at INTEGER NOT NULL
) STRICT;
CREATE INDEX messages_recipient ON messages(recipient, id);
CREATE INDEX messages_sender ON messages(sender);
CREATE INDEX messages_blob ON messages(blob);
-- 봉투를 지운 뒤에도 같은 것을 다시 전달하지 않게 기억한다.
CREATE TABLE sent (
  sender    TEXT NOT NULL,
  mid       TEXT NOT NULL,
  recipient TEXT NOT NULL,
  sent_at   INTEGER NOT NULL,
  PRIMARY KEY (sender, mid, recipient)
) STRICT, WITHOUT ROWID;
CREATE INDEX sent_recipient ON sent(recipient);
CREATE TABLE links (
  id         TEXT PRIMARY KEY,
  owner      TEXT NOT NULL,
  blob       TEXT NOT NULL,
  downloads  INTEGER NOT NULL DEFAULT 0,
  expires_at INTEGER NOT NULL
) STRICT;
CREATE INDEX links_owner ON links(owner);
CREATE INDEX links_blob ON links(blob);
-- 누가 신고했는지는 잠긴 글 안에만 있다.
CREATE TABLE reports (
  id         TEXT PRIMARY KEY,
  sealed     BLOB NOT NULL,
  blob       TEXT,
  created_at INTEGER NOT NULL
) STRICT;
CREATE INDEX reports_blob ON reports(blob);
CREATE TABLE usage (
  uid   TEXT NOT NULL,
  kind  TEXT NOT NULL,
  day   INTEGER NOT NULL,
  count INTEGER NOT NULL,
  PRIMARY KEY (uid, kind, day)
) STRICT, WITHOUT ROWID;
`}

func openDB(path string) (*sql.DB, error) {
	// 이 서버만 읽게 한다. -wal과 -shm은 SQLite가 이 파일의 권한을 따라 만든다.
	f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	f.Close()
	for _, p := range []string{path, path + "-wal", path + "-shm"} {
		if err := os.Chmod(p, 0o600); err != nil && !os.IsNotExist(err) {
			return nil, err
		}
	}
	db, err := sql.Open("sqlite", "file:"+path+"?"+strings.Join([]string{
		"_txlock=immediate",
		"_pragma=busy_timeout(10000)",
		"_pragma=journal_mode(WAL)",
		"_pragma=synchronous(FULL)",
		// 지운 내용이 파일 안에 남지 않게 덮어쓴다.
		"_pragma=secure_delete(ON)",
	}, "&"))
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	if err := migrate(db); err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

func migrate(db *sql.DB) error {
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var version int
	if err := tx.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		return err
	}
	if version > len(migrations) {
		return fmt.Errorf("database version %d is newer than this server", version)
	}
	for _, m := range migrations[version:] {
		if _, err := tx.Exec(m); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(fmt.Sprintf("PRAGMA user_version = %d", len(migrations))); err != nil {
		return err
	}
	return tx.Commit()
}

// tx는 쓰기 잠금을 먼저 잡고 [do]를 돌린다. 오류가 나면 모두 되돌린다.
func (s *Server) tx(ctx context.Context, do func(*sql.Tx) error) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := do(tx); err != nil {
		return err
	}
	return tx.Commit()
}

// txAs는 [c]가 아직 이 이름표의 주인일 때만 [do]를 돌린다. 서명을 확인한 뒤
// 모두 지우기나 이어받기가 먼저 끝났으면, 지운 이름표가 다시 적히지 않게 멈춘다.
func (s *Server) txAs(ctx context.Context, c caller, do func(*sql.Tx) error) error {
	return s.tx(ctx, func(tx *sql.Tx) error {
		var install string
		err := tx.QueryRowContext(ctx, "SELECT install FROM devices WHERE uid = ?", c.uid).Scan(&install)
		if errors.Is(err, sql.ErrNoRows) {
			return errUnknown
		}
		if err != nil {
			return err
		}
		if install != c.install {
			return errMoved
		}
		return do(tx)
	})
}

type querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func exists(ctx context.Context, q querier, from string, args ...any) (bool, error) {
	var ok bool
	err := q.QueryRowContext(ctx, "SELECT EXISTS (SELECT 1 FROM "+from+")", args...).Scan(&ok)
	return ok, err
}

func column(ctx context.Context, tx *sql.Tx, query string, args ...any) ([]string, error) {
	rows, err := tx.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var v string
		if err := rows.Scan(&v); err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

func execAll(ctx context.Context, tx *sql.Tx, arg any, queries ...string) error {
	for _, q := range queries {
		if _, err := tx.ExecContext(ctx, q, arg); err != nil {
			return err
		}
	}
	return nil
}

// dropUnused는 [blobs] 가운데 아무도 쓰지 않는 것을 DB에서 지우고 그 번호를 돌려준다.
// 파일은 저장이 끝난(commit) 뒤 removeFiles로 지운다. 사이에 꺼지면 다시 켤 때 정리한다.
func dropUnused(ctx context.Context, tx *sql.Tx, blobs []string) ([]string, error) {
	var dropped []string
	for _, id := range blobs {
		res, err := tx.ExecContext(ctx, `DELETE FROM blobs WHERE id = ?1
			AND NOT EXISTS (SELECT 1 FROM messages WHERE blob = ?1)
			AND NOT EXISTS (SELECT 1 FROM links WHERE blob = ?1)
			AND NOT EXISTS (SELECT 1 FROM reports WHERE blob = ?1)`, id)
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n > 0 {
			dropped = append(dropped, id)
		}
	}
	return dropped, nil
}

func (s *Server) removeFiles(ids []string) {
	for _, id := range ids {
		if err := os.Remove(s.blobPath(id)); err != nil && !os.IsNotExist(err) {
			s.log.Error("remove blob failed", "error", err)
		}
	}
}

func (s *Server) blobPath(id string) string { return filepath.Join(s.dir, "blobs", id) }

// reconcile은 켤 때 한 번, 요청을 받기 전에 DB와 파일을 맞춘다.
func (s *Server) reconcile(ctx context.Context) error {
	ready := map[string]bool{}
	err := s.tx(ctx, func(tx *sql.Tx) error {
		ids, err := column(ctx, tx, "SELECT id FROM blobs WHERE ready = 1")
		if err != nil {
			return err
		}
		for _, id := range ids {
			_, err := os.Stat(s.blobPath(id))
			if err == nil {
				ready[id] = true
				continue
			}
			if !os.IsNotExist(err) {
				return err
			}
			// 파일이 없으면 받을 수 없다. 백업으로 되돌린 DB에서만 생긴다.
			s.log.Error("blob file missing")
			if err := execAll(ctx, tx, id,
				"DELETE FROM messages WHERE blob = ?",
				"DELETE FROM links WHERE blob = ?",
				"UPDATE reports SET blob = NULL WHERE blob = ?",
				"DELETE FROM blobs WHERE id = ?"); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return err
	}
	files, err := os.ReadDir(filepath.Join(s.dir, "blobs"))
	if err != nil {
		return err
	}
	for _, f := range files {
		if !ready[f.Name()] {
			if err := os.Remove(filepath.Join(s.dir, "blobs", f.Name())); err != nil {
				return err
			}
		}
	}
	return nil
}

// Sweep은 오래된 것을 지운다. 한 시간마다 부른다.
func (s *Server) Sweep(ctx context.Context) error {
	now := s.now()
	ago := func(d time.Duration) int64 { return now.Add(-d).Unix() }
	var gone []string
	err := s.tx(ctx, func(tx *sql.Tx) error {
		for _, d := range []struct {
			query string
			arg   int64
		}{
			{"DELETE FROM nonces WHERE used_at < ?", ago(2 * clockSkew)},
			{"DELETE FROM invites WHERE expires_at <= ?", now.Unix()},
			{"DELETE FROM links WHERE expires_at <= ?", now.Unix()},
			// 수락(accept)은 친구의 열쇠가 든 하나뿐인 글이라 친구인 동안 남긴다.
			{"DELETE FROM messages WHERE kind = 'envelope' AND created_at < ?", ago(messageAge)},
			{"DELETE FROM sent WHERE sent_at < ?", ago(sentAge)},
			{"DELETE FROM reports WHERE created_at < ?", ago(reportAge)},
			{"DELETE FROM usage WHERE day < ?", day(now) - 1},
		} {
			if _, err := tx.ExecContext(ctx, d.query, d.arg); err != nil {
				return err
			}
		}
		// 올리다 만 것과 올리고 보내지 않은 것.
		old, err := column(ctx, tx, "SELECT id FROM blobs WHERE created_at < ?", ago(unusedBlobAge))
		if err != nil {
			return err
		}
		gone, err = dropUnused(ctx, tx, old)
		return err
	})
	if err != nil {
		return err
	}
	s.removeFiles(gone)
	if err := s.removeOrphans(ctx, now.Add(-unusedBlobAge)); err != nil {
		return err
	}
	if err := s.forgetDeleted(); err != nil {
		return err
	}
	if err := s.dropCopy(now.Add(-copyAge)); err != nil {
		return err
	}
	if free, err := s.diskFree(); err == nil && free < minDiskFree {
		s.log.Error("disk is almost full: new uploads are refused")
	}
	return nil
}

// removeOrphans는 [before]보다 오래되고 DB에 없는 파일을 지운다.
func (s *Server) removeOrphans(ctx context.Context, before time.Time) error {
	files, err := os.ReadDir(filepath.Join(s.dir, "blobs"))
	if err != nil {
		return err
	}
	for _, f := range files {
		info, err := f.Info()
		if os.IsNotExist(err) || err == nil && info.ModTime().After(before) {
			continue
		}
		if err != nil {
			return err
		}
		known, err := exists(ctx, s.db, "blobs WHERE id = ?", f.Name())
		if err != nil {
			return err
		}
		if !known {
			s.removeFiles([]string{f.Name()})
		}
	}
	return nil
}

// lockDir는 같은 폴더를 두 서버가 쓰지 못하게 막는다. 프로그램이 죽으면 저절로 풀린다.
func lockDir(dir string) (*os.File, error) {
	f, err := os.OpenFile(filepath.Join(dir, "lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		return nil, fmt.Errorf("another server is using %s: %w", dir, err)
	}
	return f, nil
}

// Backup은 오늘의 DB 사본이 없으면 만들고 최근 7개만 남긴다.
// 꾸러미 파일은 곧 지워질 것이라 백업하지 않는다.
func (s *Server) Backup(ctx context.Context) error {
	dir := filepath.Join(s.dir, "backups")
	path := filepath.Join(dir, "memory-"+s.now().UTC().Format("2006-01-02")+".db")
	if _, err := os.Stat(path); err == nil {
		return nil
	}
	// 도중에 꺼져서 남은 반쪽 사본. 다른 날의 것도 지운다.
	halves, err := filepath.Glob(filepath.Join(dir, "*.tmp"))
	if err != nil {
		return err
	}
	for _, half := range halves {
		if err := os.Remove(half); err != nil {
			return err
		}
	}
	if err := copyDB(ctx, s.db, path); err != nil {
		return err
	}
	// 이름에 날짜가 있어 이름 순서가 곧 오래된 순서다.
	all, err := filepath.Glob(filepath.Join(dir, "memory-*.db"))
	if err != nil {
		return err
	}
	for len(all) > backupsKept {
		if err := os.Remove(all[0]); err != nil {
			return err
		}
		all = all[1:]
	}
	return nil
}

// copyDB는 켜져 있는 DB의 온전한 사본을 만든다. 다 만든 뒤에만 [path]에 둔다.
func copyDB(ctx context.Context, db *sql.DB, path string) error {
	tmp := path + ".tmp"
	defer os.Remove(tmp) // 디스크가 차서 실패하면 반쪽 사본이 자리를 더 차지하지 않게 한다.
	if _, err := db.ExecContext(ctx, "VACUUM INTO ?", tmp); err != nil {
		return err
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		return err
	}
	if err := syncPath(tmp); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// 운영자가 신고를 바로 보려고 만드는 사본. 날마다 만드는 백업과 따로 두어 그 수를 줄이지 않고,
// 하루가 지나면 지운다.
const (
	copyFile = "copy.db"
	copyAge  = 24 * time.Hour
)

// Copy는 지금의 DB를 [dir]의 copy.db로 옮겨 적는다. 서버가 켜져 있어도 된다.
func Copy(ctx context.Context, dir string) error {
	from := filepath.Join(dir, "memory.db")
	if _, err := os.Stat(from); err != nil {
		return err
	}
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(from)+"?mode=ro&_pragma=busy_timeout(10000)")
	if err != nil {
		return err
	}
	defer db.Close()
	path := filepath.Join(dir, copyFile)
	// 만들다 꺼져서 남은 반쪽이 있으면 새로 만들지 못한다.
	if err := os.Remove(path + ".tmp"); err != nil && !os.IsNotExist(err) {
		return err
	}
	return copyDB(ctx, db, path)
}

// dropCopy는 [before]보다 오래된 사본을 지운다. 지운 내용이 오래 남지 않게 한다.
func (s *Server) dropCopy(before time.Time) error {
	for _, name := range []string{copyFile, copyFile + ".tmp"} {
		path := filepath.Join(s.dir, name)
		info, err := os.Stat(path)
		if os.IsNotExist(err) || err == nil && info.ModTime().After(before) {
			continue
		}
		if err != nil {
			return err
		}
		if err := os.Remove(path); err != nil {
			return err
		}
	}
	return nil
}

func syncPath(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	return f.Sync()
}
