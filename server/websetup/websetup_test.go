package websetup

import (
	"regexp"
	"strings"
	"testing"
)

func TestSetupNoticeFailsClosed(t *testing.T) {
	body := string(Setup)
	for _, required := range []string{
		"Setup Is Not Available In This Build",
		"Keep this instance private.",
		"Never use a placeholder or test key package.",
		"PRIVATE_MESSENGER_SETUP_TOKEN",
	} {
		if !strings.Contains(body, required) {
			t.Fatalf("setup page missing %q", required)
		}
	}
	if strings.Contains(body, "<form") {
		t.Fatal("setup page must not expose a form before production crypto is available")
	}
}

// An invite link's secret is in the address of the page that shows it. A
// script, a form or anything loaded from elsewhere could pass it on.
func TestPagesCannotPassTheAddressOn(t *testing.T) {
	for name, page := range map[string][]byte{"setup": Setup, "home": Home, "invite": Invite, "join": Join} {
		body := string(page)
		for _, title := range []string{"<title>Veritra", "</html>", `<svg viewBox="0 0 512 512"`} {
			if !strings.Contains(body, title) {
				t.Errorf("%s page lacks %q", name, title)
			}
		}
		// The icon is the one address in them, and it is inline.
		body = regexp.MustCompile(`<link rel="icon" type="image/svg\+xml" href="data:[^"]*">`).ReplaceAllString(body, "")
		for _, forbidden := range []string{"<script", "<form", "<a ", "<iframe", "<link", "href=", "src=", "@import", "http:", "https:", "onload", "ZgotmplZ"} {
			if strings.Contains(body, forbidden) {
				t.Errorf("%s page has %q", name, forbidden)
			}
		}
	}
}
