// memoryd는 MEMORY 우체국 서버다. 맥에서는 `go run ./cmd/memoryd`로 켠다.
package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	stdlog "log"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/mie-geung/MEMORY/server/internal/post"
)

func env(name, fallback string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return fallback
}

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if len(os.Args) > 1 {
		if err := command(os.Args[1:], os.Stdout); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if err := run(log); err != nil {
		log.Error("stopped", "error", err)
		os.Exit(1)
	}
}

// command는 서버를 켜 둔 채로 운영자가 하는 일이다.
func command(args []string, out io.Writer) error {
	dir := env("MEMORY_DIR", "data")
	if err := dropToOwner(dir); err != nil {
		return err
	}
	if len(args) == 1 && args[0] == "copy" {
		if err := post.Copy(context.Background(), dir); err != nil {
			return fmt.Errorf("사본을 만들지 못했어요: %w", err)
		}
		fmt.Fprintln(out, "copy.db를 만들었어요. 하루 뒤 저절로 지워져요.")
		return nil
	}
	if len(args) == 2 {
		var err error
		var done string
		switch args[0] {
		case "restore":
			err, done = post.Restore(dir, args[1]), "준비했어요. 서버를 다시 켜면 이 백업으로 바뀌어요."
		case "ban":
			err, done = post.Ban(dir, args[1]), "막았어요. 이 이름표는 다시 등록할 수 없어요."
		case "unban":
			err, done = post.Unban(dir, args[1]), "풀었어요. 다시 등록할 수 있어요."
		}
		if done != "" {
			if err == nil {
				fmt.Fprintln(out, done)
			}
			return err
		}
	}
	return errors.New("쓰는 법:\n  memoryd                      서버 켜기\n" +
		"  memoryd copy                 지금 온 신고까지 담은 사본(copy.db) 만들기\n" +
		"  memoryd restore 2026-12-22   그날 백업으로 되돌릴 준비\n" +
		"                               (되돌린 것을 취소하려면 2026-12-22-before-150405)\n" +
		"  memoryd ban 이름표            이름표를 지우고 다시 등록하지 못하게 하기\n" +
		"  memoryd unban 이름표          막은 것을 풀기")
}

func run(log *slog.Logger) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	// 포트를 쓸 수 없으면 맡은 것을 건드리기 전에 멈춘다.
	listener, err := net.Listen("tcp", env("MEMORY_ADDR", "127.0.0.1:8080"))
	if err != nil {
		return err
	}
	defer listener.Close()
	notifier, err := pushNotifier(log)
	if err != nil {
		return err
	}
	// 알림 열쇠 파일은 관리자만 읽을 수 있을지 몰라서 읽은 뒤에 내려놓는다.
	dir := env("MEMORY_DIR", "data")
	if err := dropToServer(dir); err != nil {
		return err
	}
	server, err := post.New(post.Config{
		Dir:                dir,
		Log:                log,
		IPHeader:           os.Getenv("MEMORY_IP_HEADER"),
		AppleAppID:         os.Getenv("MEMORY_APPLE_APP_ID"),
		AndroidFingerprint: os.Getenv("MEMORY_ANDROID_FINGERPRINT"),
		StoreURL:           os.Getenv("MEMORY_STORE_URL"),
		Notifier:           notifier,
	})
	if err != nil {
		return err
	}
	web := &http.Server{
		Handler:           server,
		ReadHeaderTimeout: 10 * time.Second,
		// 느린 휴대폰도 12MB를 주고받을 수 있게 넉넉히 둔다.
		ReadTimeout:    5 * time.Minute,
		WriteTimeout:   5 * time.Minute,
		IdleTimeout:    2 * time.Minute,
		MaxHeaderBytes: 16 << 10,
		// 기본 기록에는 IP가 섞인다. 요청과 오류는 post가 따로 기록한다.
		ErrorLog: stdlog.New(io.Discard, "", 0),
	}

	failed := make(chan error, 1)
	go func() { failed <- web.Serve(listener) }()
	log.Info("listening", "addr", listener.Addr().String())

	cleaned := make(chan struct{})
	go func() {
		defer close(cleaned)
		clean(ctx, log, server)
	}()

	select {
	case err = <-failed:
		stop()
	case <-ctx.Done():
		wait, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		if err = web.Shutdown(wait); errors.Is(err, context.DeadlineExceeded) {
			err = web.Close()
		}
	}
	<-cleaned
	return errors.Join(err, server.Close())
}

// pushNotifier는 알림 열쇠가 있으면 Apple로 보내고, 없으면 기록만 한다.
func pushNotifier(log *slog.Logger) (post.Notifier, error) {
	file := os.Getenv("MEMORY_APNS_KEY_FILE")
	if file == "" {
		return post.LogNotifier{Log: log}, nil
	}
	p8, err := os.ReadFile(file)
	if err != nil {
		return nil, errors.New("cannot read the push key")
	}
	return post.NewAPNs(p8, os.Getenv("MEMORY_APNS_KEY_ID"), os.Getenv("MEMORY_APNS_TEAM_ID"),
		env("MEMORY_APNS_TOPIC", "app.mie.memory"))
}

// clean은 켤 때와 한 시간마다 오래된 것을 지우고 하루 한 번 백업한다.
func clean(ctx context.Context, log *slog.Logger, server *post.Server) {
	tick := time.NewTicker(time.Hour)
	defer tick.Stop()
	for {
		if err := errors.Join(server.Sweep(ctx), server.Backup(ctx)); err != nil && ctx.Err() == nil {
			log.Error("cleaning failed", "error", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		}
	}
}
