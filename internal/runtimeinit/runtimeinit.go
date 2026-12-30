package runtimeinit

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/personalauthority"
	"github.com/DhanushSantosh/OutBuild/internal/remote"
	"github.com/DhanushSantosh/OutBuild/internal/skills"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"github.com/google/uuid"
)

const personalAuthorityActor = "__personal_authority__"

type Config struct {
	ProjectRoot string
	Force       bool
	Owner       string
	// OwnerName is the owner's display name. Empty means the owner ID.
	OwnerName        string
	Mode             string
	AuthorityURL     string
	AuthorityToken   string
	ServicePublicKey string
	DaemonEndpoint   string
}

type Result struct {
	ProjectID      string `json:"project_id"`
	RuntimeMode    string `json:"runtime_mode"`
	Database       string `json:"database,omitempty"`
	AuthorityURL   string `json:"authority_url,omitempty"`
	DaemonEndpoint string `json:"daemon_endpoint"`
	SkillWarning   string `json:"-"`
}

// DatabasePath is the Personal authority's database: the project's only
// copy of its history, so it lives under data/, never cache/ (R1 D6).
func DatabasePath(projectRoot string) string {
	return filepath.Join(projectRoot, store.Runtime, "data", "authority.db")
}

// LegacyDatabasePath is where projects before R7 kept that database. A
// project upgrade moves it to DatabasePath.
func LegacyDatabasePath(projectRoot string) string {
	return filepath.Join(projectRoot, store.Runtime, "cache", "personal-authority.db")
}

// LegacyProjectionPath is where Personal projects used to keep a cache copy
// of their history. The daemon now reads the project database directly, and
// a project upgrade removes this file after moving any drafts out of it.
func LegacyProjectionPath(projectRoot string) string {
	return filepath.Join(projectRoot, store.Runtime, "cache", "personal-projection.db")
}

func DraftPath(projectRoot string) string {
	return filepath.Join(projectRoot, store.Runtime, "data", "drafts.db")
}

// validateProjectDirectory protects both direct and symlinked references
// to broad user directories. --force is required to initialize them.
func validateProjectDirectory(path string) error {
	if resolved, err := filepath.EvalSymlinks(path); err == nil {
		path = resolved
	}
	if filepath.Dir(path) == path {
		return errors.New("refusing to initialize at the filesystem root without --force")
	}
	if home, err := os.UserHomeDir(); err == nil {
		if resolved, err := filepath.EvalSymlinks(home); err == nil {
			home = resolved
		}
		if path == home {
			return errors.New("refusing to initialize in the home directory without --force")
		}
		rootInfo, rootErr := os.Stat(path)
		homeInfo, homeErr := os.Stat(home)
		if rootErr == nil && homeErr == nil && os.SameFile(rootInfo, homeInfo) {
			return errors.New("refusing to initialize in the home directory without --force")
		}
	}
	return nil
}

