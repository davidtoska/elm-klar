package main

import (
	"database/sql"
	"fmt"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Store is the database outside a request: seeding, the ticker and tests.
type Store struct{ db *sql.DB }

// DB is the database or the transaction of a request.
type DB = klar.DB

// stamp is the one writer of a stored moment: UTC RFC 3339 text.
func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// nextNumber returns the next value of a named series, formatted `<prefix>-<year>-<n>`
// when year is not empty, else `<prefix>-<n>`. It is gapless inside the caller's transaction.
func nextNumber(db DB, name, prefix, year string, width int) (string, error) {
	if _, err := db.Exec(`INSERT INTO number_series(name,next) VALUES(?,2) ON CONFLICT(name) DO UPDATE SET next=next+1`, name); err != nil {
		return "", err
	}
	var next int
	if err := db.QueryRow(`SELECT next FROM number_series WHERE name=?`, name).Scan(&next); err != nil {
		return "", err
	}
	n := next - 1
	if year != "" {
		return fmt.Sprintf("%s-%s-%0*d", prefix, year, width, n), nil
	}
	return fmt.Sprintf("%s-%0*d", prefix, width, n), nil
}
