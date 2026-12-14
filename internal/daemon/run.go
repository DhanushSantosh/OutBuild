// The daemon's process-level entry point (Run/RunConfig) is excluded from
// js/wasm builds: it opens the SQLite-backed local cache, personal authority
// and draft stores, and binds a local listener -- none of which exist inside
// a browser sandbox, and all of which drag modernc.org/libc (which has no js
// port) into any package that merely imports internal/daemon. The daemon
// TYPES and in-process handler in daemon.go stay available under js so the
// WASM demo can drive a daemon instance directly; only this file's real
// process-hosting path is dropped.
//go:build !js

package daemon

import (
	"context"
	"errors"
	"net/http"
	"path/filepath"
	"sync"
	"sync/atomic"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/buildinfo"
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/draftstore"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/localcache"
	"github.com/DhanushSantosh/OutBuild/internal/personalauthority"
	"github.com/DhanushSantosh/OutBuild/internal/remote"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

const (
	daemonShutdownTimeout       = 10 * time.Second
	deliveryCoordinatorInterval = 500 * time.Millisecond
	// DefaultIdleTimeout is how long a daemon serves no request before it
	// exits; the next command starts a fresh one (R1 D4).
	DefaultIdleTimeout = 30 * time.Minute
)

type RunConfig struct {
	AuthorityURL   string
	AuthorityToken string
	// GrantStore holds the join grant access this checkout uses instead of
	// AuthorityToken when that is unset (R1 L8). It is read when needed, so
	// an agent joining later is picked up without a restart.
	GrantStore           identity.Store
	ServicePublicKey     string
	CachePath            string
	Endpoint             string
	ConnectorConfigPath  string
	RuntimeMode          string
	PersonalDatabase     string
	ServicePrivateKey    string
	ProjectID            string
	ProductVersion       string
	BuildID              string
	ProjectFormatVersion int
	CacheSchemaVersion   int
	DraftSchemaVersion   int
	DraftPath            string
	ProjectRoot          string
	// IdleTimeout ends the daemon after this long with no request in
	// flight. Zero means DefaultIdleTimeout; negative disables it.
	IdleTimeout time.Duration
}

// lifecycleCheckInterval is how often the daemon checks for idleness and
// for its project being removed or re-initialized.
var lifecycleCheckInterval = 30 * time.Second

func Run(ctx context.Context, cfg RunConfig) error {
	if cfg.ProductVersion == "" {
		cfg.ProductVersion = buildinfo.Version
	}
	if cfg.BuildID == "" {
		cfg.BuildID = buildinfo.ResolvedBuildID()
	}
	if cfg.ProjectFormatVersion == 0 {
		cfg.ProjectFormatVersion = store.ProjectFormatVersion
	}
	if cfg.CacheSchemaVersion == 0 {
		cfg.CacheSchemaVersion = 1
	}
	if cfg.DraftSchemaVersion == 0 {
		cfg.DraftSchemaVersion = draftstore.SchemaVersion
	}
	if cfg.DraftPath == "" {
		cfg.DraftPath = filepath.Join(filepath.Dir(filepath.Dir(cfg.CachePath)), "data", "drafts.db")
	}
	var instance *Daemon
	var err error
	if cfg.RuntimeMode == "personal" {
		// Personal mode reads straight from the authority; it keeps no
		// cache copy of the history (R1 D3).
		signer, signerErr := controlplane.NewSigner(cfg.ServicePrivateKey)
		if signerErr != nil {
			return signerErr
		}
		personalEngine, openErr := personalauthority.Open(cfg.PersonalDatabase, signer)
		if openErr != nil {
			return openErr
		}
		defer personalEngine.Close()
		if instance, err = NewPersonal(personalEngine); err != nil {
			return err
		}
	} else {
		cache, openErr := localcache.Open(cfg.CachePath, cfg.ServicePublicKey)
		if openErr != nil {
			return openErr
		}
		defer cache.Close()
		remoteClient, remoteErr := remote.ForProject(cfg.AuthorityURL, controlplane.DefaultRequestTimeout, cfg.ProjectID, cfg.AuthorityToken, cfg.GrantStore)
		if remoteErr != nil {
			return remoteErr
		}
		if instance, err = New(cache, remoteClient); err != nil {
			return err
		}
	}
	instance.SetIdentity(cfg.RuntimeMode, cfg.ProjectID)
	instance.SetCompatibility(cfg.ProductVersion, cfg.BuildID, cfg.ProjectFormatVersion, cfg.CacheSchemaVersion, cfg.DraftSchemaVersion)
	drafts, err := draftstore.Open(cfg.DraftPath)
	if err != nil {
		return err
	}
	defer drafts.Close()
	instance.SetDraftStore(drafts)
	shutdownRequested := make(chan struct{})
	var shutdownOnce sync.Once
	instance.SetShutdown(func() {
		shutdownOnce.Do(func() { close(shutdownRequested) })
	})
	projectRoot := cfg.ProjectRoot
	if projectRoot == "" {
		projectRoot = filepath.Dir(filepath.Dir(cfg.CachePath))
	}
	instance.SetProjectRoot(projectRoot)
	defer instance.CloseSessions()
	listener, err := ListenLocal(cfg.Endpoint)
	if err != nil {
		return err
	}
	defer listener.Close()
	activity := newActivityTracker()
	server := &http.Server{
		Handler: activity.wrap(instance.Handler()), ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 15 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: 60 * time.Second,
	}
	coordinatorContext, stopCoordinator := context.WithCancel(ctx)
	defer stopCoordinator()
	if cfg.ProjectID != "" {
		go runDeliveryCoordinator(
			coordinatorContext,
			cfg.ProjectID,
			deliveryCoordinatorInterval,
			instance.Sync,
		)
	}
	idleTimeout := cfg.IdleTimeout
	if idleTimeout == 0 {
		idleTimeout = DefaultIdleTimeout
	}
	go watchLifecycle(coordinatorContext, activity, idleTimeout, projectRoot, cfg.ProjectID, func() {
		shutdownOnce.Do(func() { close(shutdownRequested) })
	})
	failures := make(chan error, 1)
	go func() { failures <- server.Serve(listener) }()
	select {
	case err = <-failures:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	case <-ctx.Done():
		shutdownCtx, cancel := context.WithTimeout(context.Background(), daemonShutdownTimeout)
		defer cancel()
		return server.Shutdown(shutdownCtx)
	case <-shutdownRequested:
		stopCoordinator()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), daemonShutdownTimeout)
		defer cancel()
		return server.Shutdown(shutdownCtx)
	}
}

