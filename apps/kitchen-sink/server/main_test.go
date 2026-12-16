package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/davidtoska/elm-klar/klar-go"
)

type bench struct {
	app    *klar.App[*user]
	cookie *http.Cookie
	n      int
}

func testApp(t *testing.T) (*bench, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "test.sqlite")
	return openBench(t, path), path
}
func openBench(t *testing.T, path string) *bench {
	t.Helper()
	app, err := newApp(path, "../public")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.Close() })
	b := &bench{app: app}
	w := b.do("POST", "/api/bench/session", "{}", "")
	for _, c := range w.Result().Cookies() {
		b.cookie = c
	}
	if w.Code != 200 || b.cookie == nil {
		t.Fatal("bench sign-in", w.Code, w.Body.String())
	}
	return b
}
func (b *bench) do(method, path, body, key string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	if b.cookie != nil {
		r.AddCookie(b.cookie)
	}
	if key != "" {
		r.Header.Set("Idempotency-Key", key)
	}
	w := httptest.NewRecorder()
	b.app.ServeHTTP(w, r)
	return w
}

// call sends a request with a key of its own when it is a change.
func call(b *bench, method, path, body string) *httptest.ResponseRecorder {
	key := ""
	if method != "GET" && !strings.HasSuffix(path, "/query") && !strings.HasSuffix(path, "/chat") {
		b.n++
		key = "test-" + strconv.Itoa(b.n)
	}
	return b.do(method, path, body, key)
}
func TestSQLitePersistsAcrossReopen(t *testing.T) {
	a, path := testApp(t)
	w := call(a, "PUT", "/api/documents/playground", `{"text":"Saved customer","slider":72}`)
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	a.app.Close()
	a = openBench(t, path)
	w = call(a, "GET", "/api/documents/playground", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), "Saved customer") {
		t.Fatal(w.Code, w.Body.String())
	}
	var count int
	if err := a.app.DB().QueryRow("SELECT count(*) FROM orders").Scan(&count); err != nil || count != 250 {
		t.Fatal(count, err)
	}
}
func TestOrdersScenarios(t *testing.T) {
	a, _ := testApp(t)
	for _, tc := range []struct {
		path          string
		status, count int
	}{{"/api/orders", 200, 250}, {"/api/orders?scenario=empty", 200, 0}, {"/api/orders?scenario=fail", 503, 0}} {
		w := call(a, "GET", tc.path, "")
		if w.Code != tc.status {
			t.Fatal(tc.path, w.Code)
		}
		if w.Code == 200 {
			var rows []order
			if err := json.Unmarshal(w.Body.Bytes(), &rows); err != nil || len(rows) != tc.count {
				t.Fatal(len(rows), err)
			}
		}
	}
}
func TestServerQueryFiltersSortsAndPages(t *testing.T) {
	a, _ := testApp(t)
	w := call(a, "POST", "/api/orders/query", `{"search":"Aurora","page":2,"pageSize":7,"sort":[{"field":"total","descending":true}],"rule":{"children":[{"field":"total","operator":"atLeast","values":["50000"]}]}}`)
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	var page struct {
		Rows  []order
		Total int
	}
	if err := json.Unmarshal(w.Body.Bytes(), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Rows) != 7 || page.Total != 39 {
		t.Fatal(len(page.Rows), page.Total)
	}
	for i, row := range page.Rows {
		if row.Total < 50000 || !strings.Contains(row.Customer, "Aurora") {
			t.Fatal(row)
		}
		if i > 0 && page.Rows[i-1].Total < row.Total {
			t.Fatal("sort direction")
		}
	}
	w = call(a, "POST", "/api/orders/query", `{"rule":{"field":"secret","operator":"is","values":["x"]}}`)
	if w.Code != 400 {
		t.Fatal(w.Code, w.Body.String())
	}
}
func TestCustomerValidationAndFailure(t *testing.T) {
	a, _ := testApp(t)
	for _, tc := range []struct {
		name, email string
		status      int
	}{{"Alex", "taken@example.com", 422}, {"Crash", "a@example.com", 503}, {"Alex", "a@example.com", 200}, {"", "invalid", 422}} {
		body, _ := json.Marshal(map[string]string{"name": tc.name, "email": tc.email})
		w := call(a, "POST", "/api/customers", string(body))
		if w.Code != tc.status {
			t.Fatal(tc, w.Code, w.Body.String())
		}
	}
}
func TestUploadRoundTrip(t *testing.T) {
	a, _ := testApp(t)
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	file, err := writer.CreateFormFile("file", "sample.txt")
	if err != nil {
		t.Fatal(err)
	}
	_, _ = file.Write([]byte("actual file bytes\x00\xff"))
	writer.Close()
	r := httptest.NewRequest("POST", "/api/uploads", &body)
	r.Header.Set("Content-Type", writer.FormDataContentType())
	r.Header.Set("Idempotency-Key", "upload-1")
	r.AddCookie(a.cookie)
	w := httptest.NewRecorder()
	a.app.ServeHTTP(w, r)
	if w.Code != 201 {
		t.Fatal(w.Code, w.Body.String())
	}
	var result struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	w = call(a, "GET", "/api/uploads/"+result.ID, "")
	if w.Code != 200 || !bytes.Equal(w.Body.Bytes(), []byte("actual file bytes\x00\xff")) {
		t.Fatal(w.Code, w.Body.String())
	}
}
func TestMalformedAndCrossOriginWrites(t *testing.T) {
	a, _ := testApp(t)
	for _, body := range []string{`{`, `{} {}`} {
		if w := call(a, "PUT", "/api/documents/test", body); w.Code != 400 {
			t.Fatal(w.Code)
		}
	}
	r := httptest.NewRequest("PUT", "http://localhost/api/documents/test", strings.NewReader(`{}`))
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Idempotency-Key", "origin-1")
	r.AddCookie(a.cookie)
	r.Header.Set("Origin", "https://other.example")
	w := httptest.NewRecorder()
	a.app.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal(w.Code)
	}
}
func TestChatAcceptsStreamsAndPersists(t *testing.T) {
	a, _ := testApp(t)
	server := httptest.NewServer(a.app)
	defer server.Close()
	post := func(body string) (*http.Response, error) {
		r, _ := http.NewRequest("POST", server.URL+"/api/chat", strings.NewReader(body))
		r.Header.Set("Content-Type", "application/json")
		r.AddCookie(a.cookie)
		return http.DefaultClient.Do(r)
	}
	res, err := post(`{"text":"Hello"}`)
	if err != nil {
		t.Fatal(err)
	}
	decoder := json.NewDecoder(res.Body)
	var first map[string]string
	if err := decoder.Decode(&first); err != nil || first["phase"] != "accepted" {
		t.Fatal(first, err)
	}
	var buffer strings.Builder
	for {
		var chunk map[string]string
		err := decoder.Decode(&chunk)
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
		buffer.WriteString(chunk["text"])
	}
	res.Body.Close()
	if !strings.Contains(buffer.String(), "Simulated assistant") {
		t.Fatal(buffer.String())
	}
	var count int
	if err := a.app.DB().QueryRow("SELECT count(*) FROM messages").Scan(&count); err != nil || count != 2 {
		t.Fatal(count, err)
	}
	// A retry regenerates the previous prompt; it must not insert another user message.
	retry, err := post(`{"text":"Hello","retry":true}`)
	if err != nil {
		t.Fatal(err)
	}
	var accepted map[string]string
	if err := json.NewDecoder(retry.Body).Decode(&accepted); err != nil || accepted["phase"] != "accepted" {
		t.Fatal(accepted, err)
	}
	retry.Body.Close()
	if err := a.app.DB().QueryRow("SELECT count(*) FROM messages WHERE role='user'").Scan(&count); err != nil || count != 1 {
		t.Fatal(count, err)
	}
}

