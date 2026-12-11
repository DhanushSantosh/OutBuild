// Package skills holds OutBuild's agent skills (RFC 0053) and installs them
// into a project.
//
// Each skill is a folder with a SKILL.md in the Agent Skills format: YAML
// frontmatter with a name and a description, then Markdown instructions. The
// skills are embedded in the binary, so a project's copies always match the
// OutBuild version that installed them. Install writes every skill into
// both folders the supported agents read:
//   - `.agents/skills/<name>/`, read by Codex and OpenCode;
//   - `.claude/skills/<name>/`, read by Claude Code, and by OpenCode.
package skills

import (
	"bytes"
	"crypto/rand"
	"embed"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"

	"go.yaml.in/yaml/v3"
)

//go:embed data
var data embed.FS

// ManagedBy marks a skill folder that Install created and may replace.
// Skills without it are the user's own and are never touched.
const ManagedBy = "outbuild"

// Dirs are the project folders Install writes, relative to the project root.
var Dirs = []string{filepath.Join(".agents", "skills"), filepath.Join(".claude", "skills")}

// Skill is one embedded skill.
type Skill struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Version     string `json:"version"`
	// Content is the whole SKILL.md, frontmatter included.
	Content string `json:"-"`
}

var namePattern = regexp.MustCompile(`^[a-z0-9]+(-[a-z0-9]+)*$`)

// All returns every embedded skill, sorted by name.
func All() ([]Skill, error) {
	entries, err := fs.ReadDir(data, "data")
	if err != nil {
		return nil, err
	}
	var all []Skill
	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		raw, err := fs.ReadFile(data, "data/"+entry.Name()+"/SKILL.md")
		if err != nil {
			return nil, err
		}
		skill, err := Parse(string(raw))
		if err != nil {
			return nil, fmt.Errorf("skill %s: %w", entry.Name(), err)
		}
		if skill.Name != entry.Name() {
			return nil, fmt.Errorf("skill %s: name %q must match its folder", entry.Name(), skill.Name)
		}
		all = append(all, skill)
	}
	sort.Slice(all, func(i, j int) bool { return all[i].Name < all[j].Name })
	return all, nil
}

// Get returns the embedded skill called name.
func Get(name string) (Skill, error) {
	all, err := All()
	if err != nil {
		return Skill{}, err
	}
	for _, skill := range all {
		if skill.Name == name {
			return skill, nil
		}
	}
	names := make([]string, len(all))
	for i, skill := range all {
		names[i] = skill.Name
	}
	return Skill{}, fmt.Errorf("unknown skill %q; available: %s", name, strings.Join(names, ", "))
}

// Parse reads a SKILL.md and checks the Agent Skills format rules: a name
// of at most 64 lowercase letters, digits and single hyphens, and a
// description of at most 1,024 characters.
func Parse(content string) (Skill, error) {
	front, err := readFrontmatter(content)
	if err != nil {
		return Skill{}, err
	}
	skill := Skill{Name: front.Name, Description: front.Description, Version: front.Metadata.Version, Content: content}
	switch {
	case len(skill.Name) == 0 || len(skill.Name) > 64 || !namePattern.MatchString(skill.Name):
		return Skill{}, fmt.Errorf("name %q must be 1-64 lowercase letters, digits and single hyphens", skill.Name)
	case skill.Description == "" || len(skill.Description) > 1024:
		return Skill{}, errors.New("description must be 1-1,024 characters")
	case skill.Version == "":
		return Skill{}, errors.New("metadata.version is required")
	case front.Metadata.ManagedBy != ManagedBy:
		return Skill{}, errors.New("metadata.managed-by must be " + ManagedBy)
	}
	return skill, nil
}

// Change is one skill file that Install wrote, or found out of date with
// check set.
type Change struct {
	Path   string `json:"path"`
	Action string `json:"action"` // created, updated, skipped (not OutBuild's to change)
}