func Initialize(ctx context.Context, config Config) (Result, error) {
	config.ProjectRoot = strings.TrimSpace(config.ProjectRoot)
	config.Owner = strings.TrimSpace(config.Owner)
	config.Mode = strings.ToLower(strings.TrimSpace(config.Mode))
	if config.OwnerName = strings.TrimSpace(config.OwnerName); config.OwnerName == "" {
		config.OwnerName = config.Owner
	}
	if config.ProjectRoot == "" || config.Owner == "" {
		return Result{}, errors.New("project root and owner are required")
	}
	if config.Mode != "personal" && config.Mode != "service" {
		return Result{}, errors.New("runtime mode must be personal or service")
	}
	absoluteRoot, err := filepath.Abs(config.ProjectRoot)
	if err != nil {
		return Result{}, fmt.Errorf("resolve project root: %w", err)
	}
	config.ProjectRoot = absoluteRoot
	if !config.Force {
		if err := validateProjectDirectory(absoluteRoot); err != nil {
			return Result{}, err
		}
	}
	runtimePath := filepath.Join(config.ProjectRoot, store.Runtime)
	if _, err := os.Stat(runtimePath); err == nil {
		return Result{}, errors.New("runtime is already initialized for OutBuild")
	} else if !os.IsNotExist(err) {
		return Result{}, fmt.Errorf("inspect runtime: %w", err)
	}
	bootstrapPath := filepath.Join(config.ProjectRoot, store.Bootstrap)
	if _, err := os.Lstat(bootstrapPath); err == nil {
		return Result{}, fmt.Errorf("%s already exists; remove or rename it before initializing OutBuild", store.Bootstrap)
	} else if !os.IsNotExist(err) {
		return Result{}, fmt.Errorf("inspect %s: %w", store.Bootstrap, err)
	}

	if _, err := os.Lstat(filepath.Join(config.ProjectRoot, ".agent-comms", "config.json")); err == nil {
		return Result{}, errors.New("an existing project must be migrated before initializing OutBuild in this directory")
	} else if !os.IsNotExist(err) {
		return Result{}, fmt.Errorf("inspect previous project: %w", err)
	}

	projectID := "ob-" + uuid.NewString()
	if config.DaemonEndpoint == "" {
		config.DaemonEndpoint = DaemonEndpoint(config.ProjectRoot, projectID)
	}
	ownerCredential, err := identity.Generate(projectID, config.Owner)
	if err != nil {
		return Result{}, err
	}
	credentialStore := identity.DefaultStore()
	if err = credentialStore.Put(ownerCredential); err != nil {
		return Result{}, fmt.Errorf("store owner credential: %w", err)
	}
	keepOwnerCredential := false
	keepAuthorityCredential := false
	defer func() {
		if !keepOwnerCredential {
			_ = credentialStore.Delete(projectID, config.Owner)
		}
		if config.Mode == "personal" && !keepAuthorityCredential {
			_ = credentialStore.Delete(projectID, personalAuthorityActor)
		}
	}()

	stagePath := filepath.Join(config.ProjectRoot, "."+strings.TrimPrefix(store.Runtime, ".")+"-init-"+uuid.NewString())
	if err = os.MkdirAll(filepath.Join(stagePath, "data"), 0o700); err != nil {
		return Result{}, err
	}
	defer os.RemoveAll(stagePath)

	runtimeConfig := newRuntimeConfig(config, projectID)
	result := Result{ProjectID: projectID, RuntimeMode: config.Mode, DaemonEndpoint: config.DaemonEndpoint}
	switch config.Mode {
	case "personal":
		// The stage directory becomes the runtime folder, so this is
		// DatabasePath once it is renamed into place.
		databasePath := filepath.Join(stagePath, "data", filepath.Base(DatabasePath(config.ProjectRoot)))
		publicKey, initializeErr := initializePersonal(ctx, databasePath, projectID, config.Owner, config.OwnerName, ownerCredential, credentialStore)
		if initializeErr != nil {
			return Result{}, initializeErr
		}
		runtimeConfig.ServicePublicKey = publicKey
		result.Database = DatabasePath(config.ProjectRoot)
	case "service":
		if config.AuthorityURL == "" || config.ServicePublicKey == "" {
			return Result{}, errors.New("service mode requires authority URL and service public key")
		}
		if err = initializeService(ctx, config.AuthorityURL, config.AuthorityToken, projectID, config.Owner, config.OwnerName, ownerCredential); err != nil {
			return Result{}, err
		}
		result.AuthorityURL = config.AuthorityURL
	}

	if err = writeRuntimeFiles(stagePath, runtimeConfig); err != nil {
		return Result{}, err
	}
	if err = os.Rename(stagePath, runtimePath); err != nil {
		return Result{}, fmt.Errorf("publish runtime: %w", err)
	}
	published := true
	defer func() {
		if published {
			return
		}
		_ = os.RemoveAll(runtimePath)
	}()
	projectStore := store.Open(config.ProjectRoot)
	if err = projectStore.EnsureRuntimeHidden(); err != nil {
		published = false
		return Result{}, err
	}
	bootstrap := store.PersonalBootstrap()
	if config.Mode == "service" {
		bootstrap = store.ServiceBootstrap()
	}
	if err = writeExclusive(bootstrapPath, bootstrap, 0o644); err != nil {
		published = false
		return Result{}, fmt.Errorf("publish bootstrap: %w", err)
	}
	if err = saveProfile(config.ProjectRoot, projectID, config.Owner); err != nil {
		_ = os.Remove(bootstrapPath)
		published = false
		return Result{}, fmt.Errorf("save owner profile: %w", err)
	}
	keepOwnerCredential = true
	keepAuthorityCredential = true
	if _, skillErr := skills.Install(config.ProjectRoot, false); skillErr != nil {
		result.SkillWarning = "could not install OutBuild skills: " + skillErr.Error() + "; run `outbuild skill install`"
	}
	return result, nil
}

