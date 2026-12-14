package identity

import "testing"

func TestProtectSigningKeyRejectsExternalStoresAndReservedAccounts(t *testing.T) {
	t.Setenv("OUTBUILD_CREDENTIAL", "")
	for _, actor := range []string{"", AuthorityAccessActor, PersonalAuthorityActor, ElevatedActor("owner"), "owner\x00other"} {
		if _, err := ProtectSigningKey(KeyringStore{}, "project", actor, true); err == nil {
			t.Fatalf("accepted reserved account %q", actor)
		}
	}
	if _, err := ProtectSigningKey(FileStore{Dir: t.TempDir()}, "project", "owner", false); err == nil {
		t.Fatal("file store reported protected")
	}
	t.Setenv("OUTBUILD_CREDENTIAL", "external")
	if _, err := ProtectSigningKey(KeyringStore{}, "project", "owner", true); err == nil {
		t.Fatal("external key reported protected")
	}
}
