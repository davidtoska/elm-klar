package main

import (
	"database/sql"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"strconv"

	"github.com/davidtoska/elm-klar/klar-go"
)

// The bench has no accounts: one built-in user, id 1, is signed in by the page itself
// (POST /api/bench/session). It may do everything, so every route asks only for a session.
type user struct{}

func (*user) Can(string) bool   { return true }
func (*user) AuditName() string { return "Bench" }

type order struct {
	ID       string `json:"id"`
	Customer string `json:"customer"`
	Total    int    `json:"total"`
}

var migrations = []klar.Migration{
	{Version: 1, Name: "baseline", SQL: `
CREATE TABLE IF NOT EXISTS orders (id TEXT PRIMARY KEY, customer TEXT NOT NULL, total INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS documents (id TEXT PRIMARY KEY, body TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, action TEXT NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS uploads (id INTEGER PRIMARY KEY, name TEXT NOT NULL, mime TEXT NOT NULL, content BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY, role TEXT NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
`},
	// The bench's own idempotency table is retired for klar_idempotency. It never held an
	// audit trail (the events table is the bench's data), so no audit rows are copied.
	{Version: 2, Name: "klar_tables", SQL: `DROP TABLE IF EXISTS idempotency;`},
}

func newApp(database, publicDir string) (*klar.App[*user], error) {
	app, err := klar.Open(klar.Config[*user]{
		Name:       "kitchen-sink",
		Database:   database,
		Migrations: migrations,
		Files:      os.DirFS(publicDir),
		LoadUser: func(_ klar.DB, id int64) (*user, error) {
			if id != 1 {
				return nil, sql.ErrNoRows
			}
			return &user{}, nil
		},
		Credentials: func(klar.DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session:     func(*klar.Ctx[*user]) (any, error) { return map[string]string{"user": "bench"}, nil },
	})
	if err != nil {
		return nil, err
	}
	if err = seedOrders(app.DB()); err != nil {
		app.Close()
		return nil, err
	}
	routes(app)
	return app, nil
}

func seedOrders(db *sql.DB) error {
	var count int
	if err := db.QueryRow("SELECT count(*) FROM orders").Scan(&count); err != nil || count > 0 {
		return err
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	names := []string{"Aurora Logistics", "Fjord Foods", "Northstar Supply", "Harbour Products", "Summit Warehouses"}
	for i := 0; i < 250; i++ {
		if _, err := tx.Exec("INSERT INTO orders VALUES (?, ?, ?)", strconv.Itoa(1001+i), fmt.Sprintf("%s %02d", names[i%len(names)], i/len(names)+1), 12500+i*725); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func main() {
	addr := flag.String("addr", "127.0.0.1:8090", "HTTP listen address")
	dbPath := flag.String("db", "data/kitchen-sink.sqlite", "SQLite database path")
	public := flag.String("public", "public", "Static frontend directory")
	flag.Parse()
	app, err := newApp(*dbPath, *public)
	if err != nil {
		log.Fatal(err)
	}
	defer app.Close()
	listener, err := net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	log.Printf("Klar Kitchen Sink: http://%s (SQLite: %s)", listener.Addr(), *dbPath)
	if err := app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