// newRuntimeConfig is a new checkout's runtime configuration.
func newRuntimeConfig(config Config, projectID string) store.Config {
	runtimeConfig := store.Config{
		SchemaVersion: model.SchemaVersion, ToolkitVersion: store.RuntimeVersion,
		ToolkitBuildID:       store.RuntimeBuildID,
		ProjectFormatVersion: store.ProjectFormatVersion, ManagedFilesVersion: store.ManagedFilesVersion,
		RuntimeMode: config.Mode, AuthorityURL: config.AuthorityURL,
		ServicePublicKey: config.ServicePublicKey, DaemonEndpoint: config.DaemonEndpoint,
		ProjectID: projectID, Owner: config.Owner, DefaultLease: "4h", StaleGrace: "1h",
		ActiveRetention: "168h", SummaryLimit: 1200, ArtifactLimitBytes: 5 * 1024 * 1024,
	}
	runtimeConfig.MinimumToolkit = store.RuntimeVersion
	runtimeConfig.ManagedFileHashes = store.ManagedHashes(runtimeConfig)
	return runtimeConfig
}

// Connect sets up a checkout of an existing Team project from a join grant
// (R1 L8). Unlike Initialize it creates nothing on the authority and stores
// no owner key: the agent's own key is made when it joins. A committed
// service bootstrap file is accepted as it is.
func Connect(projectRoot string, grant identity.TeamJoinGrant) (Result, error) {
	root, err := filepath.Abs(strings.TrimSpace(projectRoot))
	if err != nil {
		return Result{}, fmt.Errorf("resolve project root: %w", err)
	}
	if err = validateProjectDirectory(root); err != nil {
		return Result{}, err
	}
	runtimePath := filepath.Join(root, store.Runtime)
	if _, err = os.Stat(runtimePath); err == nil {
		return Result{}, errors.New("runtime is already initialized for OutBuild")
	} else if !os.IsNotExist(err) {
		return Result{}, fmt.Errorf("inspect runtime: %w", err)
	}
	bootstrapPath := filepath.Join(root, store.Bootstrap)
	existing, readErr := os.ReadFile(bootstrapPath)
	writeBootstrap := os.IsNotExist(readErr)
	if !writeBootstrap && (readErr != nil || string(existing) != string(store.ServiceBootstrap())) {
		return Result{}, fmt.Errorf("%s exists and is not a Team project's bootstrap", store.Bootstrap)
	}
	config := Config{
		ProjectRoot: root, Owner: grant.Owner, Mode: "service", AuthorityURL: grant.AuthorityURL,
		ServicePublicKey: grant.ServicePublicKey, DaemonEndpoint: DaemonEndpoint(root, grant.ProjectID),
	}
	stagePath := filepath.Join(root, "."+strings.TrimPrefix(store.Runtime, ".")+"-connect-"+uuid.NewString())
	if err = os.MkdirAll(filepath.Join(stagePath, "data"), 0o700); err != nil {
		return Result{}, err
	}
	defer os.RemoveAll(stagePath)
	if err = writeRuntimeFiles(stagePath, newRuntimeConfig(config, grant.ProjectID)); err != nil {
		return Result{}, err
	}
	if err = os.Rename(stagePath, runtimePath); err != nil {
		return Result{}, fmt.Errorf("publish runtime: %w", err)
	}
	if err = store.Open(root).EnsureRuntimeHidden(); err == nil && writeBootstrap {
		err = writeExclusive(bootstrapPath, store.ServiceBootstrap(), 0o644)
	}
	if err != nil {
		_ = os.RemoveAll(runtimePath)
		return Result{}, err
	}
	return Result{ProjectID: grant.ProjectID, RuntimeMode: "service", AuthorityURL: grant.AuthorityURL, DaemonEndpoint: config.DaemonEndpoint}, nil
}

