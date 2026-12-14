package main

import (
	"net/http"
	"strings"
)

// Two languages (COMMON 1.13). Every message a person can read is written in English and
// Norwegian (Bokmål) where it is made, side by side, so one cannot be forgotten. Codes
// (status, role, kind, audit action) are never translated here: the client does that.

const (
	langEN = "en"
	langNB = "nb"
)

// languageOf reads the Accept-Language header: Norwegian (nb, no, nn) or English.
func languageOf(r *http.Request) string {
	for _, part := range strings.Split(r.Header.Get("Accept-Language"), ",") {
		tag := strings.ToLower(strings.TrimSpace(strings.SplitN(part, ";", 2)[0]))
		switch {
		case tag == "nb" || tag == "no" || tag == "nn" || strings.HasPrefix(tag, "nb-") || strings.HasPrefix(tag, "no-") || strings.HasPrefix(tag, "nn-"):
			return langNB
		case tag == "en" || strings.HasPrefix(tag, "en-"):
			return langEN
		}
	}
	return langEN
}

func pick(lang, en, nb string) string {
	if lang == langNB && nb != "" {
		return nb
	}
	return en
}

// say picks the text for the request's language.
func (c *Ctx) say(en, nb string) string { return pick(languageOf(c.r), en, nb) }

// answerLanguage is the language ServeHTTP chose for this answer; it travels in the
// Content-Language header, so respondError needs nothing but the response writer.
func answerLanguage(w http.ResponseWriter) string {
	if w.Header().Get("Content-Language") == langNB {
		return langNB
	}
	return langEN
}
