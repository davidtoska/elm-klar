package main

import "strings"

// say picks the English or the Norwegian text by the request's Accept-Language (COMMON 1.13).
// Codes (role, status, audit action) are never translated here; the client does that.
func (c *Ctx) say(en, nb string) string {
	if c.nb() {
		return nb
	}
	return en
}

func (c *Ctx) nb() bool {
	lang := strings.ToLower(strings.TrimSpace(c.r.Header.Get("Accept-Language")))
	return strings.HasPrefix(lang, "nb") || strings.HasPrefix(lang, "no") || strings.HasPrefix(lang, "nn")
}