func initializePersonal(ctx context.Context, databasePath, projectID, owner, ownerName string, ownerCredential identity.Credential, credentials identity.Store) (string, error) {
	authorityCredential, err := identity.Generate(projectID, personalAuthorityActor)
	if err != nil {
		return "", err
	}
	if err = credentials.Put(authorityCredential); err != nil {
		return "", fmt.Errorf("store personal authority credential: %w", err)
	}
	keepCredential := false
	defer func() {
		if !keepCredential {
			_ = credentials.Delete(projectID, personalAuthorityActor)
		}
	}()
	signer, err := controlplane.NewSigner(authorityCredential.PrivateKey)
	if err != nil {
		return "", err
	}
	engine, err := personalauthority.Open(databasePath, signer)
	if err != nil {
		return "", err
	}
	defer engine.Close()
	if err = engine.CreateProject(ctx, projectID, owner); err != nil {
		return "", err
	}
	for _, command := range initialCommands(projectID, owner, ownerName, ownerCredential) {
		if _, _, err = engine.Command(ctx, command); err != nil {
			return "", fmt.Errorf("initialize personal authority: %w", err)
		}
	}
	keepCredential = true
	return signer.PublicKey(), nil
}

func initializeService(ctx context.Context, authorityURL, authorityToken, projectID, owner, ownerName string, ownerCredential identity.Credential) error {
	client, err := remote.NewWithToken(authorityURL, controlplane.DefaultRequestTimeout, authorityToken)
	if err != nil {
		return err
	}
	if err = client.CreateProject(ctx, projectID, owner); err != nil {
		return fmt.Errorf("create authoritative project: %w", err)
	}
	for _, command := range initialCommands(projectID, owner, ownerName, ownerCredential) {
		if _, _, err = client.Command(ctx, command); err != nil {
			return fmt.Errorf("initialize authoritative project: %w", err)
		}
	}
	return nil
}

func initialCommands(projectID, owner, ownerName string, credential identity.Credential) []controlplane.Command {
	payloads := []struct {
		eventType string
		payload   any
	}{
		{"agent.register", model.AgentRegistered{PublicKey: credential.PublicKey, PrincipalType: model.PrincipalHuman, DisplayName: ownerName}},
		{"agent.activate", model.AgentActivated{Role: model.RoleOwner, Capabilities: []string{"*"}, Scopes: []string{"*"}}},
	}
	commands := make([]controlplane.Command, 0, len(payloads))
	for _, item := range payloads {
		payload, _ := model.EncodePayload(item.eventType, item.payload)
		command := controlplane.Command{
			ProjectID: projectID, Actor: owner, Type: item.eventType, EntityID: owner,
			Payload: payload, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC(),
		}
		if item.eventType == "agent.register" {
			command.PublicKey = credential.PublicKey
		}
		_ = command.Sign(credential.PrivateKey)
		commands = append(commands, command)
	}
	return commands
}

func writeRuntimeFiles(runtimePath string, config store.Config) error {
	for _, directory := range []string{"artifacts/sha256", "data", "tmp"} {
		if err := os.MkdirAll(filepath.Join(runtimePath, directory), 0o700); err != nil {
			return err
		}
	}
	configJSON, err := json.MarshalIndent(config, "", "  ")
	if err != nil {
		return err
	}
	if err = os.WriteFile(filepath.Join(runtimePath, "config.json"), append(configJSON, '\n'), 0o600); err != nil {
		return err
	}
	if err = os.WriteFile(filepath.Join(runtimePath, "AGENT_INSTRUCTIONS.md"), store.AgentInstructions(), 0o644); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(runtimePath, ".gitignore"), store.RuntimeGitignore(), 0o644)
}

func writeExclusive(path string, data []byte, mode os.FileMode) error {
	file, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, mode)
	if err != nil {
		return err
	}
	if _, err = file.Write(data); err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err == nil {
		err = closeErr
	}
	return err
}

func saveProfile(projectRoot, projectID, owner string) error {
	name := projectID + ":" + owner
	// The owner needs no primary-profile selection: an unbound command in
	// this project already defaults to the owner (RFC 0051).
	return identity.UpdateUserConfig(func(userConfig *identity.UserConfig) error {
		userConfig.Profiles[name] = identity.Profile{
			Name: name, ProjectID: projectID, Actor: owner, ProjectRoot: projectRoot,
			PrincipalType: identity.PrincipalTypeHuman,
		}
		return nil
	})
}
