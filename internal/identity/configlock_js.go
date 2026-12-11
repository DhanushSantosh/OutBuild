//go:build js

package identity

// lockConfig is a no-op in the single-process browser build.
func lockConfig(string) (func(), error) { return func() {}, nil }

func readConfigSnapshot() (UserConfig, bool, error) {
	return readUserConfig()
}
