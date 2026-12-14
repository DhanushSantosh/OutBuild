package service

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/daemonclient"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
)

var errNoDaemon = errors.New("signing sessions need the project's local daemon")

// UnlockSession reads actor's stored key once and hands it to the local
// daemon, which signs for actor until ttl passes or the session is locked.
// Reading a protected key shows the macOS Keychain password dialog.
func (s *Service) UnlockSession(actor string, ttl time.Duration) (daemonclient.SessionStatus, error) {
	if s.remote == nil {
		return daemonclient.SessionStatus{}, errNoDaemon
	}
	if s.CheckSigner != nil {
		if err := s.CheckSigner(actor, ""); err != nil {
			return daemonclient.SessionStatus{}, err
		}
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return daemonclient.SessionStatus{}, err
	}
	credential, err := identity.ResolveCredential(s.Store.Credentials, cfg.ProjectID, actor)
	if err != nil {
		return daemonclient.SessionStatus{}, fmt.Errorf("credential for %s: %w", actor, err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	var status daemonclient.SessionStatus
	err = s.retryOnDaemonOffline(ctx, func() error {
		var unlockErr error
		status, unlockErr = s.remote.UnlockSession(ctx, cfg.ProjectID, actor, credential.PrivateKey, ttl)
		return unlockErr
	})
	return status, err
}

// LockSession wipes actor's key from the daemon. A daemon that is not
// running holds no key, so that counts as locked.
func (s *Service) LockSession(actor string) error {
	if s.remote == nil {
		return nil
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	err = s.remote.LockSession(ctx, cfg.ProjectID, actor)
	var controlErr *controlplane.Error
	if errors.As(err, &controlErr) && controlErr.Code == controlplane.CodeOffline {
		return nil
	}
	return err
}

// SessionStatus reports whether actor has an unlocked signing session.
func (s *Service) SessionStatus(actor string) (daemonclient.SessionStatus, error) {
	if s.remote == nil {
		return daemonclient.SessionStatus{Actor: actor}, nil
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return daemonclient.SessionStatus{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	status, err := s.remote.Session(ctx, cfg.ProjectID, actor)
	var controlErr *controlplane.Error
	if errors.As(err, &controlErr) && controlErr.Code == controlplane.CodeOffline {
		return daemonclient.SessionStatus{Actor: actor}, nil
	}
	return status, err
}
