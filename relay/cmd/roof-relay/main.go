// roof-relay: the One Roof relay and alert server. Settings come from the environment (relay/README.md § Run).
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/gaurav8936/oneroof/relay/server"
)

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	cfg := server.FromEnv()
	s := server.New(cfg, log, nil)

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	go s.Background(ctx)

	hs := &http.Server{Addr: cfg.Addr, Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second}
	go func() {
		<-ctx.Done()
		sctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		s.Shutdown(sctx)
		_ = hs.Shutdown(sctx)
	}()
	log.Info("roof-relay listening", "addr", cfg.Addr, "version", server.Version, "commit", cfg.Commit,
		"push", s.PushEnabled())
	if err := hs.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Error("listen", "err", err.Error())
		os.Exit(1)
	}
}
