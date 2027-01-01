package app

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/localcache"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"github.com/spf13/cobra"
)

func (c *cli) profileCmd() *cobra.Command {
	root := &cobra.Command{Use: "profile"}
	current := &cobra.Command{Use: "current", Args: cobra.NoArgs, Short: "Show which identity this process signs as", RunE: func(cmd *cobra.Command, args []string) error {
		// projectOptional (RFC 0027 section 12): inside a project the fully
		// resolved actor is available; outside one, report the launch
		// binding or the primary profile.
		if c.actorResolution.Actor != "" {
			return c.emitDocument("profile.current", c.actorResolution, cliui.Document{
				Title:  "Current identity",
				Status: cliui.StatusInfo,
				Fields: []cliui.Field{
					{Label: "Actor", Value: c.actorResolution.Actor},
					{Label: "Source", Value: identity.SourceLabel(c.actorResolution.Source)},
					{Label: "Profile", Value: c.actorResolution.Profile},
					{Label: "Project", Value: c.actorResolution.ProjectID},
				},
			})
		}
		binding, e := identity.LaunchBindingFromEnvironment()
		if e != nil {
			return e
		}
		u, e := identity.LoadUserConfig()
		if e != nil {
			return e
		}
		primary := u.Profiles[u.ActiveProfile]
		result := map[string]any{"active": u.ActiveProfile, "profile": primary, "launch_binding": binding}
		return c.emitDocument("profile.current", result, cliui.Document{
			Title:  "Current identity",
			Status: cliui.StatusInfo,
			Fields: []cliui.Field{
				{Label: "Launch-bound to", Value: binding.Actor},
				{Label: "Bound project", Value: binding.Project},
				{Label: "Primary profile", Value: u.ActiveProfile},
				{Label: "Primary actor", Value: primary.Actor},
			},
		})
	}}
	list := &cobra.Command{Use: "list", Short: "List local signing profiles", RunE: func(cmd *cobra.Command, args []string) error {
		u, e := identity.LoadUserConfig()
		if e != nil {
			return e
		}
		result := map[string]any{"active": u.ActiveProfile, "profiles": u.Profiles}
		names := make([]string, 0, len(u.Profiles))
		for name := range u.Profiles {
			names = append(names, name)
		}
		sort.Strings(names)
		rows := make([][]string, 0, len(names))
		for _, name := range names {
			profile := u.Profiles[name]
			marker := ""
			if name == u.ActiveProfile {
				marker = "primary"
			}
			rows = append(rows, []string{name, profile.Actor, profile.ProjectID, profile.PrincipalType, marker})
		}
		return c.emitTable("profile.list", result, []string{"PROFILE", "ACTOR", "PROJECT", "TYPE", "STATE"}, rows)
	}}
	var name string
	use := &cobra.Command{Use: "use [profile]", Args: cobra.MaximumNArgs(1), Short: "Select a project owner profile", RunE: func(cmd *cobra.Command, args []string) error {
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
		if e := refuseInAgentProcess("change the primary profile"); e != nil {
			return e
		}
		u, e := identity.LoadUserConfig()
		if e != nil {
			return e
		}
		profile, ok := u.Profiles[selected]
		if !ok {
			return fmt.Errorf("profile %q not found", selected)
		}
		if profile.PrincipalType == "" {
			if cfg, err := store.Open(profile.ProjectRoot).Config(); err == nil && cfg.ProjectID == profile.ProjectID && cfg.Owner == profile.Actor {
				profile.PrincipalType = identity.PrincipalTypeHuman
				u.Profiles[selected] = profile
			}
		}
		switch profile.PrincipalType {
		case identity.PrincipalTypeHuman:
		case identity.PrincipalTypeAgent:
			return fmt.Errorf("refusing to make %q the primary profile: it is an agent, and only a human can be the primary profile", selected)
		default:
			return fmt.Errorf("cannot confirm %q is a human principal yet; run `outbuild profile current` inside project %s once, then retry", selected, profile.ProjectID)
		}
		if e = identity.UpdateUserConfig(func(fresh *identity.UserConfig) error {
			cfg, err := store.Open(profile.ProjectRoot).Config()
			if err != nil || cfg.ProjectID != profile.ProjectID || cfg.Owner != profile.Actor {
				return fmt.Errorf("only the project owner can be primary")
			}
			if current, ok := fresh.Profiles[selected]; !ok || current.Actor != profile.Actor || current.ProjectID != profile.ProjectID {
				return fmt.Errorf("profile %q not found", selected)
			}
			fresh.Profiles[selected] = profile
			fresh.ActiveProfile = selected
			return nil
		}); e != nil {
			return e
		}
		result := map[string]any{"active": selected}
		return c.emitDocument("profile.use", result, cliui.Document{
			Title: "Primary profile selected", Status: cliui.StatusSuccess,
			Fields: []cliui.Field{{Label: "Profile", Value: selected}, {Label: "Actor", Value: profile.Actor}},
		})
	}}
	use.Flags().StringVar(&name, "name", "", "profile name")

	var relocateProjectID, relocatePath string
	relocate := &cobra.Command{
		Use:   "relocate",
		Args:  cobra.NoArgs,
		Short: "Update the saved directory path for a registered project's local profiles",
		RunE: func(cmd *cobra.Command, args []string) error {
			if err := refuseInAgentProcess("relocate local profiles"); err != nil {
				return err
			}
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
			var moved []identity.Profile
			if err := identity.UpdateUserConfig(func(u *identity.UserConfig) error {
				*u, moved = u.RelocateProject(projectID, resolved)
				if len(moved) == 0 {
					return fmt.Errorf("no local profiles found for project %s", projectID)
				}
				return nil
			}); err != nil {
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
			if err := refuseInAgentProcess("remove local profiles"); err != nil {
				return err
			}
			projectID := strings.TrimSpace(removeProjectID)
			if projectID == "" {
				return errors.New("--project-id is required")
			}
			u, err := identity.LoadUserConfig()
			if err != nil {
				return err
			}
			_, removed := u.RemoveProfilesForProject(projectID)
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
				actors[identity.PendingElevatedActor(p.Actor)] = struct{}{}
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
				actors[identity.AuthorityAccessActor] = struct{}{}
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
			if err := identity.UpdateUserConfig(func(u *identity.UserConfig) error {
				*u, _ = u.RemoveProfilesForProject(projectID)
				return nil
			}); err != nil {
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

	root.AddCommand(current, list, use, relocate, removeProject, c.profileOwnerCmd())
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

// refuseInAgentProcess guards the commands that change the user's local
// profile index (RFC 0051). Those are the human's to run: an agent process,
// launch-bound or carrying an agent marker, is refused before any side effect.
func refuseInAgentProcess(action string) error {
	binding, err := identity.LaunchBindingFromEnvironment()
	if err != nil {
		return err
	}
	if binding.Bound() {
		return fmt.Errorf("refusing to %s: this process is launch-bound to %q, and only a human terminal may change local profiles", action, binding.Actor)
	}
	if marker := identity.AgentMarker(); marker != "" {
		return fmt.Errorf("refusing to %s from an agent process (%s); only a human terminal may change local profiles", action, marker)
	}
	return nil
}
