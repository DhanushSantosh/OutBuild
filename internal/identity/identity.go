package identity

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	keyring "github.com/zalando/go-keyring"
	"golang.org/x/crypto/argon2"
)

const (
	Service                = "outbuild"
	PersonalAuthorityActor = "__personal_authority__"
)

const (
	hostIDFileName = "host-id"
	hostIDBytes    = 16
)

type Credential struct {
	ProjectID  string `json:"project_id"`
	Actor      string `json:"actor"`
	PublicKey  string `json:"public_key"`
	PrivateKey string `json:"private_key"`
	// Encrypted, Salt, and Nonce are set only for a passphrase-protected
	// elevated credential (see GenerateEncrypted/Decrypted). When Encrypted
	// is true, PrivateKey holds AES-256-GCM ciphertext, not a usable key.
	Encrypted bool   `json:"encrypted,omitempty"`
	Salt      string `json:"salt,omitempty"`
	Nonce     string `json:"nonce,omitempty"`
	// Access is set only on the Team authority access entry
	// (AuthorityAccessActor), which holds no key.
	Access []AuthorityGrant `json:"access,omitempty"`
}

// ElevatedActor is the credential-store account name for actor's elevated
// key, distinct from its everyday primary credential (stored under actor
// itself). Store.Get/Put/Delete take this as the actor parameter directly —
// no Store interface changes needed.
func ElevatedActor(actor string) string { return actor + ":elevated" }

const (
	argon2Time      = 3
	argon2MemoryKiB = 64 * 1024
	argon2Threads   = 4
	argon2KeyLen    = 32
	saltSize        = 16
)

func deriveKey(passphrase string, salt []byte) []byte {
	return argon2.IDKey([]byte(passphrase), salt, argon2Time, argon2MemoryKiB, argon2Threads, argon2KeyLen)
}

// GenerateEncrypted creates a fresh Ed25519 keypair whose private key is
// encrypted at rest with passphrase (Argon2id key derivation + AES-256-GCM).
// Recovering the raw key requires calling Decrypted with the same
// passphrase; there is no other recovery path — this is the point.
func GenerateEncrypted(projectID, actor, passphrase string) (Credential, error) {
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		return Credential{}, e
	}
	c := Credential{ProjectID: projectID, Actor: actor, PublicKey: base64.StdEncoding.EncodeToString(pub)}
	return c.encrypt(priv, passphrase)
}

