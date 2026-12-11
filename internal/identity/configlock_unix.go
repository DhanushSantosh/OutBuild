//go:build !windows && !js

package identity

import (
	"os"
	"syscall"
)

// lockConfig takes the exclusive lock that serializes every read-modify-write
// of the user's config.json across processes.
func lockConfig(path string) (func(), error) {
	file, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	for {
		err = syscall.Flock(int(file.Fd()), syscall.LOCK_EX)
		if err != syscall.EINTR {
			break
		}
	}
	if err != nil {
		_ = file.Close()
		return nil, err
	}
	return func() {
		_ = syscall.Flock(int(file.Fd()), syscall.LOCK_UN)
		_ = file.Close()
	}, nil
}

func readConfigSnapshot() (UserConfig, bool, error) {
	return readUserConfig()
}
