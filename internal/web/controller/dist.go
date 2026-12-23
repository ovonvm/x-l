package controller

import (
	"bytes"
	"encoding/json"
	htmlpkg "html"
	"io/fs"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"github.com/mhsanaei/x-l/v3/internal/config"
	"github.com/mhsanaei/x-l/v3/internal/logger"
	"github.com/mhsanaei/x-l/v3/internal/web/session"
)

var distFS fs.FS

func SetDistFS(fsys fs.FS) {
	distFS = fsys
}

var distPageBuildTime = time.Now()

func normalizeWebBasePath(basePath string) string {
	if basePath == "" {
		return "/"
	}
	if !strings.HasPrefix(basePath, "/") {
		basePath = "/" + basePath
	}
	if !strings.HasSuffix(basePath, "/") {
		basePath += "/"
	}
	return basePath
}

func pwaHeadInjection(basePath, pageName string) []byte {
	if pageName != "index.html" && pageName != "login.html" {
		return nil
	}

	basePath = normalizeWebBasePath(basePath)
	return []byte(`<link rel="manifest" href="` + htmlpkg.EscapeString(basePath+"manifest.webmanifest") + `"><script data-cfasync="false" defer src="` + htmlpkg.EscapeString(basePath+"pwa-register.js") + `"></script>`)
}

// marshalJSString encodes s as a JSON string literal with HTML-sensitive characters
// (<, >, &, U+2028, U+2029) escaped so it cannot break out of an inline <script>.
func marshalJSString(s string) string {
	b, _ := json.Marshal(s)
	return string(b)
}

func serveDistPage(c *gin.Context, status int, name string) {
	body, err := fs.ReadFile(distFS, "dist/"+name)
	if err != nil {
		c.String(http.StatusInternalServerError, "missing embedded page: %s", name)
		return
	}

	basePath := c.GetString("base_path")
	if basePath == "" {
		basePath = "/"
	}

	if basePath != "/" {
		escapedAttrBase := htmlpkg.EscapeString(basePath)
		body = bytes.ReplaceAll(body, []byte(`src="/assets/`), []byte(`src="`+escapedAttrBase+`assets/`))
		body = bytes.ReplaceAll(body, []byte(`href="/assets/`), []byte(`href="`+escapedAttrBase+`assets/`))
	}

	csrfToken, err := session.EnsureCSRFToken(c)
	if err != nil {
		logger.Warning("Unable to mint CSRF token for", name+":", err)
		csrfToken = ""
	}
	csrfMeta := []byte(`<meta name="csrf-token" content="` + htmlpkg.EscapeString(csrfToken) + `">`)
	basePathMeta := []byte(`<meta name="base-path" content="` + htmlpkg.EscapeString(basePath) + `">`)

	nonceAttr := ""
	if nonce := c.GetString("csp_nonce"); nonce != "" {
		nonceAttr = ` nonce="` + htmlpkg.EscapeString(nonce) + `"`
	}
	script := `<script data-cfasync="false"` + nonceAttr + `>window.X_UI_BASE_PATH=` + marshalJSString(basePath)
	if name != "login.html" {
		script += `;window.X_UI_CUR_VER=` + marshalJSString(config.GetPanelVersion())
		script += `;window.X_UI_DB_TYPE=` + marshalJSString(config.GetDBKind())
	}
	script += `;</script>`
	inject := []byte(script)
	inject = append(inject, csrfMeta...)
	inject = append(inject, basePathMeta...)
	inject = append(inject, pwaHeadInjection(basePath, name)...)
	inject = append(inject, []byte(`</head>`)...)
	out := bytes.Replace(body, []byte("</head>"), inject, 1)

	c.Header("Cache-Control", "no-cache, no-store, must-revalidate")
	c.Header("Pragma", "no-cache")
	c.Header("Expires", "0")
	c.Header("Last-Modified", distPageBuildTime.UTC().Format(http.TimeFormat))
	c.Data(status, "text/html; charset=utf-8", out)
}