// activityTracker records when the daemon last served a request and how
// many are still in flight, so a long-lived stream keeps it alive.
type activityTracker struct {
	inFlight atomic.Int64
	last     atomic.Int64
}

func newActivityTracker() *activityTracker {
	tracker := &activityTracker{}
	tracker.last.Store(time.Now().UnixNano())
	return tracker
}

func (a *activityTracker) wrap(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		a.inFlight.Add(1)
		a.last.Store(time.Now().UnixNano())
		defer func() {
			a.last.Store(time.Now().UnixNano())
			a.inFlight.Add(-1)
		}()
		next.ServeHTTP(w, r)
	})
}

func (a *activityTracker) idleFor(now time.Time) time.Duration {
	if a.inFlight.Load() > 0 {
		return 0
	}
	return now.Sub(time.Unix(0, a.last.Load()))
}

// watchLifecycle ends the daemon when it has been idle for idleTimeout, or
// when its project folder was removed or re-initialized under a different
// project ID, so a stale daemon never keeps serving (R1 D4).
func watchLifecycle(ctx context.Context, activity *activityTracker, idleTimeout time.Duration, projectRoot, projectID string, stop func()) {
	ticker := time.NewTicker(lifecycleCheckInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-ticker.C:
			if idleTimeout > 0 && activity.idleFor(now) >= idleTimeout {
				stop()
				return
			}
			// The standalone multi-project daemon ("*") has no project
			// folder to watch.
			if projectID != "" && projectID != "*" {
				if cfg, err := store.Open(projectRoot).Config(); err != nil || cfg.ProjectID != projectID {
					stop()
					return
				}
			}
		}
	}
}

func runDeliveryCoordinator(
	ctx context.Context,
	projectID string,
	interval time.Duration,
	syncProject func(context.Context, string) error,
) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			syncContext, cancel := context.WithTimeout(ctx, controlplane.DefaultRequestTimeout)
			_ = syncProject(syncContext, projectID)
			cancel()
		}
	}
}
