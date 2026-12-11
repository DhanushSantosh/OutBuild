package main

import (
	"context"
	"errors"
	"log/slog"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"

	"github.com/DhanushSantosh/OutBuild/internal/daemon"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
)

func main() {
	if err := run(); err != nil {
		slog.Error("daemon stopped", "error", err)
		os.Exit(1)
	}
}

func run() error {
	authorityURL := strings.TrimSpace(os.Getenv("OUTBUILD_AUTHORITY_URL"))
	serverPublicKey := strings.TrimSpace(os.Getenv("OUTBUILD_SERVICE_PUBLIC_KEY"))
	if authorityURL == "" || serverPublicKey == "" {
		return errors.New("OUTBUILD_AUTHORITY_URL and OUTBUILD_SERVICE_PUBLIC_KEY are required")
	}
	configDir, err := identity.ConfigDir()
	if err != nil {
		return err
	}
	cachePath := os.Getenv("OUTBUILD_CACHE_PATH")
	if cachePath == "" {
		cachePath = filepath.Join(configDir, "cache.db")
	}
	endpoint := os.Getenv("OUTBUILD_DAEMON_ENDPOINT")
	if endpoint == "" {
		endpoint = defaultEndpoint(configDir)
	}
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGINT, syscall.SIGTERM)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() {
		<-signals
		cancel()
	}()
	slog.Info("daemon listening", "endpoint", endpoint)
	return daemon.Run(ctx, daemon.RunConfig{
		AuthorityURL: authorityURL, ServicePublicKey: serverPublicKey,
		AuthorityToken: strings.TrimSpace(os.Getenv("OUTBUILD_AUTHORITY_TOKEN")),
		CachePath:      cachePath, Endpoint: endpoint,
		ConnectorConfigPath: strings.TrimSpace(os.Getenv("OUTBUILD_CONNECTOR_CONFIG")),
		RuntimeMode:         "service", ProjectID: "*",
		// A standalone service is managed by its supervisor; it does not
		// exit when idle like a per-project daemon.
		IdleTimeout: -1,
	})
}

func defaultEndpoint(configDir string) string {
	if runtime.GOOS == "windows" {
		return `\\.\pipe\outbuild`
	}
	return filepath.Join(configDir, "daemon.sock")
}
