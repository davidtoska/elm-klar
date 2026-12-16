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

// languageOf reads the Accept-Language header: Norwegian (nb, no, nn) or English. A handler
// uses c.Say; this is for what has no klar request (the upload route, a stored message).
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
