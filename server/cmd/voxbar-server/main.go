// Command voxbar-server runs VoxBar Cloud: accounts, the AI features and
// billing for the VoxBar app.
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

	"github.com/huangyingting/voxbar/server/internal/api"
	"github.com/huangyingting/voxbar/server/internal/config"
	"github.com/huangyingting/voxbar/server/internal/store"
)

// version is set at build time (-ldflags "-X main.version=1.4.60").
var version = "dev"

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil)).With("version", version)
	if err := run(log); err != nil {
		log.Error("server stopped", "err", err)
		os.Exit(1)
	}
}

func run(log *slog.Logger) error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	var st store.Store
	if cfg.DatabaseURL != "" {
		pg, err := store.OpenPostgres(ctx, cfg.DatabaseURL)
		if err != nil {
			return err
		}
		st = pg
	} else {
		log.Warn("VOXBAR_DATABASE_URL not set: using an in-memory store (development only)")
		st = store.NewMemory()
	}
	defer st.Close()

	srv, err := api.New(cfg, st, log)
	if err != nil {
		return err
	}
	srv.TrustProxy = os.Getenv("VOXBAR_TRUST_PROXY") == "1"
	srv.Version = version
	if srv.Stripe == nil {
		log.Warn("Stripe is not configured: upgrades are off")
	}

	httpServer := &http.Server{
		Addr:              cfg.Addr,
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       time.Minute,
		// No write timeout: AI answers stream for as long as they take.
		IdleTimeout: 2 * time.Minute,
	}
	errs := make(chan error, 1)
	go func() {
		log.Info("listening", "addr", cfg.Addr)
		errs <- httpServer.ListenAndServe()
	}()
	select {
	case err := <-errs:
		if !errors.Is(err, http.ErrServerClosed) {
			return err
		}
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	return httpServer.Shutdown(shutdown)
}