func (c Credential) encrypt(rawPrivateKey ed25519.PrivateKey, passphrase string) (Credential, error) {
	salt := make([]byte, saltSize)
	if _, e := rand.Read(salt); e != nil {
		return Credential{}, e
	}
	gcm, e := newGCM(deriveKey(passphrase, salt))
	if e != nil {
		return Credential{}, e
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, e := rand.Read(nonce); e != nil {
		return Credential{}, e
	}
	c.Encrypted = true
	c.Salt = base64.StdEncoding.EncodeToString(salt)
	c.Nonce = base64.StdEncoding.EncodeToString(nonce)
	c.PrivateKey = base64.StdEncoding.EncodeToString(gcm.Seal(nil, nonce, rawPrivateKey, nil))
	return c, nil
}

// Decrypted returns a copy of c with PrivateKey replaced by the decrypted
// raw Ed25519 private key (base64), ready for Sign/command.Sign. A no-op
// (returns c unchanged) if c isn't Encrypted. A wrong passphrase fails via
// AES-GCM's built-in authentication check, not a plausible-looking garbage
// key.
func (c Credential) Decrypted(passphrase string) (Credential, error) {
	if !c.Encrypted {
		return c, nil
	}
	salt, e := base64.StdEncoding.DecodeString(c.Salt)
	if e != nil {
		return Credential{}, fmt.Errorf("invalid salt: %w", e)
	}
	nonce, e := base64.StdEncoding.DecodeString(c.Nonce)
	if e != nil {
		return Credential{}, fmt.Errorf("invalid nonce: %w", e)
	}
	ciphertext, e := base64.StdEncoding.DecodeString(c.PrivateKey)
	if e != nil {
		return Credential{}, fmt.Errorf("invalid ciphertext: %w", e)
	}
	gcm, e := newGCM(deriveKey(passphrase, salt))
	if e != nil {
		return Credential{}, e
	}
	// Open panics on the wrong nonce length. Corrupt credential-store data
	// must fail as an error, not terminate the CLI or elevated-key prompt.
	if len(nonce) != gcm.NonceSize() {
		return Credential{}, errors.New("invalid nonce length")
	}
	raw, e := gcm.Open(nil, nonce, ciphertext, nil)
	if e != nil {
		return Credential{}, errors.New("incorrect passphrase")
	}
	c.PrivateKey = base64.StdEncoding.EncodeToString(raw)
	c.Encrypted, c.Salt, c.Nonce = false, "", ""
	return c, nil
}

func newGCM(key []byte) (cipher.AEAD, error) {
	block, e := aes.NewCipher(key)
	if e != nil {
		return nil, e
	}
	return cipher.NewGCM(block)
}

type Store interface {
	Put(Credential) error
	Get(projectID, actor string) (Credential, error)
	Delete(projectID, actor string) error
}

// IsMissingCredential reports whether a credential backend found no saved entry.
func IsMissingCredential(err error) bool {
	return errors.Is(err, os.ErrNotExist) || errors.Is(err, keyring.ErrNotFound)
}

type KeyringStore struct{}

func account(projectID, actor string) string { return projectID + ":" + actor }
func (KeyringStore) Put(c Credential) error {
	b, e := json.Marshal(c)
	if e != nil {
		return e
	}
	return keyring.Set(Service, account(c.ProjectID, c.Actor), string(b))
}
func (KeyringStore) Get(p, a string) (Credential, error) {
	v, e := keyring.Get(Service, account(p, a))
	if e != nil {
		return Credential{}, e
	}
	var c Credential
	e = json.Unmarshal([]byte(v), &c)
	return c, e
}
func (KeyringStore) Delete(p, a string) error { return keyring.Delete(Service, account(p, a)) }

// FileStore is an explicit headless credential backend. It is enabled only
// through OUTBUILD_CREDENTIAL_DIR and must point outside project history.
type FileStore struct{ Dir string }

func (f FileStore) path(p, a string) string { return filepath.Join(f.Dir, p+"--"+a+".json") }
func (f FileStore) Put(c Credential) error {
	if e := os.MkdirAll(f.Dir, 0700); e != nil {
		return e
	}
	b, e := json.Marshal(c)
	if e != nil {
		return e
	}
	return os.WriteFile(f.path(c.ProjectID, c.Actor), b, 0600)
}
func (f FileStore) Get(p, a string) (Credential, error) {
	b, e := os.ReadFile(f.path(p, a))
	if e != nil {
		return Credential{}, e
	}
	var c Credential
	e = json.Unmarshal(b, &c)
	return c, e
}
func (f FileStore) Delete(p, a string) error { return os.Remove(f.path(p, a)) }
func DefaultStore() Store {
	if d := os.Getenv("OUTBUILD_CREDENTIAL_DIR"); d != "" {
		return FileStore{Dir: d}
	}
	return KeyringStore{}
}

func Generate(projectID, actor string) (Credential, error) {
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		return Credential{}, e
	}
	return Credential{ProjectID: projectID, Actor: actor, PublicKey: base64.StdEncoding.EncodeToString(pub), PrivateKey: base64.StdEncoding.EncodeToString(priv)}, nil
}
func Fingerprint(publicKey string) string {
	b, _ := base64.StdEncoding.DecodeString(publicKey)
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:8])
}

// Profile indexes one local credential: an actor in a project. PrincipalType
// records whether the actor is a HUMAN or an AGENT so that only a human can
// become the primary profile (RFC 0051). It is empty for profiles saved
// before R5 until a command in that project records it.
type Profile struct {
	Name          string `json:"name"`
	ProjectID     string `json:"project_id"`
	Actor         string `json:"actor"`
	ProjectRoot   string `json:"project_root"`
	PrincipalType string `json:"principal_type,omitempty"`
}

