package mcp

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"path"
	"sort"
	"strings"

	sdk "github.com/modelcontextprotocol/go-sdk/mcp"
)

// toolsets let clients with small tool limits (Cursor caps near 40) load only
// the areas they need via ?toolsets=clients,inbounds; call_api is always on.
var toolsets = map[string]func(*sdk.Server, *dispatcher){
	"inbounds": addInboundTools,
	"clients":  addClientTools,
	"server":   addServerTools,
	"panel":    addPanelTools,
}

func parseToolsets(raw string) ([]string, error) {
	if strings.TrimSpace(raw) == "" {
		names := make([]string, 0, len(toolsets))
		for name := range toolsets {
			names = append(names, name)
		}
		sort.Strings(names)
		return names, nil
	}
	var names []string
	seen := map[string]bool{}
	for _, name := range strings.Split(raw, ",") {
		name = strings.TrimSpace(name)
		if _, ok := toolsets[name]; !ok {
			return nil, fmt.Errorf("unknown toolset %q; valid: inbounds, clients, server, panel", name)
		}
		if !seen[name] {
			seen[name] = true
			names = append(names, name)
		}
	}
	return names, nil
}

func registerTools(s *sdk.Server, d *dispatcher, names []string) {
	for _, name := range names {
		toolsets[name](s, d)
	}
	addCallAPITool(s, d)
}

// Tools only touch this panel, so OpenWorldHint is false (the spec defaults it to
// true); readOnlyOpenWorld marks the ones returning text remote parties can write.
func readOnly() *sdk.ToolAnnotations {
	return &sdk.ToolAnnotations{ReadOnlyHint: true, OpenWorldHint: boolPtr(false)}
}

func readOnlyOpenWorld() *sdk.ToolAnnotations {
	return &sdk.ToolAnnotations{ReadOnlyHint: true, OpenWorldHint: boolPtr(true)}
}

func additive() *sdk.ToolAnnotations {
	return &sdk.ToolAnnotations{DestructiveHint: boolPtr(false), OpenWorldHint: boolPtr(false)}
}

func destructive() *sdk.ToolAnnotations {
	return &sdk.ToolAnnotations{DestructiveHint: boolPtr(true), OpenWorldHint: boolPtr(false)}
}

func boolPtr(b bool) *bool { return &b }

type callAPIInput struct {
	Method string            `json:"method" jsonschema:"HTTP method: GET or POST (a few routes also take PUT or DELETE)"`
	Path   string            `json:"path" jsonschema:"route under /panel/api, e.g. /inbounds/list or /clients/get/alice"`
	Query  map[string]string `json:"query,omitempty" jsonschema:"optional query-string parameters"`
	Body   any               `json:"body,omitempty" jsonschema:"optional JSON request body"`
	Form   map[string]string `json:"form,omitempty" jsonschema:"optional form fields, for routes that read form values instead of JSON; ignored when body is set"`
}

var errBadAPIPath = errors.New("path must be an absolute route under /panel/api, without .. segments, and not the MCP endpoint itself")

// cleanAPIPath rejects traversal out of /panel/api and recursion into the MCP
// endpoint; checks run on the decoded path because url.Parse decodes %6dcp to mcp.
func cleanAPIPath(p string) (string, error) {
	decoded, err := url.PathUnescape(p)
	if err != nil || !strings.HasPrefix(decoded, "/") || strings.Contains(decoded, "..") || strings.ContainsAny(decoded, "?#%") {
		return "", errBadAPIPath
	}
	if cleaned := path.Clean(decoded); cleaned == Path || strings.HasPrefix(cleaned, Path+"/") {
		return "", errBadAPIPath
	}
	cleaned := path.Clean(p)
	// Gin answers a dropped trailing slash (POST /xray/) with a bodiless 307 redirect.
	if strings.HasSuffix(p, "/") && cleaned != "/" {
		cleaned += "/"
	}
	return cleaned, nil
}

func addCallAPITool(s *sdk.Server, d *dispatcher) {
	sdk.AddTool(s, &sdk.Tool{
		Name: "call_api",
		Description: "Call any x-l panel API route directly. Use it only when no dedicated tool fits; " +
			"provide the route's HTTP method, path, query string and JSON or form body.",
		Annotations: destructive(),
	}, func(ctx context.Context, _ *sdk.CallToolRequest, in callAPIInput) (*sdk.CallToolResult, any, error) {
		method := strings.ToUpper(in.Method)
		switch method {
		case "GET", "POST", "PUT", "DELETE":
		default:
			return errorResult("method must be GET, POST, PUT or DELETE"), nil, nil
		}
		p, err := cleanAPIPath(in.Path)
		if err != nil {
			return errorResult(err.Error()), nil, nil
		}
		query := url.Values{}
		for k, v := range in.Query {
			query.Set(k, v)
		}
		body := in.Body
		if body == nil && len(in.Form) > 0 {
			form := url.Values{}
			for k, v := range in.Form {
				form.Set(k, v)
			}
			body = form
		}
		return d.call(ctx, method, p, query, body)
	})
}
