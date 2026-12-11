package remote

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
	"strings"
	"sync"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
)

const maxResponseBytes = 8 * 1024 * 1024

const responseTooLarge = "authority response exceeds the configured limit"

// IsResponseTooLarge reports whether err is a response over the client's
// size limit, which a smaller page can avoid.
func IsResponseTooLarge(err error) bool {
	var failure *controlplane.Error
	return errors.As(err, &failure) && failure.Message == responseTooLarge
}

type Client struct {
	baseURL string
	http    *http.Client
	token   string
	// access is set when the client authenticates with join grants rather
	// than the shared authority token (R1 L8).
	access *grantAccess
}

// grantAccess is the join grant access a checkout stored for one project.
// The client keeps using the grant that last worked. When the authority
// refuses it, for example because its agent was suspended, the client
// re-reads the store, which may hold a grant another agent added since,
// and tries each grant it has not tried for that request.
type grantAccess struct {
	project string
	store   identity.Store
	mu      sync.Mutex
	current identity.AuthorityGrant
}

// ForProject returns a client for projectID's authority. It uses the
// shared OUTBUILD_AUTHORITY_TOKEN when that is set, and otherwise the
// grant access joins stored for the project in store, read when needed.
func ForProject(baseURL string, timeout time.Duration, projectID, sharedToken string, store identity.Store) (*Client, error) {
	client, err := NewWithToken(baseURL, timeout, sharedToken)
	if err != nil || client.token != "" || store == nil {
		return client, err
	}
	client.access = &grantAccess{project: projectID, store: store}
	return client, nil
}

// grant returns the grant to try next: the current one unless tried holds
// it, otherwise the first stored grant not yet tried. ok is false when
// none is left.
func (g *grantAccess) grant(tried map[identity.AuthorityGrant]bool) (identity.AuthorityGrant, bool, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.current.Token != "" && !tried[g.current] {
		return g.current, true, nil
	}
	stored, err := identity.AuthorityAccess(g.store, g.project)
	if err != nil {
		return identity.AuthorityGrant{}, false, err
	}
	for _, candidate := range stored {
		if !tried[candidate] {
			g.current = candidate
			return candidate, true, nil
		}
	}
	return identity.AuthorityGrant{}, false, nil
}

func NewWithToken(baseURL string, timeout time.Duration, token string) (*Client, error) {
	parsed, err := url.Parse(baseURL)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
		return nil, errors.New("authority URL must be an absolute HTTP or HTTPS URL")
	}
	if timeout <= 0 {
		timeout = controlplane.DefaultRequestTimeout
	}
	transport := &http.Transport{
		Proxy:        http.ProxyFromEnvironment,
		DialContext:  (&net.Dialer{Timeout: 5 * time.Second, KeepAlive: 30 * time.Second}).DialContext,
		MaxIdleConns: 100, MaxIdleConnsPerHost: 32, IdleConnTimeout: 90 * time.Second,
		TLSHandshakeTimeout: 5 * time.Second, ResponseHeaderTimeout: timeout,
	}
	return &Client{
		baseURL: strings.TrimRight(baseURL, "/"),
		http:    &http.Client{Transport: transport, Timeout: timeout},
		token:   strings.TrimSpace(token),
	}, nil
}

func (c *Client) Command(ctx context.Context, command controlplane.Command) (controlplane.Event, controlplane.Receipt, error) {
	var response struct {
		Event    controlplane.Event `json:"event"`
		Metadata struct {
			Receipt controlplane.Receipt `json:"receipt"`
		} `json:"metadata"`
	}
	err := c.doJSON(ctx, http.MethodPost,
		fmt.Sprintf("/v1/projects/%s/commands", url.PathEscape(command.ProjectID)), command, &response)
	return response.Event, response.Metadata.Receipt, err
}

func (c *Client) Events(ctx context.Context, projectID string, page controlplane.PageRequest) (controlplane.EventPage, error) {
	query := url.Values{}
	if page.Cursor != "" {
		query.Set("cursor", page.Cursor)
	}
	if page.Limit != 0 {
		query.Set("limit", strconv.Itoa(page.Limit))
	}
	var response controlplane.EventPage
	path := fmt.Sprintf("/v1/projects/%s/events", url.PathEscape(projectID))
	if encoded := query.Encode(); encoded != "" {
		path += "?" + encoded
	}
	err := c.doJSON(ctx, http.MethodGet, path, nil, &response)
	return response, err
}

