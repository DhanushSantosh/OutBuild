package app

import "github.com/DhanushSantosh/OutBuild/internal/identity"

// saveUserConfig replaces the whole profile index, for test fixtures.
// Production code changes it only through identity.UpdateUserConfig.
func saveUserConfig(c identity.UserConfig) error {
	return identity.UpdateUserConfig(func(current *identity.UserConfig) error {
		*current = c
		return nil
	})
}
