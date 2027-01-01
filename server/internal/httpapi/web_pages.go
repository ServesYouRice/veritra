package httpapi

import (
	"net/http"

	"private-messenger/server/websetup"
)

// registerWebPages serves the pages a person meets who opens an address of
// this server in a browser: the bare address, /setup, and the two kinds of
// invite link. Everything else that has no route stays a 404.
func registerWebPages(mux *http.ServeMux) {
	mux.HandleFunc("GET /{$}", webPage(websetup.Home))
	mux.HandleFunc("GET /setup", webPage(websetup.Setup))
	mux.HandleFunc("GET /invite", webPage(websetup.Invite))
	mux.HandleFunc("GET /join", webPage(websetup.Join))
}

func webPage(page []byte) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		h := w.Header()
		h.Set("Content-Type", "text/html; charset=utf-8")
		h.Set("Content-Security-Policy", websetup.ContentSecurityPolicy)
		h.Set("X-Robots-Tag", "noindex")
		_, _ = w.Write(page)
	}
}
