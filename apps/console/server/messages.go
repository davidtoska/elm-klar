package main

import (
	"net/http"
	"strings"
)

// langOf reads the request's Accept-Language: "nb" (also "no", "nn") or "en".
func langOf(r *http.Request) string {
	h := strings.ToLower(strings.TrimSpace(r.Header.Get("Accept-Language")))
	for _, p := range []string{"nb", "no", "nn"} {
		if strings.HasPrefix(h, p) {
			return "nb"
		}
	}
	return "en"
}

// say picks the message for the request's language (COMMON 1.13): the two texts sit side
// by side where the message is made, so one cannot be forgotten.
func (c *Ctx) say(en, nb string) string {
	if c.lang == "nb" {
		return nb
	}
	return en
}

// Shared messages.
func (c *Ctx) msgForbidden() string {
	return c.say("Your role may not do this.", "Rollen din har ikke tilgang til dette.")
}

func (c *Ctx) msgNotFound() string { return c.say("Not found.", "Fant ikke.") }

func (c *Ctx) msgUnauthenticated() string {
	return c.say("Sign in to continue.", "Logg inn for å fortsette.")
}