func TestCommentAndAuditHistory(t *testing.T) {
	a, _ := testApp(t)
	w := call(a, "POST", "/api/events", `{"action":"Posted comment","body":"Check the address","parent":null}`)
	if w.Code != 201 {
		t.Fatal(w.Code, w.Body.String())
	}
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &created); err != nil || created.ID == "" {
		t.Fatal(created, err)
	}
	w = call(a, "GET", "/api/comments", "")
	var comments []struct {
		ID, Body string
		At       int64
	}
	if err := json.Unmarshal(w.Body.Bytes(), &comments); err != nil || len(comments) != 1 || comments[0].ID != "comment-"+created.ID || comments[0].Body != "Check the address" || comments[0].At == 0 {
		t.Fatal(w.Body.String(), err)
	}
	w = call(a, "GET", "/api/events", "")
	var events []struct {
		Action string
		At     int64
	}
	if err := json.Unmarshal(w.Body.Bytes(), &events); err != nil || len(events) != 1 || events[0].At == 0 {
		t.Fatal(w.Body.String(), err)
	}
}

func TestMissingOptionalDocument(t *testing.T) {
	a, _ := testApp(t)
	w := call(a, "GET", "/api/documents/never-saved", "")
	if w.Code != 200 || strings.TrimSpace(w.Body.String()) != "null" {
		t.Fatal(w.Code, w.Body.String())
	}
}

