package releaseverify

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"testing"
)

func TestInstallerAuthenticatesVerifierBeforeExecution(t *testing.T) {
	if (runtime.GOOS != "linux" && runtime.GOOS != "darwin") || (runtime.GOARCH != "amd64" && runtime.GOARCH != "arm64") {
		t.Skip("fixture models the supported Linux and macOS installer paths")
	}

	repoRoot := filepath.Clean(filepath.Join("..", ".."))
	installer := filepath.Join(repoRoot, "install.sh")
	version := "v9.9.9"
	target := runtime.GOOS + "-" + runtime.GOARCH

	for _, tc := range []struct {
		name       string
		validPin   bool
		customPath bool
		occupied   bool
		legacy     bool
	}{
		{name: "substituted verifier is never executed"},
		{name: "tag-pinned verifier reaches signature verification", validPin: true},
		{name: "custom directory leaves shell startup alone", validPin: true, customPath: true},
		{name: "historical asset cannot be installed as OutBuild", validPin: true, legacy: true},
		{name: "existing ob command is preserved", validPin: true, customPath: true, occupied: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			prefix := "outbuild"
			if tc.legacy {
				prefix = "agent-comms"
			}
			cliName := prefix + "-" + target
			verifierName := prefix + "-verify-" + target
			root := t.TempDir()
			fixtures := filepath.Join(root, "fixtures")
			binDir := filepath.Join(root, "bin")
			installHome := filepath.Join(root, "home with spaces")
			installDir := ""
			if tc.customPath {
				installDir = filepath.Join(root, "custom install")
			}
			zshDir := filepath.Join(installHome, "shell")
			zshRC := filepath.Join(zshDir, ".zshrc")
			marker := filepath.Join(root, "verifier-executed")
			for _, dir := range []string{fixtures, binDir, zshDir} {
				if err := os.MkdirAll(dir, 0o755); err != nil {
					t.Fatal(err)
				}
			}
			installedDir := installDir
			if installedDir == "" {
				installedDir = filepath.Join(installHome, ".local", "bin")
			}
			if tc.occupied {
				if err := os.MkdirAll(installedDir, 0o755); err != nil {
					t.Fatal(err)
				}
				writeFixture(t, installedDir, "ob", []byte("existing command"), 0o755)
			}

			startup := []byte("# preserve the existing shell configuration")
			writeFixture(t, zshDir, ".zshrc", startup, 0o600)

			cli := []byte("fixture CLI")
			verifier := []byte("#!/bin/sh\n: > \"$MARKER\"\nexit 0\n")
			writeFixture(t, fixtures, cliName, cli, 0o644)
			writeFixture(t, fixtures, verifierName, verifier, 0o644)
			writeFixture(t, fixtures, cliName+".bundle", []byte("fixture bundle"), 0o644)
			cliDigest := sha256.Sum256(cli)
			writeFixture(t, fixtures, "checksums.txt", []byte(hex.EncodeToString(cliDigest[:])+"  "+cliName+"\n"), 0o644)

			verifierDigest := sha256.Sum256(verifier)
			pin := hex.EncodeToString(verifierDigest[:])
			if !tc.validPin {
				pin = "0000000000000000000000000000000000000000000000000000000000000000"
			}
			writeFixture(t, fixtures, "release-verifier-checksums.txt", []byte(version+" "+verifierName+" "+pin+"\n"), 0o644)

			assets := []map[string]string{}
			for _, name := range []string{cliName, verifierName, "checksums.txt", cliName + ".bundle"} {
				assets = append(assets, map[string]string{"name": name, "browser_download_url": "https://fixtures/" + name})
			}
			release, err := json.Marshal(map[string]any{"tag_name": version, "draft": false, "assets": assets})
			if err != nil {
				t.Fatal(err)
			}
			writeFixture(t, fixtures, "release.json", release, 0o644)

			fakeCurl := `#!/bin/sh
set -eu
url=
out=
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2;;
    -*) shift;;
    *) url=$1; shift;;
  esac
done
case "$url" in
  */releases/tags/*) src=release.json;;
  */release-verifier-checksums.txt) src=release-verifier-checksums.txt;;
  *) src=${url##*/};;
esac
cp "$FIXTURES/$src" "$out"
`
			writeFixture(t, binDir, "curl", []byte(fakeCurl), 0o755)

			installerEnv := append(os.Environ(),
				"HOME="+installHome,
				"SHELL=/bin/zsh",
				"ZDOTDIR="+zshDir,
				"PATH="+binDir+string(os.PathListSeparator)+os.Getenv("PATH"),
				"FIXTURES="+fixtures,
				"MARKER="+marker,
				"OUTBUILD_VERSION="+version,
				"OUTBUILD_INSTALL_DIR="+installDir,
			)
			runInstaller := func() ([]byte, error) {
				cmd := exec.Command("sh", installer)
				cmd.Env = installerEnv
				return cmd.CombinedOutput()
			}
			output, err := runInstaller()
			installedOK := tc.validPin && !tc.legacy
			if tc.legacy && !bytes.Contains(output, []byte("release missing outbuild-")) {
				t.Fatalf("expected the installer to reject the legacy-only release: %v\n%s", err, output)
			}
			if !installedOK && err == nil {
				t.Fatal("installer succeeded with a verifier that did not match the trusted pin")
			}
			if installedOK && err != nil {
				t.Fatalf("installer rejected the valid pinned verifier: %v\n%s", err, output)
			}
			_, markerErr := os.Stat(marker)
			if !installedOK && !os.IsNotExist(markerErr) {
				t.Fatal("untrusted verifier was executed")
			}
			if installedOK && markerErr != nil {
				t.Fatalf("trusted verifier was not executed: %v", markerErr)
			}

			if installedOK {
				for _, name := range []string{"ob"} {
					path := filepath.Join(installedDir, name)
					if tc.occupied && name == "ob" {
						if original, err := os.ReadFile(path); err != nil || string(original) != "existing command" {
							t.Fatalf("installer replaced the existing command: %q, %v", original, err)
						}
						continue
					}
					if target, err := os.Readlink(path); err != nil || target != "outbuild" {
						t.Fatalf("%s points to %q, want outbuild: %v", path, target, err)
					}
				}
				if installed, err := os.ReadFile(filepath.Join(installedDir, "outbuild")); err != nil || !bytes.Equal(installed, cli) {
					t.Fatalf("expected the verified CLI at outbuild, got %q: %v", installed, err)
				}
			} else if _, err := os.Lstat(filepath.Join(installedDir, "outbuild")); !os.IsNotExist(err) {
				t.Fatalf("installer created an entry point without verifying the artifact: %v", err)
			}

			content, err := os.ReadFile(zshRC)
			if err != nil {
				t.Fatal(err)
			}
			if runtime.GOOS != "darwin" || !installedOK || tc.customPath {
				if !bytes.Equal(content, startup) {
					t.Fatal("installer unexpectedly modified the shell startup file")
				}
				return
			}
			if !bytes.HasPrefix(content, append(bytes.Clone(startup), '\n')) || !bytes.Contains(content, []byte("# OutBuild PATH")) {
				t.Fatalf("installer did not append the PATH setup after the existing configuration: %q", content)
			}
			if output, err := runInstaller(); err != nil {
				t.Fatalf("installer retry failed: %v\n%s", err, output)
			}
			if after, err := os.ReadFile(zshRC); err != nil || !bytes.Equal(after, content) {
				t.Fatalf("installer retry changed the shell startup file: %v", err)
			}
			shell := exec.Command("/bin/zsh", "-lic", "command -v outbuild ob")
			shell.Env = append(installerEnv, "PATH=/usr/bin:/bin:/usr/sbin:/sbin")
			output, err = shell.Output()
			want := filepath.Join(installedDir, "outbuild") + "\n" +
				filepath.Join(installedDir, "ob") + "\n"
			if err != nil || string(output) != want {
				t.Fatalf("new zsh session resolved the aliases to %q, want %q: %v", output, want, err)
			}
		})
	}
}

func writeFixture(t *testing.T, dir, name string, body []byte, mode os.FileMode) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(dir, name), body, mode); err != nil {
		t.Fatal(err)
	}
}
