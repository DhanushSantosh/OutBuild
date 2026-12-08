package releaseverify_test

import (
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/releaseverify"
)

// Set this to an exact published OutBuild tag with its signed assets to run
// the network integration test. Local and default CI tests need no download.
const liveTestEnvVar = "OUTBUILD_TEST_LIVE_RELEASE_VERIFY"

const (
	releaseRepo     = "https://github.com/DhanushSantosh/OutBuild"
	pinnedAssetName = "outbuild-server-linux-arm64"
	realOIDCIssuer  = "https://token.actions.githubusercontent.com"
	releaseWorkflow = releaseRepo + "/.github/workflows/release.yml@refs/tags/"
)

func downloadTo(t *testing.T, url, path string) {
	t.Helper()
	resp, err := http.Get(url) //nolint:gosec // fixed, hardcoded release URL, not user input
	if err != nil {
		t.Fatalf("download live release fixture: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("live release fixture returned HTTP %d for %s", resp.StatusCode, url)
	}
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if _, err := io.Copy(f, resp.Body); err != nil {
		t.Fatal(err)
	}
}

func TestVerifyBlobAgainstARealPublishedRelease(t *testing.T) {
	tag := os.Getenv(liveTestEnvVar)
	if tag == "" {
		t.Skipf("set %s to an exact published OutBuild release tag to exercise Sigstore verification", liveTestEnvVar)
	}
	if !regexp.MustCompile(`^v[0-9]+\.[0-9]+\.[0-9]+(-(preview|rc)\.[0-9]+)?$`).MatchString(tag) {
		t.Fatalf("%s is not an exact OutBuild release tag", liveTestEnvVar)
	}
	releaseAssetURL := releaseRepo + "/releases/download/" + tag + "/" + pinnedAssetName
	releaseBundleURL := releaseAssetURL + ".bundle"
	realIdentityRegex := "^" + regexp.QuoteMeta(releaseWorkflow+tag) + "$"

	dir := t.TempDir()
	artifactPath := filepath.Join(dir, pinnedAssetName)
	bundlePath := artifactPath + ".bundle"
	downloadTo(t, releaseAssetURL, artifactPath)
	downloadTo(t, releaseBundleURL, bundlePath)

	t.Run("accepts the genuine artifact and bundle", func(t *testing.T) {
		if err := releaseverify.VerifyBlob(artifactPath, bundlePath, realOIDCIssuer, realIdentityRegex); err != nil {
			t.Fatalf("expected the real, unmodified release asset to verify: %v", err)
		}
	})

	t.Run("rejects a tampered artifact", func(t *testing.T) {
		original, err := os.ReadFile(artifactPath)
		if err != nil {
			t.Fatal(err)
		}
		tampered := append([]byte(nil), original...)
		// Flip a byte partway through the file -- anywhere is fine, this
		// only needs to change the artifact's digest, not target a
		// specific structure.
		flipAt := len(tampered) / 2
		tampered[flipAt] ^= 0xFF
		tamperedPath := filepath.Join(dir, pinnedAssetName+".tampered")
		if err := os.WriteFile(tamperedPath, tampered, 0o644); err != nil {
			t.Fatal(err)
		}
		if err := releaseverify.VerifyBlob(tamperedPath, bundlePath, realOIDCIssuer, realIdentityRegex); err == nil {
			t.Fatal("expected a tampered artifact to fail verification, not silently pass")
		}
	})

	t.Run("rejects a mismatched certificate identity", func(t *testing.T) {
		wrongIdentity := `^https://github.com/SomeoneElse/OtherRepo/.github/workflows/release.yml@refs/tags/`
		if err := releaseverify.VerifyBlob(artifactPath, bundlePath, realOIDCIssuer, wrongIdentity); err == nil {
			t.Fatal("expected a mismatched certificate identity regexp to fail verification, not silently pass")
		}
	})

	t.Run("rejects a mismatched OIDC issuer", func(t *testing.T) {
		wrongIssuer := "https://accounts.example.com"
		if err := releaseverify.VerifyBlob(artifactPath, bundlePath, wrongIssuer, realIdentityRegex); err == nil {
			t.Fatal("expected a mismatched OIDC issuer to fail verification, not silently pass")
		}
	})
}

func TestVerifyBlobFailsClosedOnMissingFiles(t *testing.T) {
	// No network or opt-in env var needed -- this only exercises the
	// local-file error paths, before any Sigstore trust-root fetch would
	// even be attempted for the missing-artifact case.
	dir := t.TempDir()
	if err := releaseverify.VerifyBlob(
		filepath.Join(dir, "does-not-exist"),
		filepath.Join(dir, "does-not-exist.bundle"),
		realOIDCIssuer, "^"+regexp.QuoteMeta(releaseWorkflow),
	); err == nil {
		t.Fatal("expected a missing bundle file to fail, not silently pass")
	}
}
