package app

import (
	"bytes"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

func ownerTestRun(t *testing.T, args ...string) (string, error) {
	t.Helper()
	var out, diagnostics bytes.Buffer
	err := Run(args, &out, &diagnostics)
	return out.String(), err
}

func isolateUserConfig(t *testing.T) {
	t.Helper()
	root := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(root, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(root, "credentials"))
}

func TestDefaultOwnerRoundTrip(t *testing.T) {
	isolateUserConfig(t)
	if out, err := ownerTestRun(t, "profile", "owner", "show", "--json"); err != nil || !strings.Contains(out, `"default_owner":null`) {
		t.Fatalf("nothing should be set yet: %v %s", err, out)
	}
	if out, err := ownerTestRun(t, "profile", "owner", "set", "--id", " alex ", "--display-name", "Alex Morgan", "--json"); err != nil || !strings.Contains(out, `"default_owner":{"id":"alex","display_name":"Alex Morgan"}`) {
		t.Fatalf("set: %v %s", err, out)
	}
	// A later change to the profile index keeps it.
	if err := identity.UpdateUserConfig(func(u *identity.UserConfig) error { u.UpdateChannel = "beta"; return nil }); err != nil {
		t.Fatal(err)
	}
	if out, err := ownerTestRun(t, "profile", "owner", "show", "--json"); err != nil || !strings.Contains(out, `"id":"alex"`) {
		t.Fatalf("show: %v %s", err, out)
	}
	if _, err := ownerTestRun(t, "profile", "owner", "clear", "--json"); err != nil {
		t.Fatal(err)
	}
	config, err := identity.LoadUserConfig()
	if err != nil || config.DefaultOwner != nil {
		t.Fatalf("clear left %+v (%v)", config.DefaultOwner, err)
	}
}

func TestDefaultOwnerRefusesBadNames(t *testing.T) {
	isolateUserConfig(t)
	for _, id := range []string{"", "two words", "a:b", "../up", "__personal_authority__", "-x", strings.Repeat("a", 65), "a\nb"} {
		if _, err := ownerTestRun(t, "profile", "owner", "set", "--id="+id, "--json"); err == nil {
			t.Errorf("accepted owner ID %q", id)
		}
	}
	if _, err := ownerTestRun(t, "profile", "owner", "set", "--id", "alex", "--display-name", "bad\nname", "--json"); err == nil {
		t.Error("accepted a display name with a line break")
	}
}

func TestDefaultOwnerRefusesAgentProcesses(t *testing.T) {
	isolateUserConfig(t)
	t.Setenv(identity.AgentMarkerVariables()[0], "1")
	for _, args := range [][]string{{"profile", "owner", "set", "--id", "alex", "--json"}, {"profile", "owner", "clear", "--json"}} {
		if _, err := ownerTestRun(t, args...); err == nil || !strings.Contains(err.Error(), "agent process") {
			t.Errorf("%v: want a refusal, got %v", args, err)
		}
	}
}

func TestInitUsesTheDefaultOwner(t *testing.T) {
	isolateUserConfig(t)
	if _, err := ownerTestRun(t, "init", "--project", t.TempDir(), "--non-interactive", "--json"); err == nil {
		t.Fatal("init without an owner or a default should fail")
	}
	if _, err := ownerTestRun(t, "profile", "owner", "set", "--id", "alex", "--display-name", "Alex Morgan"); err != nil {
		t.Fatal(err)
	}
	for _, test := range []struct {
		flags       []string
		owner, name string
	}{
		{nil, "alex", "Alex Morgan"},
		{[]string{"--owner", "alex"}, "alex", "Alex Morgan"},
		{[]string{"--owner", "sam"}, "sam", "sam"},
	} {
		project := t.TempDir()
		cleanupProjectDaemon(t, project)
		args := append([]string{"init", "--project", project, "--non-interactive", "--json"}, test.flags...)
		if out, err := ownerTestRun(t, args...); err != nil {
			t.Fatalf("%v: %v %s", args, err, out)
		}
		config, err := store.Open(project).Config()
		if err != nil || config.Owner != test.owner {
			t.Errorf("%v: owner %q (%v), want %q", test.flags, config.Owner, err, test.owner)
		}
		out, err := ownerTestRun(t, "--project", project, "agent", "show", "--id", test.owner, "--json")
		if err != nil || !strings.Contains(out, `"display_name":"`+test.name+`"`) {
			t.Errorf("%v: want display name %q, got %v %s", test.flags, test.name, err, out)
		}
	}
}
