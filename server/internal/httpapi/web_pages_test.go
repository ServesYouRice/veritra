package httpapi_test

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestPagesForABrowser(t *testing.T) {
	handler, _, _ := newTestHandlerWithOwner(t)
	get := func(path string) (*http.Response, string) {
		t.Helper()
		recorder := httptest.NewRecorder()
		handler.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, path, nil))
		response := recorder.Result()
		body, err := io.ReadAll(response.Body)
		if err != nil {
			t.Fatal(err)
		}
		return response, string(body)
	}
	for path, heading := range map[string]string{
		"/":       "This is a Veritra server",
		"/setup":  "Setup Is Not Available In This Build",
		"/invite": "Open this invite in the Veritra app",
		"/join":   "Open this invitation in the Veritra app",
	} {
		response, body := get(path)
		if response.StatusCode != http.StatusOK || !strings.Contains(body, heading) {
			t.Errorf("%s: status %d, body lacks %q", path, response.StatusCode, heading)
		}
		if kind := response.Header.Get("Content-Type"); kind != "text/html; charset=utf-8" {
			t.Errorf("%s: content type %q", path, kind)
		}
		policy := response.Header.Get("Content-Security-Policy")
		if !strings.Contains(policy, "default-src 'none'") || strings.Contains(policy, "script-src") {
			t.Errorf("%s: policy %q", path, policy)
		}
		if response.Header.Get("Referrer-Policy") != "no-referrer" {
			t.Errorf("%s: an address could travel on as a referrer", path)
		}
	}
	// Nothing else gained a page.
	for _, path := range []string{"/index.html", "/invite/", "/invite/code", "/join/x", "/layout.html"} {
		if response, _ := get(path); response.StatusCode != http.StatusNotFound {
			t.Errorf("%s: status %d, want 404", path, response.StatusCode)
		}
	}
}
