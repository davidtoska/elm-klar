package main

import (
	"errors"
	"log"
	"net/http"
	"strings"
)

// Problem is the error body of every failed request.
type Problem struct {
	Status    int               `json:"-"`
	Code      string            `json:"code"`
	Message   string            `json:"message"`
	MessageNb string            `json:"-"` // set only on shared values made without a request (errNotFound)
	Fields    map[string]string `json:"fields"`
	Current   any               `json:"current,omitempty"`
	// ChangedFields names the fields someone else changed since the version the client read (409 conflict on a PATCH).
	ChangedFields []string      `json:"changedFields,omitempty"`
	Failures      []BulkFailure `json:"failures,omitempty"`
}

type BulkFailure struct {
	ID     int64             `json:"id"`
	Key    string            `json:"key"`
	Fields map[string]string `json:"fields"`
}

func (p *Problem) Error() string { return p.Message }

// wantsNorwegian reads Accept-Language: nb, nn and no all mean Norwegian; everything else is English.
func wantsNorwegian(r *http.Request) bool {
	if r == nil {
		return false
	}
	first := strings.ToLower(strings.TrimSpace(strings.SplitN(r.Header.Get("Accept-Language"), ",", 2)[0]))
	for _, p := range []string{"nb", "nn", "no"} {
		if first == p || strings.HasPrefix(first, p+"-") || strings.HasPrefix(first, p+";") {
			return true
		}
	}
	return false
}

// sayFor picks the text of the request's language. Every message a person can read is made
// with it, both texts side by side where the message is made.
func sayFor(r *http.Request, en, nb string) string {
	if wantsNorwegian(r) {
		return nb
	}
	return en
}

func (c *Ctx) say(en, nb string) string { return sayFor(c.r, en, nb) }

func fail(status int, code, message string) error {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

func (c *Ctx) invalid(fields map[string]string) error {
	return &Problem{Status: 422, Code: "validation", Message: c.say("Some fields need attention.", "Noen felt trenger oppmerksomhet."), Fields: fields}
}

func (c *Ctx) fieldError(field, message string) error {
	return c.invalid(map[string]string{field: message})
}

var errNotFound = &Problem{Status: 404, Code: "notFound", Message: "That record does not exist.", MessageNb: "Den posten finnes ikke.", Fields: map[string]string{}}

func respondError(w http.ResponseWriter, r *http.Request, err error) {
	var p *Problem
	if errors.As(err, &p) {
		if p.MessageNb != "" && wantsNorwegian(r) {
			copied := *p
			copied.Message = p.MessageNb
			p = &copied
		}
		respond(w, p.Status, p)
		return
	}
	log.Printf("tracker: %v", err)
	respond(w, 500, &Problem{Code: "internal", Message: sayFor(r, "The server could not complete the request. Nothing was changed; try again.", "Tjeneren kunne ikke fullføre forespørselen. Ingenting ble endret; prøv igjen."), Fields: map[string]string{}})
}
