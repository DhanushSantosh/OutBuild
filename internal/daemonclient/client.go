package daemonclient

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

const maxResponseBytes = 8 * 1024 * 1024

type Client struct {
	http *http.Client
}

type Health struct {
	Status               string `json:"status"`
	RuntimeMode          string `json:"runtime_mode"`
	ProjectID            string `json:"project_id"`
	ProjectRoot          string `json:"project_root,omitempty"`
	ProtocolVersion      int    `json:"protocol_version"`
	ProductVersion       string `json:"product_version"`
	BuildID              string `json:"build_id"`
	ProjectFormatVersion int    `json:"project_format_version"`
	CacheSchemaVersion   int    `json:"cache_schema_version"`
	DraftSchemaVersion   int    `json:"draft_schema_version"`
}

func New(endpoint string, timeout time.Duration) (*Client, error) {
	if endpoint == "" {
		return nil, errors.New("daemon endpoint is required")
	}
	transport := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return dialLocal(ctx, endpoint)
		},
		MaxIdleConns: 32, MaxIdleConnsPerHost: 32, IdleConnTimeout: time.Minute,
	}
	return NewWithTransport(endpoint, timeout, transport)
}

// NewWithTransport builds a Client that issues requests through the given
// transport instead of dialing a real Unix domain socket (or Windows named
// pipe) via New. This is the seam an in-process caller uses to supply a
// hand-rolled http.RoundTripper -- one whose RoundTrip method calls an
// http.Handler directly with no real networking involved, such as a WASM
// build talking to an in-process daemon.
func NewWithTransport(endpoint string, timeout time.Duration, transport http.RoundTripper) (*Client, error) {
	if endpoint == "" {
		return nil, errors.New("daemon endpoint is required")
	}
	if timeout <= 0 {
		timeout = controlplane.DefaultRequestTimeout
	}
	return &Client{http: &http.Client{Transport: transport, Timeout: timeout}}, nil
}

func (c *Client) State(ctx context.Context, projectID string) (model.State, controlplane.ResultMetadata, error) {
	return c.StateSelection(ctx, projectID, nil, "")
}

func (c *Client) StateSelection(ctx context.Context, projectID string, kinds []string, id string) (model.State, controlplane.ResultMetadata, error) {
	var response struct {
		State    model.State                 `json:"state"`
		Metadata controlplane.ResultMetadata `json:"metadata"`
	}
	path := fmt.Sprintf("/v1/projects/%s/state", url.PathEscape(projectID))
	if len(kinds) > 0 {
		query := url.Values{"kind": kinds}
		if id != "" {
			query.Set("id", id)
		}
		path += "?" + query.Encode()
	}
	err := c.do(ctx, http.MethodGet, path, nil, &response)
	return response.State, response.Metadata, err
}

// View reads one bounded page of a list view from the daemon.
func (c *Client) View(ctx context.Context, projectID string, request model.ViewRequest) (model.ViewPage, controlplane.ResultMetadata, error) {
	var response struct {
		Page     model.ViewPage              `json:"page"`
		Metadata controlplane.ResultMetadata `json:"metadata"`
	}
	query := url.Values{}
	for key, value := range map[string]string{"actor": request.Actor, "cursor": request.Cursor, "from": request.From, "owner": request.Owner} {
		if value != "" {
			query.Set(key, value)
		}
	}
	if request.Limit != 0 {
		query.Set("limit", strconv.Itoa(request.Limit))
	}
	if request.Unread {
		query.Set("unread", "true")
	}
	for _, status := range request.Status {
		query.Add("status", status)
	}
	path := fmt.Sprintf("/v1/projects/%s/views/%s", url.PathEscape(projectID), url.PathEscape(request.View))
	if len(query) > 0 {
		path += "?" + query.Encode()
	}
	err := c.do(ctx, http.MethodGet, path, nil, &response)
	return response.Page, response.Metadata, err
}

func (c *Client) Command(ctx context.Context, command controlplane.Command) (controlplane.Event, controlplane.ResultMetadata, error) {
	var response struct {
		Event    controlplane.Event          `json:"event"`
		Metadata controlplane.ResultMetadata `json:"metadata"`
	}
	err := c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/commands", url.PathEscape(command.ProjectID)), command, &response)
	return response.Event, response.Metadata, err
}

func (c *Client) Events(ctx context.Context, projectID string, page controlplane.PageRequest) (controlplane.EventPage, error) {
	query := url.Values{}
	if page.Cursor != "" {
		query.Set("cursor", page.Cursor)
	}
	if page.Limit != 0 {
		query.Set("limit", strconv.Itoa(page.Limit))
	}
	path := fmt.Sprintf("/v1/projects/%s/events", url.PathEscape(projectID))
	if encoded := query.Encode(); encoded != "" {
		path += "?" + encoded
	}
	var response controlplane.EventPage
	err := c.do(ctx, http.MethodGet, path, nil, &response)
	return response, err
}

func (c *Client) Verify(ctx context.Context, projectID string, from, to uint64) error {
	return c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/verify", url.PathEscape(projectID)),
		map[string]uint64{"from": from, "to": to}, &map[string]any{})
}

