package main

import "strings"

// say picks the English or the Norwegian text by the request's Accept-Language.
// Both strings sit side by side where the message is made, so neither is forgotten.
// Codes (status, role, kind, audit action) are never translated here.
func (q *req) say(en, nb string) string {
	tag := strings.ToLower(strings.TrimSpace(q.r.Header.Get("Accept-Language")))
	for _, prefix := range []string{"nb", "no", "nn"} {
		if strings.HasPrefix(tag, prefix) {
			return nb
		}
	}
	return en
}