const (
	PrincipalTypeHuman = "HUMAN"
	PrincipalTypeAgent = "AGENT"
)

// Actor resolution sources, in precedence order (RFC 0051).
const (
	ActorSourceLaunchBinding = "launch_binding"
	ActorSourceFlag          = "actor_flag"
	// ActorSourceProfileFlag is the deprecated --profile flag.
	ActorSourceProfileFlag    = "profile_flag"
	ActorSourcePrimaryProfile = "primary_profile"
	ActorSourceProjectOwner   = "project_owner"
)

// SourceLabel describes a resolution source for people.
func SourceLabel(source string) string {
	switch source {
	case ActorSourceLaunchBinding:
		return "launch-bound (OUTBUILD_ACTOR)"
	case ActorSourceFlag:
		return "explicit --actor"
	case ActorSourceProfileFlag:
		return "explicit --profile (deprecated)"
	case ActorSourcePrimaryProfile:
		return "primary profile"
	case ActorSourceProjectOwner:
		return "project owner (default)"
	}
	return source
}

// LaunchBinding is the identity an agent process was started with. It is
// read once from the environment, so every command the agent runs inherits
// it: OUTBUILD_ACTOR names the actor and OUTBUILD_PROJECT_ID the project,
// and both are required. A bound process can resolve and sign as no one else.
type LaunchBinding struct {
	Actor   string `json:"actor,omitempty"`
	Project string `json:"project_id,omitempty"`
	// Deprecated is true when the actor came from OUTBUILD_AGENT_ID, the
	// pre-R5 spelling, which is still read for one minor release.
	Deprecated bool `json:"-"`
}

func (b LaunchBinding) Bound() bool { return b.Actor != "" }

// LaunchBindingFromEnvironment reads the launch binding of this process.
func LaunchBindingFromEnvironment() (LaunchBinding, error) {
	actor := strings.TrimSpace(os.Getenv("OUTBUILD_ACTOR"))
	legacy := strings.TrimSpace(os.Getenv("OUTBUILD_AGENT_ID"))
	binding := LaunchBinding{Actor: actor, Project: strings.TrimSpace(os.Getenv("OUTBUILD_PROJECT_ID"))}
	switch {
	case legacy == "":
	case actor == "":
		binding.Actor, binding.Deprecated = legacy, true
	case actor != legacy:
		return LaunchBinding{}, fmt.Errorf("OUTBUILD_ACTOR=%q and the deprecated OUTBUILD_AGENT_ID=%q disagree; unset OUTBUILD_AGENT_ID", actor, legacy)
	}
	if (binding.Actor == "") != (binding.Project == "") {
		return LaunchBinding{}, errors.New("a launch binding needs both OUTBUILD_ACTOR and OUTBUILD_PROJECT_ID; set both (see `outbuild agent env`) or neither")
	}
	return binding, nil
}

// LaunchEnvironment returns the variables that bind an agent process to
// actor in projectID.
// JoinTokenVariable carries an RFC 0052 join token to `outbuild agent join`.
const JoinTokenVariable = "OUTBUILD_JOIN_TOKEN"

func LaunchEnvironment(projectID, actor string) []string {
	return []string{"OUTBUILD_ACTOR=" + actor, "OUTBUILD_PROJECT_ID=" + projectID}
}

// agentMarkers are variables agent tools set in the shells they run. They
// are a safety net only: an unbound process carrying one must name its
// identity rather than fall through to the owner (RFC 0051). Nothing
// depends on this list being complete.
var agentMarkers = []string{
	"CLAUDECODE", "CLAUDE_CODE_SESSION_ID", // Claude Code
	"CODEX_THREAD_ID",                 // Codex
	"OPENCODE", "OPENCODE_SESSION_ID", // OpenCode
	"AI_AGENT", // cross-tool convention
}

// AgentMarkerVariables lists the variables AgentMarker checks.
func AgentMarkerVariables() []string { return append([]string(nil), agentMarkers...) }

