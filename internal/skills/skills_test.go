package skills

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestEmbeddedSkillsFollowTheFormat(t *testing.T) {
	all, err := All()
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"outbuild-core-workflow", "outbuild-onboarding", "outbuild-release", "outbuild-review", "outbuild-task-handoff"}
	if len(all) != len(want) {
		t.Fatalf("got %d skills, want %v", len(all), want)
	}
	for i, skill := range all {
		if skill.Name != want[i] {
			t.Fatalf("skill %d = %s, want %s", i, skill.Name, want[i])
		}
		if lines := strings.Count(skill.Content, "\n"); lines > 160 {
			t.Errorf("%s is %d lines; keep a SKILL.md short", skill.Name, lines)
		}
	}
}

func TestParseRejectsBrokenFrontmatter(t *testing.T) {
	for name, content := range map[string]string{
		"no frontmatter":   "# hi\n",
		"unclosed":         "---\nname: a\n",
		"bad name":         "---\nname: Bad_Name\ndescription: d\nmetadata:\n  managed-by: outbuild\n  version: \"1\"\n---\n",
		"no description":   "---\nname: a\nmetadata:\n  managed-by: outbuild\n  version: \"1\"\n---\n",
		"no version":       "---\nname: a\ndescription: d\nmetadata:\n  managed-by: outbuild\n---\n",
		"not managed":      "---\nname: a\ndescription: d\nmetadata:\n  version: \"1\"\n---\n",
		"double hyphen":    "---\nname: a--b\ndescription: d\nmetadata:\n  managed-by: outbuild\n  version: \"1\"\n---\n",
		"long name":        "---\nname: " + strings.Repeat("a", 65) + "\ndescription: d\nmetadata:\n  managed-by: outbuild\n  version: \"1\"\n---\n",
		"long description": "---\nname: a\ndescription: " + strings.Repeat("d", 1025) + "\nmetadata:\n  managed-by: outbuild\n  version: \"1\"\n---\n",
	} {
		if _, err := Parse(content); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestInstallWritesBothFoldersAndKeepsUserSkills(t *testing.T) {
	root := t.TempDir()
	all, _ := All()

	// A skill the user wrote under an OutBuild name is never replaced.
	userSkill := filepath.Join(root, ".claude", "skills", "outbuild-review", "SKILL.md")
	if err := os.MkdirAll(filepath.Dir(userSkill), 0o755); err != nil {
		t.Fatal(err)
	}
	userContent := "---\nname: outbuild-review\ndescription: \"mine, see managed-by: outbuild in the docs\"\n---\nmine\n"
	if err := os.WriteFile(userSkill, []byte(userContent), 0o644); err != nil {
		t.Fatal(err)
	}

	changes, err := Install(root, true)
	if err != nil {
		t.Fatal(err)
	}
	if !Drifted(changes) {
		t.Fatal("check on an empty project must report drift")
	}
	if _, err = os.Stat(filepath.Join(root, ".agents")); err == nil {
		t.Fatal("check must not write")
	}

	changes, err = Install(root, false)
	if err != nil {
		t.Fatal(err)
	}
	created, skipped := 0, 0
	for _, change := range changes {
		switch change.Action {
		case "created":
			created++
		case "skipped":
			skipped++
		}
	}
	if created != 2*len(all)-1 || skipped != 1 {
		t.Fatalf("created %d and skipped %d, want %d and 1: %+v", created, skipped, 2*len(all)-1, changes)
	}
	for _, dir := range Dirs {
		for _, skill := range all {
			if skill.Name == "outbuild-review" && strings.HasPrefix(dir, ".claude") {
				continue
			}
			got, err := os.ReadFile(filepath.Join(root, dir, skill.Name, "SKILL.md"))
			if err != nil || string(got) != skill.Content {
				t.Fatalf("%s/%s not installed: %v", dir, skill.Name, err)
			}
		}
	}
	if got, _ := os.ReadFile(userSkill); string(got) != userContent {
		t.Fatal("install replaced a skill OutBuild did not write")
	}

	// A second install changes nothing; check then reports no drift.
	if changes, err = Install(root, false); err != nil || Drifted(changes) {
		t.Fatalf("second install is not idempotent: %+v %v", changes, err)
	}

	// An outdated managed copy is updated.
	stale := filepath.Join(root, ".agents", "skills", "outbuild-onboarding", "SKILL.md")
	if err = os.WriteFile(stale, []byte(strings.Replace(all[1].Content, "Joining", "Old", 1)), 0o644); err != nil {
		t.Fatal(err)
	}
	if changes, _ = Install(root, true); !Drifted(changes) {
		t.Fatal("check must report an outdated managed copy")
	}
	if changes, err = Install(root, false); err != nil || len(changes) != 2 || changes[0].Action != "updated" {
		t.Fatalf("expected one update plus the skipped user skill, got %+v %v", changes, err)
	}
}

func TestInstallSkipsAFileWhereAFolderGoes(t *testing.T) {
	root := t.TempDir()
	agents := filepath.Join(root, ".agents")
	if err := os.WriteFile(agents, []byte("another tool's file"), 0o600); err != nil {
		t.Fatal(err)
	}
	changes, err := Install(root, false)
	if err != nil {
		t.Fatalf("install must skip, not fail: %v", err)
	}
	if changes[0].Path != agents || changes[0].Action != "skipped" {
		t.Fatalf("expected .agents to be skipped first, got %+v", changes[0])
	}
	if got, _ := os.ReadFile(agents); string(got) != "another tool's file" {
		t.Fatal("install changed the file")
	}
	if _, err = os.Stat(filepath.Join(root, ".claude", "skills", "outbuild-review", "SKILL.md")); err != nil {
		t.Fatalf(".claude/skills must still be installed: %v", err)
	}
	if changes, _ = Install(root, true); Drifted(changes) {
		t.Fatalf("a skipped folder is not drift: %+v", changes)
	}
}

func TestInstallCannotFollowSkillDirectoryOutsideProject(t *testing.T) {
	root, outside := t.TempDir(), t.TempDir()
	dir := filepath.Join(root, ".agents", "skills")
	if err := os.MkdirAll(filepath.Dir(dir), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, dir); err != nil {
		t.Skipf("symbolic links unavailable: %v", err)
	}
	if _, err := Install(root, false); err == nil {
		t.Fatal("install accepted a skills directory outside the project")
	}
	entries, err := os.ReadDir(outside)
	if err != nil || len(entries) != 0 {
		t.Fatalf("install changed the directory outside the project: %v, %v", entries, err)
	}
}
