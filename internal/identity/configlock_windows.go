//go:build windows

package identity

import (
	"fmt"
	"os"
	"path/filepath"

	"golang.org/x/sys/windows"
)

// lockConfig takes the exclusive lock that serializes every read-modify-write
// of the user's config.json across processes.
func lockConfig(path string) (func(), error) {
	file, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	var overlapped windows.Overlapped
	if err = windows.LockFileEx(windows.Handle(file.Fd()), windows.LOCKFILE_EXCLUSIVE_LOCK, 0, 1, 0, &overlapped); err != nil {
		_ = file.Close()
		return nil, err
	}
	return func() {
		_ = windows.UnlockFileEx(windows.Handle(file.Fd()), 0, 1, 0, &overlapped)
		_ = file.Close()
	}, nil
}

// readConfigSnapshot serializes opens with replacement on Windows, where a
// read handle can prevent config.json from being renamed by another process.
func readConfigSnapshot() (UserConfig, bool, error) {
	dir, err := ConfigDir()
	if err != nil {
		return UserConfig{}, false, err
	}
	unlock, err := lockConfig(filepath.Join(dir, "config.lock"))
	if os.IsNotExist(err) {
		return emptyUserConfig(), false, nil
	}
	if err != nil {
		return UserConfig{}, false, fmt.Errorf("lock identity profiles: %w", err)
	}
	defer unlock()
	return readUserConfig()
}