// AgentMarker returns the first agent marker variable set in this process,
// or "" for an ordinary terminal.
func AgentMarker() string {
	for _, name := range agentMarkers {
		if strings.TrimSpace(os.Getenv(name)) != "" {
			return name
		}
	}
	return ""
}

type ActorResolutionRequest struct {
	ProjectID    string
	ProjectOwner string
	// Binding, when bound, is the only identity this process resolves to.
	// ExplicitActor is then ignored here: the caller resolves display names
	// against project state and refuses any other actor.
	Binding         LaunchBinding
	ExplicitActor   string
	ExplicitProfile string
	UserConfig      UserConfig
}

type ActorResolution struct {
	Actor     string `json:"actor"`
	Source    string `json:"source"`
	Profile   string `json:"profile,omitempty"`
	ProjectID string `json:"project_id"`
}

// ResolveActor picks the actor for one command (RFC 0051): the launch
// binding, then --actor, then the deprecated --profile, then the primary
// profile when it belongs to this project and is not an agent, then the
// project owner.
func ResolveActor(request ActorResolutionRequest) (ActorResolution, error) {
	request.ExplicitActor = strings.TrimSpace(request.ExplicitActor)
	request.ExplicitProfile = strings.TrimSpace(request.ExplicitProfile)
	if request.ProjectID == "" || request.ProjectOwner == "" {
		return ActorResolution{}, errors.New("project ID and owner are required for actor resolution")
	}
	result := ActorResolution{ProjectID: request.ProjectID}
	if request.Binding.Bound() {
		if request.ExplicitProfile != "" {
			return ActorResolution{}, fmt.Errorf("this process is launch-bound to %q (OUTBUILD_ACTOR); --profile is not allowed", request.Binding.Actor)
		}
		result.Actor, result.Source = request.Binding.Actor, ActorSourceLaunchBinding
		return result, nil
	}
	if request.ExplicitActor != "" {
		result.Actor, result.Source = request.ExplicitActor, ActorSourceFlag
		return result, nil
	}
	if request.ExplicitProfile != "" {
		profile, found := request.UserConfig.Profiles[request.ExplicitProfile]
		if !found {
			return ActorResolution{}, fmt.Errorf("profile %q not found", request.ExplicitProfile)
		}
		if profile.ProjectID != request.ProjectID {
			return ActorResolution{}, fmt.Errorf(
				"profile %q belongs to project %s, not %s",
				request.ExplicitProfile, profile.ProjectID, request.ProjectID,
			)
		}
		result.Actor, result.Source, result.Profile = profile.Actor, ActorSourceProfileFlag, request.ExplicitProfile
		return result, nil
	}
	if name := request.UserConfig.ActiveProfile; name != "" {
		profile, found := request.UserConfig.Profiles[name]
		if found && profile.ProjectID == request.ProjectID && profile.PrincipalType != PrincipalTypeAgent {
			result.Actor, result.Source, result.Profile = profile.Actor, ActorSourcePrimaryProfile, name
			return result, nil
		}
	}
	result.Actor, result.Source = request.ProjectOwner, ActorSourceProjectOwner
	return result, nil
}

// UserConfig is the per-user profile index. ActiveProfile is the primary
// profile: it may name only a human principal (RFC 0051).
type UserConfig struct {
	ActiveProfile string             `json:"active_profile,omitempty"`
	UpdateChannel string             `json:"update_channel"`
	CheckUpdates  bool               `json:"check_updates"`
	Profiles      map[string]Profile `json:"profiles"`
	// Warnings reports what loading changed, for the caller to show.
	Warnings []string `json:"-"`
}

// ClearAgentPrimary drops ActiveProfile when it names an agent, reporting
// whether it did.
func (c *UserConfig) ClearAgentPrimary() bool {
	if profile, ok := c.Profiles[c.ActiveProfile]; ok && profile.PrincipalType == PrincipalTypeAgent {
		c.Warnings = append(c.Warnings, fmt.Sprintf("cleared the primary profile %q: it names an agent, and only a human can be the primary profile", c.ActiveProfile))
		c.ActiveProfile = ""
		return true
	}
	return false
}

