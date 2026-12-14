package daemon

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/personalauthority"
)

func sessionDaemon(t *testing.T) (*Daemon, *controlplane.Signer, *controlplane.Signer) {
	t.Helper()
	authority, err := personalauthority.Open(filepath.Join(t.TempDir(), "authority.db"), mustSigner(t))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { authority.Close() })
	if err = authority.CreateProject(context.Background(), "project", "owner"); err != nil {
		t.Fatal(err)
	}
	instance, err := NewPersonal(authority)
	if err != nil {
		t.Fatal(err)
	}
	instance.SetIdentity("personal", "project")
	owner, agent := mustSigner(t), mustSigner(t)
	requestCommand(t, instance.Handler(), signedCommand(t, owner, "project", "owner", "agent.register", "owner",
		model.AgentRegistered{PublicKey: owner.PublicKey(), PrincipalType: model.PrincipalHuman, DisplayName: "Owner"}, "register-owner"))
	requestCommand(t, instance.Handler(), signedCommand(t, owner, "project", "owner", "agent.activate", "owner",
		model.AgentActivated{Role: model.RoleOwner, Capabilities: []string{"*"}, Scopes: []string{"*"}}, "activate-owner"))
	requestCommand(t, instance.Handler(), signedCommand(t, agent, "project", "claude-agent", "agent.register", "claude-agent",
		model.AgentRegistered{PublicKey: agent.PublicKey(), PrincipalType: model.PrincipalAgent, DisplayName: "Agent"}, "register-agent"))
	return instance, owner, agent
}

func sessionRequest(t *testing.T, handler http.Handler, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	raw, _ := json.Marshal(body)
	request := httptest.NewRequest(method, path, bytes.NewReader(raw))
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	return recorder
}

func errorCode(t *testing.T, recorder *httptest.ResponseRecorder) controlplane.ErrorCode {
	t.Helper()
	var failure struct {
		Error struct {
			Code controlplane.ErrorCode `json:"code"`
		} `json:"error"`
	}
	_ = json.Unmarshal(recorder.Body.Bytes(), &failure)
	return failure.Error.Code
}

func TestSigningSessionUnlocksOnlyAPersonsRecordedKey(t *testing.T) {
	instance, owner, agent := sessionDaemon(t)
	handler := instance.Handler()
	unlock := "/v1/projects/project/session/unlock"
	for name, request := range map[string]unlockRequest{
		"agent":     {Actor: "claude-agent", PrivateKey: agent.PrivateKey()},
		"wrong key": {Actor: "owner", PrivateKey: agent.PrivateKey()},
		"unknown":   {Actor: "nobody", PrivateKey: owner.PrivateKey()},
		"not a key": {Actor: "owner", PrivateKey: "c2hvcnQ="},
	} {
		if recorder := sessionRequest(t, handler, http.MethodPost, unlock, request); recorder.Code == http.StatusOK {
			t.Fatalf("%s: unlock accepted", name)
		}
	}
	if recorder := sessionRequest(t, handler, http.MethodPost, "/v1/projects/other/session/unlock",
		unlockRequest{Actor: "owner", PrivateKey: owner.PrivateKey()}); recorder.Code == http.StatusOK {
		t.Fatal("another project's path accepted the unlock")
	}

	command := controlplane.Command{ProjectID: "project", Actor: "owner", Type: "task.create", EntityID: "t",
		Payload: json.RawMessage(`{}`), IdempotencyKey: "k", IssuedAt: time.Now().UTC()}
	sign := "/v1/projects/project/session/sign"
	if recorder := sessionRequest(t, handler, http.MethodPost, sign, command); errorCode(t, recorder) != controlplane.CodeLocked {
		t.Fatalf("sign before unlock: %d %s", recorder.Code, recorder.Body)
	}
	if recorder := sessionRequest(t, handler, http.MethodPost, unlock,
		unlockRequest{Actor: "owner", PrivateKey: owner.PrivateKey(), TTLSeconds: 60}); recorder.Code != http.StatusOK {
		t.Fatalf("unlock: %d %s", recorder.Code, recorder.Body)
	}
	recorder := sessionRequest(t, handler, http.MethodPost, sign, command)
	var signed struct {
		Signature string `json:"signature"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &signed); err != nil || recorder.Code != http.StatusOK {
		t.Fatalf("sign: %d %s", recorder.Code, recorder.Body)
	}
	command.Signature = signed.Signature
	if !command.Verify(owner.PublicKey()) {
		t.Fatal("session signature does not verify with the owner's key")
	}
	other := command
	other.Actor = "claude-agent"
	if recorder := sessionRequest(t, handler, http.MethodPost, sign, other); errorCode(t, recorder) != controlplane.CodeLocked {
		t.Fatal("the owner's session signed for another actor")
	}

	sessionRequest(t, handler, http.MethodPost, "/v1/projects/project/session/lock", map[string]string{"actor": "owner"})
	if recorder := sessionRequest(t, handler, http.MethodPost, sign, command); errorCode(t, recorder) != controlplane.CodeLocked {
		t.Fatal("sign after lock succeeded")
	}
}

func TestSigningSessionExpiresAndWipesTheKey(t *testing.T) {
	var sessions signingSessions
	now := time.Now()
	sessions.now = func() time.Time { return now }
	raw, err := base64.StdEncoding.DecodeString(mustSigner(t).PrivateKey())
	if err != nil {
		t.Fatal(err)
	}
	private := ed25519.PrivateKey(raw)
	sessions.put("owner", private, time.Minute)
	if _, ok := sessions.get("owner"); !ok {
		t.Fatal("fresh session missing")
	}
	now = now.Add(time.Minute)
	if _, ok := sessions.get("owner"); ok {
		t.Fatal("expired session still signs")
	}
	for _, b := range private {
		if b != 0 {
			t.Fatal("expired key was not wiped")
		}
	}
}
