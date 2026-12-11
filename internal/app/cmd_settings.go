package app

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/localcache"
	"github.com/DhanushSantosh/OutBuild/internal/sessionbind"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"github.com/spf13/cobra"
)

func (c *cli) profileCmd() *cobra.Command {
	root := &cobra.Command{Use: "profile"}
	current := &cobra.Command{Use: "current", Args: cobra.NoArgs, Short: "Show the active signing profile", RunE: func(cmd *cobra.Command, args []string) error {
		// projectOptional (RFC 0027 section 12): inside a project the fully
		// resolved actor (host binding, session scope, ...) is available;
		// outside one, fall back to the active profile in user config so
		// the command still answers.
		if c.actorResolution.Actor != "" {
			return c.emitDocument("profile.current", c.actorResolution, cliui.Document{
				Title:  "Active profile",
				Status: cliui.StatusInfo,
				Fields: []cliui.Field{
					{Label: "Actor", Value: c.actorResolution.Actor},
					{Label: "Profile", Value: c.actorResolution.Profile},
					{Label: "Source", Value: c.actorResolution.Source},
					{Label: "Project", Value: c.actorResolution.ProjectID},
				},
			})
		}
		u, e := identity.LoadUserConfig()
		if e != nil {
			return e
		}
		sessionID, _ := sessionbind.Capture()
		activeName := u.ActiveProfileFor(sessionID, "")
		active := u.Profiles[activeName]
		result := map[string]any{"active": activeName, "profile": active, "session_scoped": sessionID != ""}
		return c.emitDocument("profile.current", result, cliui.Document{
			Title:  "Active profile",
			Status: cliui.StatusInfo,
			Fields: []cliui.Field{
				{Label: "Profile", Value: activeName},
				{Label: "Actor", Value: active.Actor},
				{Label: "Project", Value: active.ProjectID},
				{Label: "Session scoped", Value: map[bool]string{true: "yes", false: "no"}[sessionID != ""]},
			},
		})
	}}
	list := &cobra.Command{Use: "list", Short: "List local signing profiles", RunE: func(cmd *cobra.Command, args []string) error {
		u, e := identity.LoadUserConfig()
		if e != nil {
			return e
		}
		sessionID, _ := sessionbind.Capture()
		var projectID string
		if root, ok := currentInitializedProject(c.project); ok {
			if cfg, err := store.Open(root).Config(); err == nil {
				projectID = cfg.ProjectID
			}
		}
		active := u.ActiveProfileFor(sessionID, projectID)
		// session_scoped tells the caller (human or agent) whether "active"
		// below reflects its own isolated session or the shared,
		// machine-wide legacy default -- see RFC 0016.
		result := map[string]any{
			"active": active, "profiles": u.Profiles,
			"session_scoped": sessionID != "",
		}
		names := make([]string, 0, len(u.Profiles))
		for name := range u.Profiles {
			names = append(names, name)
		}
		sort.Strings(names)
		rows := make([][]string, 0, len(names))
		for _, name := range names {
			profile := u.Profiles[name]
			marker := ""
			if name == active {
				marker = "active"
			}
			rows = append(rows, []string{name, profile.Actor, profile.ProjectID, profile.HostLabel, marker})
		}
		return c.emitTable("profile.list", result, []string{"PROFILE", "ACTOR", "PROJECT", "HOST", "STATE"}, rows)
	}}
	var name string
	use := &cobra.Command{Use: "use [profile]", Args: cobra.MaximumNArgs(1), Short: "Select the active signing profile", RunE: func(cmd *cobra.Command, args []string) error {
		selected := name
		if len(args) == 1 {
			if cmd.Flags().Changed("name") {
				return errors.New("specify the profile as a positional name or with --name")
			}
			selected = args[0]
		}
		if strings.TrimSpace(selected) == "" {
			return errors.New("a profile name is required; pass it as an argument or with --name")
		}
		u, e := identity.LoadUserConfig()
		if e != nil {
			return e
		}
		profile, ok := u.Profiles[selected]
		if !ok {
			return fmt.Errorf("profile %q not found", selected)
		}
		sessionID, _ := sessionbind.Capture()
		// Scoped to this exact session when one is recognized (an agent's
		// own conversation, most commonly) rather than the legacy
		// machine-wide field every other process would otherwise inherit
		// too -- see RFC 0016.
		u.SetActiveProfileFor(sessionID, profile.ProjectID, selected)
		if e = identity.SaveUserConfig(u); e != nil {
			return e
		}
		result := map[string]any{"active": selected, "session_scoped": sessionID != ""}
		return c.emitDocument("profile.use", result, cliui.Document{
			Title: "Profile selected", Status: cliui.StatusSuccess,
			Fields: []cliui.Field{{Label: "Profile", Value: selected}, {Label: "Session scoped", Value: map[bool]string{true: "yes", false: "no"}[sessionID != ""]}},
		})
	}}
	use.Flags().StringVar(&name, "name", "", "profile name")

	var relocateProjectID, relocatePath string
	relocate := &cobra.Command{
		Use:   "relocate",
		Args:  cobra.NoArgs,
		Short: "Update the saved directory path for a registered project's local profiles",
		RunE: func(cmd *cobra.Command, args []string) error {
			projectID := strings.TrimSpace(relocateProjectID)
			rawPath := strings.TrimSpace(relocatePath)
			if projectID == "" {
				return errors.New("--project-id is required")
			}
			if rawPath == "" {
				return errors.New("--path is required")
			}
			absPath, err := filepath.Abs(rawPath)
			if err != nil {
				return fmt.Errorf("resolve project path: %w", err)
			}
			resolved := filepath.Clean(absPath)
			if evalPath, evalErr := filepath.EvalSymlinks(absPath); evalErr == nil {
				resolved = filepath.Clean(evalPath)
			}
			info, err := os.Stat(resolved)
			if err != nil || !info.IsDir() {
				return fmt.Errorf("project directory does not exist: %s", resolved)
			}
			cfg, err := store.Open(resolved).Config()
			if err != nil {
				return fmt.Errorf("target directory is not an initialized OutBuild project: %w", err)
			}
			if cfg.ProjectID != projectID {
				return fmt.Errorf("target directory belongs to project %s, not %s", cfg.ProjectID, projectID)
			}
			u, err := identity.LoadUserConfig()
			if err != nil {
				return err
			}
			updated, moved := u.RelocateProject(projectID, resolved)
			if len(moved) == 0 {
				return fmt.Errorf("no local profiles found for project %s", projectID)
			}
			if err := identity.SaveUserConfig(updated); err != nil {
				return err
			}
			names := make([]string, 0, len(moved))
			for _, p := range moved {
				names = append(names, p.Name)
			}
			result := map[string]any{
				"project_id":       projectID,
				"project_root":     resolved,
				"profiles_updated": names,
			}
			return c.emitDocument("profile.relocate", result, cliui.Document{
				Title:  "Project directory updated",
				Status: cliui.StatusSuccess,
				Fields: []cliui.Field{
					{Label: "Project", Value: projectID},
					{Label: "Directory", Value: resolved},
					{Label: "Profiles updated", Value: fmt.Sprint(len(names))},
				},
			})
		},
	}
	relocate.Flags().StringVar(&relocateProjectID, "project-id", "", "registered OutBuild project ID")
	relocate.Flags().StringVar(&relocatePath, "path", "", "new path to the initialized OutBuild project directory")

	var removeProjectID string
	var purgeCredentials bool
	removeProject := &cobra.Command{
		Use:   "remove-project",
		Args:  cobra.NoArgs,
		Short: "Remove all local profiles and saved credentials for a project on this machine",
		RunE: func(cmd *cobra.Command, args []string) error {
			projectID := strings.TrimSpace(removeProjectID)
			if projectID == "" {
				return errors.New("--project-id is required")
			}
			u, err := identity.LoadUserConfig()
			if err != nil {
				return err
			}
			updated, removed := u.RemoveProfilesForProject(projectID)
			if len(removed) == 0 {
				return fmt.Errorf("no local profiles found for project %s", projectID)
			}
			removedNames := make([]string, 0, len(removed))
			keyringRemoved := make([]string, 0)
			warnings := make([]string, 0)
			actors := make(map[string]struct{})
			for _, p := range removed {
				removedNames = append(removedNames, p.Name)
				actors[p.Actor] = struct{}{}
				actors[identity.ElevatedActor(p.Actor)] = struct{}{}
			}
			cachePurged := false
			cachePath := strings.TrimSpace(os.Getenv("OUTBUILD_CACHE_PATH"))
			if cachePath == "" {
				if configDir, cfgErr := identity.ConfigDir(); cfgErr == nil {
					cachePath = filepath.Join(configDir, "cache.db")
				}
			}
			if cachePath != "" {
				if purgeErr := localcache.PurgeProject(cachePath, projectID); purgeErr != nil {
					return fmt.Errorf("purge local cache: %w", purgeErr)
				}
				cachePurged = true
			}
			if purgeCredentials {
				actors[identity.PersonalAuthorityActor] = struct{}{}
				creds := identity.DefaultStore()
				var failures []error
				for actor := range actors {
					if err := creds.Delete(projectID, actor); err == nil {
						keyringRemoved = append(keyringRemoved, actor)
					} else if !identity.IsMissingCredential(err) {
						failures = append(failures, fmt.Errorf("remove credential for %s: %w", actor, err))
					}
				}
				if err := errors.Join(failures...); err != nil {
					return err
				}
				sort.Strings(keyringRemoved)
			}
			// Keep the profiles until cleanup completes so a retry can find
			// the same actors even if the first attempt removed some keys.
			if err := identity.SaveUserConfig(updated); err != nil {
				return err
			}
			result := map[string]any{
				"project_id":       projectID,
				"profiles_removed": removedNames,
				"keyring_removed":  keyringRemoved,
				"cache_purged":     cachePurged,
				"warnings":         warnings,
			}
			return c.emitDocument("profile.remove-project", result, cliui.Document{
				Title:  "Project removed from local profiles",
				Status: cliui.StatusSuccess,
				Fields: []cliui.Field{
					{Label: "Project", Value: projectID},
					{Label: "Profiles removed", Value: fmt.Sprint(len(removedNames))},
					{Label: "Credentials removed", Value: fmt.Sprint(len(keyringRemoved))},
				},
			})
		},
	}
	removeProject.Flags().StringVar(&removeProjectID, "project-id", "", "registered OutBuild project ID")
	removeProject.Flags().BoolVar(&purgeCredentials, "purge-credentials", true, "also delete locally stored signing credentials for the project")

	root.AddCommand(current, list, use, relocate, removeProject)
	return root
}
func (c *cli) configCmd() *cobra.Command {
	root := &cobra.Command{
		Use:   "config",
		Short: "Inspect and set user and project configuration",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, args []string) error {
			u, e := identity.LoadUserConfig()
			if e != nil {
				return e
			}
			result := map[string]any{"user": u, "precedence": []string{"flags", "environment", "project", "user", "defaults"}}
			fields := []cliui.Field{
				{Label: "Active profile", Value: u.ActiveProfile}, {Label: "Update channel", Value: u.UpdateChannel},
			}
			// projectOptional: c.svc is nil outside an initialized project
			// (RFC 0027 section 12). Report user config only in that case.
			if c.svc != nil {
				p, cfgErr := c.svc.Store.Config()
				if cfgErr != nil {
					return cfgErr
				}
				result["project"] = p
				state, stateErr := c.svc.State()
				if stateErr == nil {
					result["invocation_policies"] = state.InvocationPolicies
				}
				result["limits"] = map[string]any{
					"max_runtime_concurrency": controlplane.MaxRuntimeConcurrency,
					"max_delivery_attempts":   controlplane.MaxDeliveryAttempts,
					"max_invocation_bytes":    controlplane.MaxInvocationBytes,
					"max_invocation_ttl":      controlplane.MaxInvocationTTL.String(),
				}
				fields = append([]cliui.Field{
					{Label: "Project", Value: p.ProjectID}, {Label: "Runtime mode", Value: p.RuntimeMode},
				}, fields...)
			} else {
				result["project"] = nil
			}
			return c.emitDocument("config", result, cliui.Document{
				Title: "Resolved configuration", Status: cliui.StatusInfo, Fields: fields,
				Hint: "Use --details for sources, control-plane limits, and the complete resolved configuration.",
			})
		},
	}
	// No `config theme`: the TUI has one palette now (the former
	// high-contrast one), so there is nothing left for this to select.
	// An older user config's "theme" key is simply ignored.
	return root
}
