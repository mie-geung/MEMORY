package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"syscall"
)

// 관리자(root)로 켜지면 권한을 내려놓는다. 관리자가 만든 파일이 섞이면 서버가 자기 파일을 열지
// 못해 다시 켜지지 않는다.

// dropToServer는 서버를 켤 때 쓴다. [dir]를 통째로 MEMORY_USER의 것으로 맞추고 그 사용자가
// 된다. 새로 붙인 디스크는 관리자의 것일 수 있다. 관리자가 아니면 아무것도 하지 않는다.
func dropToServer(dir string) error {
	name := os.Getenv("MEMORY_USER")
	if os.Geteuid() != 0 || name == "" {
		return nil
	}
	id, err := strconv.Atoi(name)
	if err != nil || id <= 0 {
		return errors.New("MEMORY_USER must be a user number")
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	err = filepath.WalkDir(dir, func(path string, _ fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, err := os.Lstat(path)
		if err != nil {
			return err
		}
		if s, ok := info.Sys().(*syscall.Stat_t); ok && int(s.Uid) == id && int(s.Gid) == id {
			return nil
		}
		return os.Lchown(path, id, id)
	})
	if err != nil {
		return err
	}
	return become(id, id)
}

// dropToOwner는 운영자가 명령을 쓸 때 [dir]의 주인이 된다. fly ssh console은 관리자로 들어온다.
func dropToOwner(dir string) error {
	if os.Geteuid() != 0 {
		return nil
	}
	info, err := os.Stat(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if s, ok := info.Sys().(*syscall.Stat_t); ok && s.Uid != 0 {
		return become(int(s.Uid), int(s.Gid))
	}
	return nil
}

func become(uid, gid int) error {
	if err := errors.Join(syscall.Setgroups([]int{gid}), syscall.Setgid(gid), syscall.Setuid(uid)); err != nil {
		return fmt.Errorf("cannot become user %d: %w", uid, err)
	}
	return nil
}
