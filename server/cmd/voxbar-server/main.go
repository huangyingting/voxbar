// Command voxbar-server runs VoxBar Cloud: accounts, the AI features and
// billing for the VoxBar app.
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/huangyingting/voxbar/server/internal/admin"
	"github.com/huangyingting/voxbar/server/internal/api"
	"github.com/huangyingting/voxbar/server/internal/config"
	"github.com/huangyingting/voxbar/server/internal/store"
)

// version is set at build time (-ldflags "-X main.version=1.4.60").
var version = "dev"

func main() {
	if len(os.Args) > 1 {
		if err := command(os.Args[1:]); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil)).With("version", version)
	if err := run(log); err != nil {
		log.Error("server stopped", "err", err)
		os.Exit(1)
	}
}

// command runs an operator command (see admin.Usage) against the
// database in VOXBAR_DATABASE_URL.
func command(args []string) error {
	if args[0] == "help" || args[0] == "-h" || args[0] == "--help" {
		fmt.Println(admin.Usage)
		return nil
	}
	if args[0] == "healthcheck" {
		return healthcheck()
	}
	url := os.Getenv("VOXBAR_DATABASE_URL")
	if url == "" {
		url = os.Getenv("DATABASE_URL")
	}
	if url == "" {
		return errors.New("VOXBAR_DATABASE_URL (or DATABASE_URL) is not set")
	}
	ctx := context.Background()
	st, err := store.OpenPostgres(ctx, url)
	if err != nil {
		return err
	}
	defer st.Close()
	return admin.Run(ctx, st, args, os.Stdout)
}

// healthcheck asks the server in this container whether it is ready (the
// image's Docker HEALTHCHECK: the image has no curl).
func healthcheck() error {
	addr := os.Getenv("VOXBAR_ADDR")
	if addr == "" {
		addr = ":8080"
	}
	if addr[0] == ':' {
		addr = "127.0.0.1" + addr
	}
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Get("http://" + addr + "/readyz")
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("readyz: %s", resp.Status)
	}
	return nil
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
		log.Warn("no database URL: using an in-memory store (development only)")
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
