//go:build darwin && cgo

package identity

/*
// Existing go-keyring records are login Keychain generic passwords.
// Copy only the access descriptor, never the private key or its password.
#cgo LDFLAGS: -framework CoreFoundation -framework Security
#cgo CFLAGS: -Wno-deprecated-declarations
#include "protection_darwin.h"
*/
import "C"

import (
	"encoding/base64"
	"fmt"
	"strings"
	"unsafe"

	keyring "github.com/zalando/go-keyring"
)

func keychainProtection(project, actor string, apply bool) (bool, error) {
	if project == "" || actor == "" || strings.ContainsAny(project+actor, "\x00\r\n") {
		return false, fmt.Errorf("invalid Keychain identity")
	}
	service := C.CString(Service)
	name := C.CString(account(project, actor))
	defer C.free(unsafe.Pointer(service))
	defer C.free(unsafe.Pointer(name))
	var secure C.int
	var write C.int
	if apply {
		write = 1
	}
	if rc := C.checkAccess(0, service, name, write, &secure); rc != 0 {
		return false, fmt.Errorf("inspect or protect login Keychain entry for %q: macOS status %d", actor, int(rc))
	}
	if apply && secure == 0 {
		// Re-open the item to check the committed ACL, not the in-memory edit.
		return keychainProtection(project, actor, false)
	}
	return secure == 1, nil
}

// putPrimary keeps the go-keyring encoding so every reader can decode it,
// and no secret appears in command arguments or a temporary file. An
// existing item is updated in place, which keeps a protection added by
// outbuild profile protect. A new key is saved the ordinary way: agents sign
// unattended, so only a person chooses to lock their own key.
func putPrimary(project, actor string, raw []byte) error {
	name := account(project, actor)
	if strings.ContainsAny(name, "\x00\n\r") {
		return fmt.Errorf("invalid Keychain account")
	}
	service := C.CString(Service)
	accountName := C.CString(name)
	defer C.free(unsafe.Pointer(service))
	defer C.free(unsafe.Pointer(accountName))
	encoded := []byte("go-keyring-base64:" + base64.StdEncoding.EncodeToString(raw))
	defer clear(encoded)
	rc := C.updatePrimary(0, service, accountName, unsafe.Pointer(&encoded[0]), C.UInt32(len(encoded)))
	if rc == C.errSecItemNotFound {
		return keyring.Set(Service, name, string(raw))
	}
	if rc != 0 {
		return fmt.Errorf("save primary credential in login Keychain: macOS status %d", int(rc))
	}
	return nil
}