func keyed(a *bench, method, path, body, key string) *httptest.ResponseRecorder {
	return a.do(method, path, body, key)
}
func TestIdempotentCreateReplaysFirstResult(t *testing.T) {
	a, _ := testApp(t)
	first := keyed(a, "POST", "/api/events", `{"action":"Created"}`, "req-1")
	second := keyed(a, "POST", "/api/events", `{"action":"Created"}`, "req-1")
	if first.Code != 201 || second.Code != 201 || first.Body.String() != second.Body.String() {
		t.Fatal(first.Code, first.Body.String(), second.Code, second.Body.String())
	}
	if second.Header().Get("Idempotent-Replay") != "true" {
		t.Fatal("repeat was not marked as a replay")
	}
	var count int
	if err := a.app.DB().QueryRow("SELECT count(*) FROM events").Scan(&count); err != nil || count != 1 {
		t.Fatal("events written", count, err)
	}
	keyed(a, "POST", "/api/events", `{"action":"Other"}`, "req-2")
	if err := a.app.DB().QueryRow("SELECT count(*) FROM events").Scan(&count); err != nil || count != 2 {
		t.Fatal("a new key must write", count, err)
	}
	if w := keyed(a, "POST", "/api/customers", `{"name":"A","email":"a@b.c"}`, "req-1"); w.Code != 422 {
		t.Fatal("key reused on another route", w.Code)
	}
}
func TestIdempotentServerErrorCanBeRetried(t *testing.T) {
	a, _ := testApp(t)
	if w := keyed(a, "POST", "/api/customers", `{"name":"Crash","email":"a@b.c"}`, "req-9"); w.Code != 503 {
		t.Fatal(w.Code)
	}
	if w := keyed(a, "POST", "/api/customers", `{"name":"Fine","email":"a@b.c"}`, "req-9"); w.Code != 200 {
		t.Fatal("a failed attempt must not be stored", w.Code)
	}
}
func TestEventLogBlocksOverAMillionRows(t *testing.T) {
	a, _ := testApp(t)
	type block struct {
		Rows  []eventRow
		Total int
	}
	ask := func(body string) block {
		t.Helper()
		w := call(a, "POST", "/api/event-log/query", body)
		if w.Code != 200 {
			t.Fatal(w.Code, w.Body.String())
		}
		var b block
		if err := json.Unmarshal(w.Body.Bytes(), &b); err != nil {
			t.Fatal(err)
		}
		return b
	}
	first := ask(`{"offset":0,"limit":100}`)
	if first.Total != 1000000 || len(first.Rows) != 100 || first.Rows[0].ID != "EV-0000001" {
		t.Fatal(first.Total, len(first.Rows), first.Rows[0])
	}
	last := ask(`{"offset":999950,"limit":100}`)
	if len(last.Rows) != 50 || last.Rows[49].ID != "EV-1000000" {
		t.Fatal(len(last.Rows), last.Rows[len(last.Rows)-1])
	}
	newest := ask(`{"offset":0,"limit":10,"sort":[{"field":"seq","descending":true}]}`)
	if newest.Rows[0].Seq != 1000000 || newest.Rows[1].Seq != 999999 {
		t.Fatal(newest.Rows[0], newest.Rows[1])
	}
	paid := ask(`{"offset":199990,"limit":100,"rule":{"children":[{"field":"kind","operator":"is","values":["paid"]}]}}`)
	if paid.Total != 200000 || len(paid.Rows) != 10 {
		t.Fatal(paid.Total, len(paid.Rows))
	}
	for _, row := range paid.Rows {
		if row.Kind != "paid" {
			t.Fatal(row)
		}
	}
	searched := ask(`{"offset":0,"limit":5,"search":"bergen","rule":{"children":[{"field":"level","operator":"anyOf","values":["error","warning"]}]}}`)
	for _, row := range searched.Rows {
		if row.Warehouse != "Bergen" || row.Level == "info" {
			t.Fatal(row)
		}
	}
	none := ask(`{"offset":0,"limit":100,"search":"nowhere"}`)
	if none.Total != 0 || len(none.Rows) != 0 {
		t.Fatal(none)
	}
	if w := call(a, "POST", "/api/event-log/query", `{"sort":[{"field":"kind"}]}`); w.Code != 400 {
		t.Fatal(w.Code)
	}
}