func (c *Client) Healthy(ctx context.Context) error {
	_, err := c.Health(ctx)
	return err
}

func (c *Client) Health(ctx context.Context) (Health, error) {
	var health Health
	err := c.do(ctx, http.MethodGet, "/health/live", nil, &health)
	return health, err
}

func (c *Client) Shutdown(ctx context.Context) error {
	return c.do(ctx, http.MethodPost, "/v1/admin/shutdown", map[string]any{}, &map[string]any{})
}

func (c *Client) Sync(ctx context.Context, projectID string) (controlplane.ResultMetadata, error) {
	var response struct {
		Metadata controlplane.ResultMetadata `json:"metadata"`
	}
	err := c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/sync", url.PathEscape(projectID)),
		map[string]any{}, &response)
	return response.Metadata, err
}

func (c *Client) SaveDraft(ctx context.Context, draft controlplane.Draft) error {
	return c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/drafts", url.PathEscape(draft.ProjectID)),
		draft, &map[string]any{})
}

func (c *Client) Drafts(ctx context.Context, projectID string, limit int) ([]controlplane.Draft, error) {
	var response struct {
		Drafts []controlplane.Draft `json:"drafts"`
	}
	path := fmt.Sprintf("/v1/projects/%s/drafts?limit=%d", url.PathEscape(projectID), limit)
	err := c.do(ctx, http.MethodGet, path, nil, &response)
	return response.Drafts, err
}

func (c *Client) DeleteDraft(ctx context.Context, projectID, draftID string) error {
	return c.do(ctx, http.MethodDelete, fmt.Sprintf("/v1/projects/%s/drafts/%s",
		url.PathEscape(projectID), url.PathEscape(draftID)), nil, &map[string]any{})
}

func (c *Client) do(ctx context.Context, method, path string, requestBody, responseBody any) error {
	var body io.Reader
	if requestBody != nil {
		raw, err := json.Marshal(requestBody)
		if err != nil {
			return err
		}
		body = bytes.NewReader(raw)
	}
	request, err := http.NewRequestWithContext(ctx, method, "http://daemon"+path, body)
	if err != nil {
		return err
	}
	if requestBody != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	response, err := c.http.Do(request)
	if err != nil {
		return &controlplane.Error{Code: controlplane.CodeOffline, Message: "local daemon is unavailable: " + err.Error()}
	}
	defer response.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(response.Body, maxResponseBytes+1))
	if err != nil {
		return err
	}
	if len(raw) > maxResponseBytes {
		return &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "daemon response exceeds the configured limit"}
	}
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		var failure struct {
			Error struct {
				Code         controlplane.ErrorCode `json:"code"`
				Message      string                 `json:"message"`
				RetryAfterMS int64                  `json:"retry_after_ms"`
			} `json:"error"`
		}
		if json.Unmarshal(raw, &failure) == nil && failure.Error.Code != "" {
			return &controlplane.Error{
				Code: failure.Error.Code, Message: failure.Error.Message,
				RetryAfter: time.Duration(failure.Error.RetryAfterMS) * time.Millisecond,
			}
		}
		return &controlplane.Error{Code: controlplane.CodeUnavailable, Message: response.Status}
	}
	if responseBody == nil {
		return nil
	}
	return json.Unmarshal(raw, responseBody)
}

// SessionStatus reports whether a person's signing session is unlocked.
type SessionStatus struct {
	Actor    string    `json:"actor"`
	Unlocked bool      `json:"unlocked"`
	Expires  time.Time `json:"expires,omitempty"`
}

// UnlockSession hands a person's primary key to the daemon for ttl.
func (c *Client) UnlockSession(ctx context.Context, projectID, actor, privateKey string, ttl time.Duration) (SessionStatus, error) {
	var status SessionStatus
	request := map[string]any{"actor": actor, "private_key": privateKey, "ttl_seconds": int64(ttl / time.Second)}
	err := c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/session/unlock", url.PathEscape(projectID)), request, &status)
	return status, err
}

// LockSession wipes a person's key from the daemon.
func (c *Client) LockSession(ctx context.Context, projectID, actor string) error {
	return c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/session/lock", url.PathEscape(projectID)), map[string]string{"actor": actor}, nil)
}

// Session reports a person's signing session.
func (c *Client) Session(ctx context.Context, projectID, actor string) (SessionStatus, error) {
	var status SessionStatus
	path := fmt.Sprintf("/v1/projects/%s/session?actor=%s", url.PathEscape(projectID), url.QueryEscape(actor))
	err := c.do(ctx, http.MethodGet, path, nil, &status)
	return status, err
}

// SignWithSession asks the daemon to sign command with an unlocked key. A
// CodeLocked error means no session is open for the command's actor.
func (c *Client) SignWithSession(ctx context.Context, command controlplane.Command) (string, error) {
	var response struct {
		Signature string `json:"signature"`
	}
	err := c.do(ctx, http.MethodPost, fmt.Sprintf("/v1/projects/%s/session/sign", url.PathEscape(command.ProjectID)), command, &response)
	return response.Signature, err
}
