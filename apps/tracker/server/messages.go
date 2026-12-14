package main

import (
	"errors"
	"log"
	"net/http"
)

// Problem is the error body of every failed request.
type Problem struct {
	Status   int               `json:"-"`
	Code     string            `json:"code"`
	Message  string            `json:"message"`
	Fields   map[string]string `json:"fields"`
	Current  any               `json:"current,omitempty"`
	Failures []BulkFailure     `json:"failures,omitempty"`
}

type BulkFailure struct {
	ID     int64             `json:"id"`
	Key    string            `json:"key"`
	Fields map[string]string `json:"fields"`
}

func (p *Problem) Error() string { return p.Message }

func fail(status int, code, message string) error {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

func invalid(fields map[string]string) error {
	return &Problem{Status: 422, Code: "validation", Message: "Some fields need attention.", Fields: fields}
}

func fieldError(field, message string) error { return invalid(map[string]string{field: message}) }

var errNotFound = fail(404, "not_found", "That record does not exist.")

func respondError(w http.ResponseWriter, err error) {
	var p *Problem
	if errors.As(err, &p) {
		respond(w, p.Status, p)
		return
	}
	log.Printf("tracker: %v", err)
	respond(w, 500, &Problem{Code: "internal", Message: "The server could not complete the request. Nothing was changed; try again.", Fields: map[string]string{}})
}
