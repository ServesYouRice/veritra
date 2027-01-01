// Package websetup holds the few pages the server shows in a browser. They
// only tell a person to use the app: none has a script or a form, and none
// says anything about this particular server.
package websetup

import (
	"bytes"
	"embed"
	"html/template"
)

//go:embed *.html
var files embed.FS

// The pages, rendered once: they hold nothing that changes.
var (
	// Setup answers /setup.
	Setup = render("setup.html")
	// Home answers the server's bare address.
	Home = render("home.html")
	// Invite answers an account invite link (docs/designs/U21-account-invite-link.md).
	// Its code is in the URL fragment, which a browser never sends; the page
	// has no script, so nothing here reads it either.
	Invite = render("invite.html")
	// Join answers a group or community invitation link, whose secret is in
	// the fragment in the same way.
	Join = render("join.html")
)

// ContentSecurityPolicy is what the pages need: their own inline style and
// the icon, and nothing that runs, loads, submits or frames.
const ContentSecurityPolicy = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"

func render(name string) []byte {
	var page bytes.Buffer
	if err := template.Must(template.ParseFS(files, "layout.html", name)).Execute(&page, nil); err != nil {
		panic(err)
	}
	return page.Bytes()
}
