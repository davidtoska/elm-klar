package main

import (
	"net/http/httptest"
	"strings"
	"testing"

	client "klar-ledger/public"
)

// The binary serves the client it was built with, on every page of the app.
func TestEmbeddedClient(t *testing.T) {
	clientFiles = client.Files
	defer func() { clientFiles = nil }()
	srv, err := newServer(t.TempDir()+"/ledger.sqlite", "", false)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	for path, want := range map[string]string{"/": "<html", "/invoices/12": "<html", "/boot.js": "Elm", "/print.css": "@media"} {
		rec := httptest.NewRecorder()
		srv.ServeHTTP(rec, httptest.NewRequest("GET", path, nil))
		if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
			t.Errorf("%s: %d without %q", path, rec.Code, want)
		}
	}
}
