package post

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// 운영자가 막은 이름표. 한 줄에 하나씩, DB 밖에 적어서 백업으로 되돌려도 남는다.
const bannedFile = "banned"

func bannedIn(dir string) ([]string, error) {
	text, err := os.ReadFile(filepath.Join(dir, bannedFile))
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return strings.Fields(string(text)), err
}

func writeBanned(dir string, uids []string) error {
	path := filepath.Join(dir, bannedFile)
	tmp := path + ".tmp"
	text := strings.Join(uids, "\n") + "\n"
	if err := errors.Join(os.WriteFile(tmp, []byte(text), 0o600), syncPath(tmp)); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// Ban은 이름표를 서버에서 지우고 다시 등록하지 못하게 한다. 서버가 켜져 있어도 된다.
func Ban(dir, uid string) error {
	if !validID(uid) {
		return errors.New("이름표의 모양이 아니에요")
	}
	uids, err := bannedIn(dir)
	if err != nil {
		return err
	}
	if !slices.Contains(uids, uid) {
		if err := writeBanned(dir, append(uids, uid)); err != nil {
			return err
		}
	}
	path := filepath.Join(dir, "memory.db")
	if _, err := os.Stat(path); err != nil {
		return err
	}
	db, err := openDB(path)
	if err != nil {
		return err
	}
	s := &Server{dir: dir, db: db, now: time.Now}
	// 꾸러미 파일은 켜져 있는 서버가 하루 안에 정리한다.
	err = s.tx(context.Background(), func(tx *sql.Tx) error {
		_, err := erase(context.Background(), tx, uid)
		return err
	})
	if err == nil {
		err = s.remember(uid)
	}
	return errors.Join(err, db.Close())
}

// Unban은 다시 등록할 수 있게 한다. 친구는 다시 맺어야 한다.
func Unban(dir, uid string) error {
	uids, err := bannedIn(dir)
	if err != nil {
		return err
	}
	i := slices.Index(uids, uid)
	if i < 0 {
		return fmt.Errorf("막은 이름표가 아니에요: %s", uid)
	}
	return writeBanned(dir, slices.Delete(uids, i, i+1))
}

// refuseBanned는 막혔다고 말하지 않고 나중에 다시 하라고만 답한다.
func (s *Server) refuseBanned(uid string) error {
	uids, err := bannedIn(s.dir)
	if err != nil {
		return err
	}
	if slices.Contains(uids, uid) {
		return tooMany(24 * time.Hour)
	}
	return nil
}
