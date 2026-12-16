package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/davidtoska/elm-klar/klar-go"
)

type ctx = klar.Ctx[*user]

const maxUpload = 5 << 20

func routes(app *klar.App[*user]) {
	app.Query("POST /api/bench/session", klar.Public, func(c *ctx) (any, error) {
		if err := c.SignIn(1); err != nil {
			return nil, err
		}
		return map[string]string{"user": "bench"}, nil
	})
	app.Route("GET /api/orders", klar.SignedIn, orders)
	app.Query("POST /api/orders/query", klar.SignedIn, queryOrders)
	app.Query("POST /api/event-log/query", klar.SignedIn, queryEvents)
	app.Route("GET /api/documents/{id}", klar.SignedIn, getDocument)
	app.Route("PUT /api/documents/{id}", klar.SignedIn, putDocument)
	app.Route("POST /api/customers", klar.SignedIn, saveCustomer)
	app.Route("GET /api/events", klar.SignedIn, events)
	app.Route("POST /api/events", klar.SignedIn, addEvent)
	app.Route("GET /api/comments", klar.SignedIn, comments)
	app.Upload("POST /api/uploads", klar.SignedIn, maxUpload+(1<<20), upload)
	app.Route("GET /api/uploads/{id}", klar.SignedIn, download)
	app.Route("GET /api/chat", klar.SignedIn, chatHistory)
	// KLAR-GO GAP: an answer streamed in pieces (NDJSON). The handler writes c.W itself and
	// answers 204 so the package adds no body; it also writes, which a Query is not meant to.
	app.Query("POST /api/chat", klar.SignedIn, chat)
}

func stamp() string { return time.Now().UTC().Format(time.RFC3339Nano) }