func (c *Client) Healthy(ctx context.Context) error {
	return c.doJSON(ctx, http.MethodGet, "/health/ready", nil, &map[string]any{})
}

// Capabilities returns the authority's raw /v1/capabilities response
// (product_version, authority_api_version, schema_version, ...). Used by
// DeleteProject (RFC 0020) to detect an authority server too old to
// support project deletion before attempting one, for a clear
// "upgrade the authority server" error instead of a raw 404.
func (c *Client) Capabilities(ctx context.Context) (map[string]any, error) {
	var response map[string]any
	err := c.doJSON(ctx, http.MethodGet, "/v1/capabilities", nil, &response)
	return response, err
}

func (c *Client) CreateProject(ctx context.Context, projectID, ownerID string) error {
	return c.doJSON(ctx, http.MethodPost, "/v1/projects",
		map[string]string{"project_id": projectID, "owner_id": ownerID}, &map[string]any{})
}

// DeleteProject permanently deletes projectID and every row scoped to it
// from the authority -- see RFC 0020. command must be signed with the
// OWNER actor's elevated key; authorization is verified server-side, not
// trusted from the caller. Schema 10 and newer recognize an exact retry
// of a committed request without treating arbitrary missing projects as success.
func (c *Client) DeleteProject(ctx context.Context, command controlplane.Command) error {
	return c.doJSON(ctx, http.MethodDelete,
		fmt.Sprintf("/v1/projects/%s", url.PathEscape(command.ProjectID)), command, &map[string]any{})
}

func (c *Client) doJSON(ctx context.Context, method, path string, requestBody, responseBody any) error {
	var raw []byte
	if requestBody != nil {
		var err error
		if raw, err = json.Marshal(requestBody); err != nil {
			return err
		}
	}
	// Each stored grant is tried at most once per call.
	tried := map[identity.AuthorityGrant]bool{}
	for {
		var body io.Reader
		if requestBody != nil {
			body = bytes.NewReader(raw)
		}
		request, err := http.NewRequestWithContext(ctx, method, c.baseURL+path, body)
		if err != nil {
			return err
		}
		if requestBody != nil {
			request.Header.Set("Content-Type", "application/json")
		}
		var grant identity.AuthorityGrant
		hasGrant := false
		switch {
		case c.access != nil:
			var err error
			if grant, hasGrant, err = c.access.grant(tried); err != nil {
				return &controlplane.Error{Code: controlplane.CodeAuthorization, Message: "read this checkout's Team access: " + err.Error()}
			}
			if hasGrant {
				request.Header.Set("Authorization", "Bearer "+grant.Token)
				request.Header.Set("OutBuild-Project", c.access.project)
				request.Header.Set("OutBuild-Agent", grant.Agent)
			}
		case c.token != "":
			request.Header.Set("Authorization", "Bearer "+c.token)
		}
		response, err := c.http.Do(request)
		if err != nil {
			return &controlplane.Error{Code: controlplane.CodeOffline, Message: "authority is unreachable: " + err.Error()}
		}
		if response.StatusCode == http.StatusUnauthorized && hasGrant {
			tried[grant] = true
			if _, more, _ := c.access.grant(tried); more {
				_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, maxResponseBytes))
				response.Body.Close()
				continue
			}
		}
		return c.readResponse(response, responseBody)
	}
}

func (c *Client) readResponse(response *http.Response, responseBody any) error {
	defer response.Body.Close()
	limited := io.LimitReader(response.Body, maxResponseBytes+1)
	raw, err := io.ReadAll(limited)
	if err != nil {
		return &controlplane.Error{Code: controlplane.CodeUnavailable, Message: err.Error()}
	}
	if len(raw) > maxResponseBytes {
		return &controlplane.Error{Code: controlplane.CodeUnavailable, Message: responseTooLarge}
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
		return &controlplane.Error{Code: controlplane.CodeUnavailable, Message: fmt.Sprintf("authority returned %s", response.Status)}
	}
	if responseBody == nil || len(raw) == 0 {
		return nil
	}
	if err = json.Unmarshal(raw, responseBody); err != nil {
		return &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "decode authority response: " + err.Error()}
	}
	return nil
}