// RemoveProfilesForProject deletes every profile belonging to projectID
// from c.Profiles (mutated in place; persist it through UpdateUserConfig),
// clearing ActiveProfile if it pointed at one of them. Returns the removed
// profiles, sorted by name, so the caller can also purge their keyring
// credentials -- see RFC 0020's Service.DeleteProject, the only caller.
func (c UserConfig) RemoveProfilesForProject(projectID string) (UserConfig, []Profile) {
	removed := make([]Profile, 0)
	removedNames := make(map[string]bool)
	for name, p := range c.Profiles {
		if p.ProjectID != projectID {
			continue
		}
		removed = append(removed, p)
		removedNames[name] = true
		delete(c.Profiles, name)
	}
	if removedNames[c.ActiveProfile] {
		c.ActiveProfile = ""
	}
	sort.Slice(removed, func(i, j int) bool { return removed[i].Name < removed[j].Name })
	return c, removed
}

// RelocateProject updates ProjectRoot on every locally-saved profile
// belonging to projectID and returns the sorted list of updated profiles.
// Persist the update through UpdateUserConfig.
func (c UserConfig) RelocateProject(projectID, newRoot string) (UserConfig, []Profile) {
	updated := make([]Profile, 0)
	for name, p := range c.Profiles {
		if p.ProjectID != projectID {
			continue
		}
		p.ProjectRoot = newRoot
		c.Profiles[name] = p
		updated = append(updated, p)
	}
	sort.Slice(updated, func(i, j int) bool { return updated[i].Name < updated[j].Name })
	return c, updated
}

func ConfigDir() (string, error) {
	if v := os.Getenv("OUTBUILD_CONFIG_DIR"); v != "" {
		return v, nil
	}
	d, e := os.UserConfigDir()
	if e != nil {
		return "", e
	}
	return filepath.Join(d, "outbuild"), nil
}

func LoadOrCreateHostID() (string, error) {
	directory, err := ConfigDir()
	if err != nil {
		return "", err
	}
	if err = os.MkdirAll(directory, 0o700); err != nil {
		return "", err
	}
	path := filepath.Join(directory, hostIDFileName)
	read := func() (string, error) { return readHostID(path, true) }
	if value, readErr := read(); readErr == nil {
		return value, nil
	} else if !os.IsNotExist(readErr) {
		return "", readErr
	}
	random := make([]byte, hostIDBytes)
	if _, err = rand.Read(random); err != nil {
		return "", err
	}
	value := hex.EncodeToString(random)
	file, createErr := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if createErr != nil {
		if os.IsExist(createErr) {
			return read()
		}
		return "", createErr
	}
	if _, err = file.WriteString(value + "\n"); err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err != nil {
		return "", err
	}
	if closeErr != nil {
		return "", closeErr
	}
	return value, nil
}

func LoadHostID() (string, error) {
	directory, err := ConfigDir()
	if err != nil {
		return "", err
	}
	return readHostID(filepath.Join(directory, hostIDFileName), false)
}

func readHostID(path string, securePermissions bool) (string, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	value := strings.TrimSpace(string(raw))
	decoded, err := hex.DecodeString(value)
	if err != nil || len(decoded) != hostIDBytes {
		return "", errors.New("outbuild host ID is malformed")
	}
	if securePermissions {
		if err = os.Chmod(path, 0o600); err != nil {
			return "", err
		}
	}
	return value, nil
}

// LoadUserConfig reads the user profile index. If it needs migration,
// UpdateUserConfig rereads and rewrites the current file under the config lock.
func LoadUserConfig() (UserConfig, error) {
	c, migrate, err := readConfigSnapshot()
	if err != nil || !migrate {
		return c, err
	}
	if err = UpdateUserConfig(func(*UserConfig) error { return nil }); err != nil {
		return UserConfig{}, fmt.Errorf("migrate identity profiles: %w", err)
	}
	return c, nil
}