// Install writes every skill into Dirs under root. Up-to-date copies are
// left alone. A folder holding a SKILL.md that OutBuild didn't write is
// reported as skipped and left alone. With check, nothing is written and
// the result lists what would change.
func Install(root string, check bool) ([]Change, error) {
	project, err := os.OpenRoot(root)
	if err != nil {
		return nil, err
	}
	defer project.Close()
	all, err := All()
	if err != nil {
		return nil, err
	}
	var changes []Change
	for _, dir := range Dirs {
		// A file at .agents or .claude belongs to something else (.agents
		// was also OutBuild's own bootstrap file before RFC 0031). Leave it
		// and skip that folder.
		top, _ := filepath.Split(dir)
		top = filepath.Clean(top)
		if info, err := project.Lstat(top); err == nil && !info.IsDir() {
			changes = append(changes, Change{Path: filepath.Join(root, top), Action: "skipped"})
			continue
		}
		for _, skill := range all {
			path := filepath.Join(dir, skill.Name, "SKILL.md")
			display := filepath.Join(root, path)
			current, readErr := project.ReadFile(path)
			action := "created"
			switch {
			case readErr == nil && bytes.Equal(current, []byte(skill.Content)):
				continue
			case readErr == nil && !managed(current):
				changes = append(changes, Change{Path: display, Action: "skipped"})
				continue
			case readErr == nil:
				action = "updated"
			case !errors.Is(readErr, fs.ErrNotExist):
				return changes, readErr
			}
			changes = append(changes, Change{Path: display, Action: action})
			if check {
				continue
			}
			if err = project.MkdirAll(filepath.Dir(path), 0o755); err != nil {
				return changes, err
			}
			if err = writeFileAtomic(project, path, skill.Content); err != nil {
				return changes, err
			}
		}
	}
	return changes, nil
}

// Drifted reports whether changes hold anything Install would write.
func Drifted(changes []Change) bool {
	for _, change := range changes {
		if change.Action != "skipped" {
			return true
		}
	}
	return false
}

type frontmatter struct {
	Name        string
	Description string
	Metadata    struct {
		Version   string
		ManagedBy string `yaml:"managed-by"`
	}
}

func readFrontmatter(content string) (frontmatter, error) {
	content = strings.ReplaceAll(content, "\r\n", "\n")
	rest, ok := strings.CutPrefix(content, "---\n")
	if !ok {
		return frontmatter{}, errors.New("SKILL.md must start with YAML frontmatter")
	}
	raw, _, ok := strings.Cut(rest, "\n---\n")
	if !ok {
		return frontmatter{}, errors.New("SKILL.md frontmatter is not closed")
	}
	var front frontmatter
	if err := yaml.Unmarshal([]byte(raw), &front); err != nil {
		return frontmatter{}, fmt.Errorf("read SKILL.md frontmatter: %w", err)
	}
	return front, nil
}

func managed(content []byte) bool {
	front, err := readFrontmatter(string(content))
	return err == nil && front.Metadata.ManagedBy == ManagedBy
}

func writeFileAtomic(project *os.Root, path, content string) error {
	tempPath := filepath.Join(filepath.Dir(path), ".SKILL.md."+rand.Text()+".tmp")
	temp, err := project.OpenFile(tempPath, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return err
	}
	defer project.Remove(tempPath)
	_, writeErr := temp.WriteString(content)
	if err = errors.Join(writeErr, temp.Close()); err != nil {
		return err
	}
	return project.Rename(tempPath, path)
}

// mcpTool matches a backticked MCP tool name in a skill: lowercase words
// joined by underscores, or one of the single-word tools.
var mcpTool = regexp.MustCompile("`([a-z]+(?:_[a-z]+)+|identity|attention|status|verify|history|workspace)`")

// MCPTools returns the MCP tool names a skill's text shows, in order of
// first appearance.
func MCPTools(content string) []string {
	var names []string
	seen := map[string]bool{}
	for _, match := range mcpTool.FindAllStringSubmatch(content, -1) {
		if !seen[match[1]] {
			seen[match[1]] = true
			names = append(names, match[1])
		}
	}
	return names
}

// commandLine matches an outbuild command a skill shows in backticks.
var commandLine = regexp.MustCompile("`(outbuild [^`]+)`")

// Commands returns every `outbuild ...` command line a skill shows, with
// the binary name removed.
func Commands(content string) []string {
	var commands []string
	for _, match := range commandLine.FindAllStringSubmatch(content, -1) {
		commands = append(commands, strings.TrimPrefix(match[1], "outbuild "))
	}
	// Fenced shell blocks hold commands too.
	for _, line := range strings.Split(content, "\n") {
		if trimmed := strings.TrimSpace(line); strings.HasPrefix(trimmed, "outbuild ") {
			commands = append(commands, strings.TrimPrefix(trimmed, "outbuild "))
		}
	}
	return commands
}
