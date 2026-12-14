//go:build !darwin || !cgo

package identity

import (
	"errors"
	keyring "github.com/zalando/go-keyring"
)

func keychainProtection(project, actor string, apply bool) (bool, error) {
	return false, errors.New("login Keychain protection requires a native macOS build with cgo. Use a separate OS account or machine for each signer")
}

func putPrimary(project, actor string, raw []byte) error {
	return keyring.Set(Service, account(project, actor), string(raw))
}