// UpdateUserConfig is the only way to change the profile index: it holds an
// exclusive cross-process lock while it re-reads the file, applies update
// and writes the result atomically.
func UpdateUserConfig(update func(*UserConfig) error) error {
	d, err := ConfigDir()
	if err != nil {
		return err
	}
	if err = os.MkdirAll(d, 0o700); err != nil {
		return err
	}
	unlock, err := lockConfig(filepath.Join(d, "config.lock"))
	if err != nil {
		return fmt.Errorf("lock identity profiles: %w", err)
	}
	defer unlock()
	c, _, err := readUserConfig()
	if err != nil {
		return err
	}
	if err = update(&c); err != nil {
		return err
	}
	return writeUserConfig(d, c)
}

// SaveUserConfig replaces the whole profile index under the config lock.
// Code that changes part of the index must use UpdateUserConfig instead, so
// it applies its change to the current file rather than a stale copy.
func SaveUserConfig(c UserConfig) error {
	return UpdateUserConfig(func(current *UserConfig) error {
		*current = c
		return nil
	})
}

// LockCredential takes an exclusive cross-process lock for creating
// actor's key in projectID, so two processes joining as the same agent
// can't each generate and store a different key (RFC 0052).
func LockCredential(projectID, actor string) (func(), error) {
	d, err := ConfigDir()
	if err != nil {
		return nil, err
	}
	locks := filepath.Join(d, "credential-locks")
	if err = os.MkdirAll(locks, 0o700); err != nil {
		return nil, err
	}
	return lockConfig(filepath.Join(locks, projectID+"--"+actor+".lock"))
}

func emptyUserConfig() UserConfig {
	return UserConfig{UpdateChannel: "stable", Profiles: map[string]Profile{}}
}

// readUserConfig parses config.json, applying the R5 migration in memory and
// reporting whether the file needs rewriting.
func readUserConfig() (UserConfig, bool, error) {
	d, e := ConfigDir()
	if e != nil {
		return UserConfig{}, false, e
	}
	b, e := os.ReadFile(filepath.Join(d, "config.json"))
	if os.IsNotExist(e) {
		return emptyUserConfig(), false, nil
	}
	if e != nil {
		return UserConfig{}, false, e
	}
	var c UserConfig
	if e = json.Unmarshal(b, &c); e != nil {
		return UserConfig{}, false, e
	}
	if c.Profiles == nil {
		c.Profiles = map[string]Profile{}
	}
	cleared := c.ClearAgentPrimary()
	return c, needsMigration(b) || cleared, nil
}

// writeUserConfig replaces config.json atomically through a temp file unique
// to this write, so concurrent writers never share a temp path.
func writeUserConfig(dir string, c UserConfig) error {
	b, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, "config.json.*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err = tmp.Write(append(b, '\n')); err != nil {
		_ = tmp.Close()
		return err
	}
	if err = tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return err
	}
	if err = tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), filepath.Join(dir, "config.json"))
}

// needsMigration reports whether raw still carries pre-R5 fields.
func needsMigration(raw []byte) bool {
	var legacy struct {
		BySession  json.RawMessage `json:"active_profile_by_session"`
		BySessions json.RawMessage `json:"active_profiles_by_session_project"`
		Profiles   map[string]struct {
			HostLabel *string `json:"host_label"`
		} `json:"profiles"`
	}
	if json.Unmarshal(raw, &legacy) != nil {
		return false
	}
	if legacy.BySession != nil || legacy.BySessions != nil {
		return true
	}
	for _, profile := range legacy.Profiles {
		if profile.HostLabel != nil {
			return true
		}
	}
	return false
}
func ResolveCredential(s Store, p, a string) (Credential, error) {
	if raw := os.Getenv("OUTBUILD_CREDENTIAL"); raw != "" {
		var c Credential
		if e := json.Unmarshal([]byte(raw), &c); e != nil {
			return Credential{}, fmt.Errorf("OUTBUILD_CREDENTIAL: %w", e)
		}
		if c.ProjectID != p || c.Actor != a {
			return Credential{}, errors.New("environment credential does not match project and actor")
		}
		return c, nil
	}
	return s.Get(p, a)
}
