package identity

import (
	"errors"
	"os"
	"strings"
)

// ProtectSigningKey changes the access policy of the existing Keychain item.
// It never exports or replaces a signing key. The caller supplies the resolved
// session identity, not a target from a user-controlled command argument.
func ProtectSigningKey(store Store, project, actor string, apply bool) (bool, error) {
	if _, ok := store.(KeyringStore); !ok || os.Getenv("OUTBUILD_CREDENTIAL") != "" {
		return false, errors.New("cannot verify Keychain protection with an external credential or file store")
	}
	if project == "" || actor == "" || strings.ContainsAny(project+actor, ":\x00\r\n") || actor == PersonalAuthorityActor || actor == AuthorityAccessActor {
		return false, errors.New("only a project principal's own signing key can be protected")
	}
	return keychainProtection(project, actor, apply)
}
