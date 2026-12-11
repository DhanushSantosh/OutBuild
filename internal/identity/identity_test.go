package identity

import (
	"crypto/ed25519"
	"encoding/base64"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"testing"
)

func TestGenerateEncryptedRoundTripsWithCorrectPassphrase(t *testing.T) {
	c, err := GenerateEncrypted("proj", "Alex:elevated", "correct horse battery staple")
	if err != nil {
		t.Fatal(err)
	}
	if !c.Encrypted || c.Salt == "" || c.Nonce == "" {
		t.Fatalf("expected an encrypted credential with salt/nonce set, got %+v", c)
	}
	decrypted, err := c.Decrypted("correct horse battery staple")
	if err != nil {
		t.Fatal(err)
	}
	if decrypted.Encrypted {
		t.Fatal("expected Decrypted to clear the Encrypted flag")
	}
	raw, err := base64.StdEncoding.DecodeString(decrypted.PrivateKey)
	if err != nil {
		t.Fatal(err)
	}
	if len(raw) != ed25519.PrivateKeySize {
		t.Fatalf("decrypted private key has wrong length: got %d, want %d", len(raw), ed25519.PrivateKeySize)
	}
	// The decrypted key must actually correspond to the credential's public
	// key -- not just be the right length.
	pub, err := base64.StdEncoding.DecodeString(c.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	sig := ed25519.Sign(ed25519.PrivateKey(raw), []byte("probe"))
	if !ed25519.Verify(ed25519.PublicKey(pub), []byte("probe"), sig) {
		t.Fatal("decrypted private key does not match the credential's public key")
	}
}

func TestDecryptedRejectsWrongPassphrase(t *testing.T) {
	c, err := GenerateEncrypted("proj", "Alex:elevated", "the real passphrase")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = c.Decrypted("a guess"); err == nil {
		t.Fatal("expected an incorrect passphrase to be rejected")
	}
}

func TestDecryptedRejectsMalformedNonceWithoutPanic(t *testing.T) {
	c, err := GenerateEncrypted("proj", "actor:elevated", "synthetic-passphrase")
	if err != nil {
		t.Fatal(err)
	}
	for _, size := range []int{0, 1, 11, 13} {
		t.Run(strconv.Itoa(size), func(t *testing.T) {
			broken := c
			broken.Nonce = base64.StdEncoding.EncodeToString(make([]byte, size))
			defer func() {
				if recovered := recover(); recovered != nil {
					t.Fatalf("corrupt nonce length %d panicked instead of returning an error: %v", size, recovered)
				}
			}()
			if _, err := broken.Decrypted("synthetic-passphrase"); err == nil {
				t.Fatal("corrupt nonce must be rejected")
			}
		})
	}
}

func TestDecryptedDetectsCiphertextTampering(t *testing.T) {
	c, err := GenerateEncrypted("proj", "Alex:elevated", "the real passphrase")
	if err != nil {
		t.Fatal(err)
	}
	raw, err := base64.StdEncoding.DecodeString(c.PrivateKey)
	if err != nil {
		t.Fatal(err)
	}
	raw[0] ^= 0xFF // flip a bit in the ciphertext
	c.PrivateKey = base64.StdEncoding.EncodeToString(raw)
	if _, err = c.Decrypted("the real passphrase"); err == nil {
		t.Fatal("expected AES-GCM authentication to catch tampered ciphertext even with the correct passphrase")
	}
}

func TestDecryptedIsNoOpOnUnencryptedCredential(t *testing.T) {
	c, err := Generate("proj", "Alex")
	if err != nil {
		t.Fatal(err)
	}
	decrypted, err := c.Decrypted("anything, or nothing at all")
	if err != nil {
		t.Fatal(err)
	}
	if decrypted.PrivateKey != c.PrivateKey {
		t.Fatal("expected an unencrypted credential to pass through Decrypted unchanged")
	}
}

func TestElevatedActorIsDistinctFromPrimary(t *testing.T) {
	if got := ElevatedActor("Alex"); got == "Alex" || got != "Alex:elevated" {
		t.Fatalf("ElevatedActor(%q) = %q, want a distinct, stable account name", "Alex", got)
	}
}

func TestResolveActorPrecedence(t *testing.T) {
	config := UserConfig{
		ActiveProfile: "project:alex",
		Profiles: map[string]Profile{
			"project:alex":   {Name: "project:alex", ProjectID: "project", Actor: "alex", PrincipalType: PrincipalTypeHuman},
			"project:claude": {Name: "project:claude", ProjectID: "project", Actor: "claude", PrincipalType: PrincipalTypeAgent},
			"other:sam":      {Name: "other:sam", ProjectID: "other", Actor: "sam", PrincipalType: PrincipalTypeHuman},
		},
	}
	base := ActorResolutionRequest{ProjectID: "project", ProjectOwner: "owner", UserConfig: config}
	for _, test := range []struct {
		name          string
		edit          func(*ActorResolutionRequest)
		actor, source string
	}{
		{"launch binding beats everything", func(r *ActorResolutionRequest) {
			r.Binding = LaunchBinding{Actor: "claude"}
			r.ExplicitActor = "someone-else"
		}, "claude", ActorSourceLaunchBinding},
		{"explicit actor", func(r *ActorResolutionRequest) { r.ExplicitActor = "codex" }, "codex", ActorSourceFlag},
		{"deprecated profile flag", func(r *ActorResolutionRequest) { r.ExplicitProfile = "project:claude" }, "claude", ActorSourceProfileFlag},
		{"human primary profile", func(*ActorResolutionRequest) {}, "alex", ActorSourcePrimaryProfile},
		{"agent primary profile is never used", func(r *ActorResolutionRequest) {
			r.UserConfig.ActiveProfile = "project:claude"
		}, "owner", ActorSourceProjectOwner},
		{"primary profile from another project", func(r *ActorResolutionRequest) {
			r.UserConfig.ActiveProfile = "other:sam"
		}, "owner", ActorSourceProjectOwner},
	} {
		t.Run(test.name, func(t *testing.T) {
			request := base
			request.UserConfig.ActiveProfile = config.ActiveProfile
			test.edit(&request)
			got, err := ResolveActor(request)
			if err != nil {
				t.Fatal(err)
			}
			if got.Actor != test.actor || got.Source != test.source {
				t.Fatalf("got %s via %s, want %s via %s", got.Actor, got.Source, test.actor, test.source)
			}
		})
	}
}

func TestResolveActorRefusesProfileFlagWhenBoundOrForeign(t *testing.T) {
	config := UserConfig{Profiles: map[string]Profile{"other:sam": {Name: "other:sam", ProjectID: "other", Actor: "sam"}}}
	request := ActorResolutionRequest{ProjectID: "project", ProjectOwner: "owner", UserConfig: config, ExplicitProfile: "other:sam"}
	if _, err := ResolveActor(request); err == nil {
		t.Fatal("a profile from another project must be refused")
	}
	request.Binding = LaunchBinding{Actor: "claude"}
	if _, err := ResolveActor(request); err == nil || !strings.Contains(err.Error(), "launch-bound") {
		t.Fatalf("--profile in a bound process must be refused, got %v", err)
	}
}

func TestLaunchBindingFromEnvironment(t *testing.T) {
	for _, test := range []struct {
		actor, legacy, project string
		want                   LaunchBinding
		wantErr                bool
	}{
		{want: LaunchBinding{}},
		{actor: "claude", project: "p1", want: LaunchBinding{Actor: "claude", Project: "p1"}},
		{legacy: "codex", project: "p1", want: LaunchBinding{Actor: "codex", Project: "p1", Deprecated: true}},
		{actor: "claude", legacy: "claude", project: "p1", want: LaunchBinding{Actor: "claude", Project: "p1"}},
		{actor: "claude", legacy: "codex", project: "p1", wantErr: true},
		{actor: "claude", wantErr: true},
		{legacy: "codex", wantErr: true},
		{project: "p1", wantErr: true},
	} {
		t.Setenv("OUTBUILD_ACTOR", test.actor)
		t.Setenv("OUTBUILD_AGENT_ID", test.legacy)
		t.Setenv("OUTBUILD_PROJECT_ID", test.project)
		got, err := LaunchBindingFromEnvironment()
		if (err != nil) != test.wantErr || (err == nil && got != test.want) {
			t.Fatalf("%+v: got %+v, %v", test, got, err)
		}
	}
}

func TestAgentMarkerDetectsAgentTools(t *testing.T) {
	for _, name := range AgentMarkerVariables() {
		t.Setenv(name, "")
	}
	if got := AgentMarker(); got != "" {
		t.Fatalf("plain terminal reported marker %q", got)
	}
	for _, name := range AgentMarkerVariables() {
		t.Setenv(name, "1")
		if got := AgentMarker(); got == "" {
			t.Fatalf("%s was not detected", name)
		}
		t.Setenv(name, "")
	}
}

func TestLoadUserConfigMigratesPreR5Fields(t *testing.T) {
	configDir := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	legacy := `{
  "active_profile": "p:claude",
  "active_profile_by_session": {"s1": {"profile": "p:claude", "set_at": "2026-12-01T00:00:00Z"}},
  "active_profiles_by_session_project": {"s2": {"p": {"profile": "p:claude", "set_at": "2026-12-01T00:00:00Z"}}},
  "update_channel": "stable",
  "profiles": {
    "p:owner": {"name": "p:owner", "project_id": "p", "actor": "owner", "project_root": "/x"},
    "p:claude": {"name": "p:claude", "project_id": "p", "actor": "claude", "project_root": "/x", "host_label": "claude", "principal_type": "AGENT"}
  }
}`
	path := filepath.Join(configDir, "config.json")
	if err := os.WriteFile(path, []byte(legacy), 0o600); err != nil {
		t.Fatal(err)
	}
	config, err := LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if config.ActiveProfile != "" || len(config.Warnings) != 1 {
		t.Fatalf("an agent primary profile must be cleared with a warning: %+v", config)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	for _, gone := range []string{"active_profile_by_session", "active_profiles_by_session_project", "host_label", `"active_profile"`} {
		if strings.Contains(string(raw), gone) {
			t.Fatalf("migrated config still has %s:\n%s", gone, raw)
		}
	}
	if len(config.Profiles) != 2 {
		t.Fatalf("migration must keep profiles: %+v", config.Profiles)
	}
}

func TestHostIDIsRandomStableAndPrivate(t *testing.T) {
	configDir := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	first, err := LoadOrCreateHostID()
	if err != nil {
		t.Fatal(err)
	}
	second, err := LoadOrCreateHostID()
	if err != nil {
		t.Fatal(err)
	}
	if first == "" || first != second {
		t.Fatalf("host ID was not stable: first=%q second=%q", first, second)
	}
	info, err := os.Stat(filepath.Join(configDir, hostIDFileName))
	if err != nil {
		t.Fatal(err)
	}
	if runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Fatalf("host ID permissions=%#o, want 0600", info.Mode().Perm())
	}
}

func TestLoadUserConfigIgnoresLegacyTheme(t *testing.T) {
	configDir := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	legacy := []byte(`{"theme":"dark","update_channel":"stable","profiles":{}}`)
	if err := os.WriteFile(filepath.Join(configDir, "config.json"), legacy, 0o600); err != nil {
		t.Fatal(err)
	}
	config, err := LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if config.UpdateChannel != "stable" || config.Profiles == nil {
		t.Fatalf("legacy theme must not prevent reading other settings: %+v", config)
	}
}

func TestRelocateProjectUpdatesOnlyMatchingProject(t *testing.T) {
	cfg := UserConfig{
		ActiveProfile: "proj-a:owner",
		Profiles: map[string]Profile{
			"proj-a:owner": {Name: "proj-a:owner", ProjectID: "proj-a", Actor: "owner", ProjectRoot: "/old/a"},
			"proj-a:codex": {Name: "proj-a:codex", ProjectID: "proj-a", Actor: "codex", ProjectRoot: "/old/a"},
			"proj-b:owner": {Name: "proj-b:owner", ProjectID: "proj-b", Actor: "owner", ProjectRoot: "/keep/b"},
		},
	}
	updated, moved := cfg.RelocateProject("proj-a", "/new/a")
	if len(moved) != 2 {
		t.Fatalf("moved len = %d, want 2", len(moved))
	}
	if moved[0].Name != "proj-a:codex" || moved[1].Name != "proj-a:owner" {
		t.Fatalf("moved names = %+v, want sorted proj-a profiles", moved)
	}
	if updated.Profiles["proj-a:owner"].ProjectRoot != "/new/a" || updated.Profiles["proj-a:codex"].ProjectRoot != "/new/a" {
		t.Fatalf("proj-a profiles not updated: %+v", updated.Profiles)
	}
	if updated.Profiles["proj-b:owner"].ProjectRoot != "/keep/b" {
		t.Fatalf("unrelated project modified: %+v", updated.Profiles["proj-b:owner"])
	}
}

// TestConcurrentProcessesMigrateAndUpdateWithoutLosingWrites reproduces the
// R5 review finding: many processes reading a pre-R5 config at once used to
// race on one temp path. Each child process migrates the config by reading
// it and then adds its own profile; every child must succeed and no update
// may be lost.
func TestConcurrentProcessesMigrateAndUpdateWithoutLosingWrites(t *testing.T) {
	if name := os.Getenv("OUTBUILD_TEST_CONFIG_CHILD"); name != "" {
		if _, err := LoadUserConfig(); err != nil {
			t.Fatalf("load: %v", err)
		}
		if err := UpdateUserConfig(func(c *UserConfig) error {
			c.Profiles["p:"+name] = Profile{Name: "p:" + name, ProjectID: "p", Actor: name, PrincipalType: PrincipalTypeAgent}
			return nil
		}); err != nil {
			t.Fatalf("update: %v", err)
		}
		return
	}
	configDir := t.TempDir()
	legacy := `{"active_profile_by_session": {"s": {"profile": "p:owner", "set_at": "2026-12-01T00:00:00Z"}},
 "update_channel": "stable",
 "profiles": {"p:owner": {"name": "p:owner", "project_id": "p", "actor": "owner", "host_label": "x"}}}`
	if err := os.WriteFile(filepath.Join(configDir, "config.json"), []byte(legacy), 0o600); err != nil {
		t.Fatal(err)
	}
	const children = 24
	errs := make(chan error, children)
	for i := 0; i < children; i++ {
		child := exec.Command(os.Args[0], "-test.run=^TestConcurrentProcessesMigrateAndUpdateWithoutLosingWrites$", "-test.count=1")
		child.Env = append(os.Environ(), "OUTBUILD_CONFIG_DIR="+configDir, "OUTBUILD_TEST_CONFIG_CHILD=agent-"+strconv.Itoa(i))
		go func() {
			out, err := child.CombinedOutput()
			if err != nil {
				err = fmt.Errorf("%v: %s", err, out)
			}
			errs <- err
		}()
	}
	for i := 0; i < children; i++ {
		if err := <-errs; err != nil {
			t.Fatalf("child process failed: %v", err)
		}
	}
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	config, err := LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if len(config.Profiles) != children+1 {
		t.Fatalf("lost updates: %d profiles, want %d", len(config.Profiles), children+1)
	}
	raw, err := os.ReadFile(filepath.Join(configDir, "config.json"))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "active_profile_by_session") || strings.Contains(string(raw), "host_label") {
		t.Fatalf("legacy fields survived migration:\n%s", raw)
	}
	leftovers, _ := filepath.Glob(filepath.Join(configDir, "*.tmp"))
	if len(leftovers) != 0 {
		t.Fatalf("temp files left behind: %v", leftovers)
	}
}