func TestSessionAndKeyAreRequired(t *testing.T) {
	a, _ := testApp(t)
	r := httptest.NewRequest("GET", "/api/orders", nil)
	w := httptest.NewRecorder()
	a.app.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatal("no session", w.Code)
	}
	if w := a.do("PUT", "/api/documents/x", `{}`, ""); w.Code != 400 {
		t.Fatal("no Idempotency-Key", w.Code, w.Body.String())
	}
	if w := a.do("PUT", "/api/documents/x", `{}`, "k"); w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
}
func TestCustomerRejectionNamesTheField(t *testing.T) {
	a, _ := testApp(t)
	w := call(a, "POST", "/api/customers", `{"name":"Alex","email":"taken@example.com"}`)
	var p struct {
		Code   string
		Fields map[string]string
	}
	if err := json.Unmarshal(w.Body.Bytes(), &p); err != nil || w.Code != 422 || p.Fields["email_address"] == "" {
		t.Fatal(w.Code, w.Body.String(), err)
	}
}
func TestOldIdempotencyTableIsRetired(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(`CREATE TABLE idempotency (key TEXT PRIMARY KEY, route TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE TABLE documents (id TEXT PRIMARY KEY, body TEXT NOT NULL, updated_at TEXT NOT NULL);
INSERT INTO documents VALUES('kept','{"a":1}','2026-01-01T00:00:00Z');`); err != nil {
		t.Fatal(err)
	}
	db.Close()
	a := openBench(t, path)
	var n int
	if err := a.app.DB().QueryRow(`SELECT count(*) FROM sqlite_master WHERE name='idempotency'`).Scan(&n); err != nil || n != 0 {
		t.Fatal("old table kept", n, err)
	}
	if w := call(a, "GET", "/api/documents/kept", ""); !strings.Contains(w.Body.String(), `"a":1`) {
		t.Fatal(w.Body.String())
	}
}