func loadOrders(db klar.DB) ([]order, error) {
	rows, err := db.Query("SELECT id,customer,total FROM orders ORDER BY id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := []order{}
	for rows.Next() {
		var row order
		if err := rows.Scan(&row.ID, &row.Customer, &row.Total); err != nil {
			return nil, err
		}
		result = append(result, row)
	}
	return result, rows.Err()
}

func orders(c *ctx) (any, error) {
	switch c.Param("scenario") {
	case "fail":
		return nil, c.Fail(503, "unavailable", "Intentional kitchen-sink failure", "Tilsiktet feil i prøvebenken")
	case "empty":
		return []order{}, nil
	case "slow":
		select {
		case <-time.After(2 * time.Second):
		case <-c.R.Context().Done():
			return nil, c.R.Context().Err()
		}
	}
	return loadOrders(c.DB)
}

func getDocument(c *ctx) (any, error) {
	var body string
	err := c.DB.QueryRow("SELECT body FROM documents WHERE id=?", c.R.PathValue("id")).Scan(&body)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return json.RawMessage(body), nil
}

func store(db klar.DB, id string, body any) error {
	encoded, err := json.Marshal(body)
	if err != nil {
		return err
	}
	_, err = db.Exec("INSERT INTO documents VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body, updated_at=excluded.updated_at", id, string(encoded), stamp())
	return err
}

func putDocument(c *ctx) (any, error) {
	var body json.RawMessage
	if err := c.Decode(&body); err != nil {
		return nil, err
	}
	if err := store(c.DB, c.R.PathValue("id"), body); err != nil {
		return nil, err
	}
	return map[string]bool{"saved": true}, nil
}

func saveCustomer(c *ctx) (any, error) {
	var in struct {
		Name      string `json:"name"`
		Email     string `json:"email"`
		Warehouse string `json:"warehouse"`
		Credit    *int   `json:"credit"`
		Active    bool   `json:"active"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Name == "Crash" {
		return nil, c.Fail(503, "unavailable", "Intentional save failure", "Tilsiktet feil ved lagring")
	}
	if in.Email == "taken@example.com" {
		return nil, c.Invalid("email_address", "This address already belongs to a customer.", "Denne adressen tilhører allerede en kunde.")
	}
	f := c.Fields()
	if strings.TrimSpace(in.Name) == "" {
		f.Add("name", "Name is required.", "Navn må fylles ut.")
	}
	if !strings.Contains(in.Email, "@") {
		f.Add("email", "Email is required.", "E-post må fylles ut.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	if err := store(c.DB, "customer", in); err != nil {
		return nil, err
	}
	return map[string]bool{"saved": true}, nil
}

func addEvent(c *ctx) (any, error) {
	var body map[string]any
	if err := c.Decode(&body); err != nil {
		return nil, err
	}
	action, _ := body["action"].(string)
	if action == "" {
		action = "Playground change"
	}
	encoded, err := json.Marshal(body)
	if err != nil {
		return nil, err
	}
	result, err := c.DB.Exec("INSERT INTO events(action,body,at) VALUES(?,?,?)", action, string(encoded), stamp())
	if err != nil {
		return nil, err
	}
	id, err := result.LastInsertId()
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return map[string]any{"saved": true, "id": strconv.FormatInt(id, 10)}, c.Audit("event.create", "event", id, action, nil)
}

func events(c *ctx) (any, error) {
	rows, err := c.DB.Query("SELECT id,action,at FROM events ORDER BY id DESC LIMIT 100")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := []map[string]any{}
	for rows.Next() {
		var id int
		var action, at string
		if err := rows.Scan(&id, &action, &at); err != nil {
			return nil, err
		}
		instant, err := time.Parse(time.RFC3339Nano, at)
		if err != nil {
			return nil, err
		}
		result = append(result, map[string]any{"id": strconv.Itoa(id), "action": action, "at": instant.UnixMilli()})
	}
	return result, rows.Err()
}

func comments(c *ctx) (any, error) {
	rows, err := c.DB.Query("SELECT id,body,at FROM events WHERE action='Posted comment' ORDER BY id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := []map[string]any{}
	for rows.Next() {
		var id int
		var body, at string
		if err := rows.Scan(&id, &body, &at); err != nil {
			return nil, err
		}
		var value map[string]any
		if err := json.Unmarshal([]byte(body), &value); err != nil {
			return nil, err
		}
		instant, err := time.Parse(time.RFC3339Nano, at)
		if err != nil {
			return nil, err
		}
		result = append(result, map[string]any{"id": "comment-" + strconv.Itoa(id), "author": "You", "body": value["body"], "parent": value["parent"], "at": instant.UnixMilli()})
	}
	return result, rows.Err()
}

func upload(c *ctx) (any, error) {
	var file klar.Part
	found := false
	for _, p := range c.Parts() {
		if p.Name == "file" && p.Filename != "" {
			file, found = p, true
			break
		}
	}
	if !found {
		return nil, c.Invalid("file", "Missing file", "Mangler fil")
	}
	if len(file.Body) > maxUpload {
		return nil, c.Fail(413, "payloadTooLarge", "File is too large (maximum 5 MiB)", "Filen er for stor (maks 5 MiB)")
	}
	result, err := c.DB.Exec("INSERT INTO uploads(name,mime,content) VALUES(?,?,?)", filepath.Base(file.Filename), file.Type, file.Body)
	if err != nil {
		return nil, err
	}
	id, err := result.LastInsertId()
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return map[string]any{"id": strconv.FormatInt(id, 10), "name": file.Filename, "size": len(file.Body)}, c.Audit("upload.create", "upload", id, file.Filename, nil)
}

func download(c *ctx) (any, error) {
	var name string
	var content []byte
	if err := c.DB.QueryRow("SELECT name,content FROM uploads WHERE id=?", c.R.PathValue("id")).Scan(&name, &content); err != nil {
		return nil, c.NotFound()
	}
	return klar.File{Name: name, Type: "application/octet-stream", Body: content}, nil
}

func chatHistory(c *ctx) (any, error) {
	rows, err := c.DB.Query("SELECT id,role,body FROM messages ORDER BY id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := []map[string]string{}
	for rows.Next() {
		var id int
		var role, body string
		if err := rows.Scan(&id, &role, &body); err != nil {
			return nil, err
		}
		result = append(result, map[string]string{"id": strconv.Itoa(id), "role": role, "body": body})
	}
	return result, rows.Err()
}

func chat(c *ctx) (any, error) {
	var body struct {
		Text  string `json:"text"`
		Retry bool   `json:"retry"`
	}
	if err := c.Decode(&body); err != nil {
		return nil, err
	}
	if strings.TrimSpace(body.Text) == "" {
		return nil, c.Invalid("text", "A prompt is required", "En melding er påkrevd")
	}
	var previous string
	if body.Retry {
		_ = c.DB.QueryRow("SELECT body FROM messages WHERE role='user' ORDER BY id DESC LIMIT 1").Scan(&previous)
	}
	if !body.Retry || previous != body.Text {
		if _, err := c.DB.Exec("INSERT INTO messages(role,body,at) VALUES('user',?,?)", body.Text, stamp()); err != nil {
			return nil, err
		}
	}
	w := c.W
	w.Header().Set("Content-Type", "application/x-ndjson")
	encoder := json.NewEncoder(w)
	flush := func() {
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
	}
	c.Status = http.StatusNoContent
	if err := encoder.Encode(map[string]string{"phase": "accepted"}); err != nil {
		return nil, nil
	}
	flush()
	answer := "**Simulated assistant** — no model provider is connected.\n\nGo received your prompt and stores this conversation in SQLite. This answer is streamed in chunks so you can test Stop, Retry, draft acknowledgement and safe Markdown.\n\nYour prompt: " + body.Text
	var partial strings.Builder
	defer func() {
		_, _ = c.DB.Exec("INSERT INTO messages(role,body,at) VALUES('assistant',?,?)", partial.String(), stamp())
	}()
	for _, word := range strings.SplitAfter(answer, " ") {
		select {
		case <-c.R.Context().Done():
			return nil, nil
		case <-time.After(45 * time.Millisecond):
		}
		partial.WriteString(word)
		if err := encoder.Encode(map[string]string{"phase": "chunk", "text": word}); err != nil {
			return nil, nil
		}
		flush()
	}
	_ = encoder.Encode(map[string]string{"phase": "done"})
	return nil, nil
}
