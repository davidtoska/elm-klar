package main

import (
	"context"
	"database/sql"
)

// seedTx is the seed's one transaction on a connection of its own. A sql.Tx starts a
// goroutine for every query, to watch a context the seed never cancels: with some
// 200 000 small queries that was a third of the seed's processor time. A sql.Conn starts
// none, so the seed says BEGIN and COMMIT itself.
type seedTx struct {
	conn *sql.Conn
	done bool
}

func beginSeed(db *sql.DB) (*seedTx, error) {
	conn, err := db.Conn(context.Background())
	if err != nil {
		return nil, err
	}
	if _, err := conn.ExecContext(context.Background(), `BEGIN IMMEDIATE`); err != nil {
		conn.Close()
		return nil, err
	}
	return &seedTx{conn: conn}, nil
}

func (t *seedTx) Exec(query string, args ...any) (sql.Result, error) {
	return t.conn.ExecContext(context.Background(), query, args...)
}

func (t *seedTx) Query(query string, args ...any) (*sql.Rows, error) {
	return t.conn.QueryContext(context.Background(), query, args...)
}

func (t *seedTx) QueryRow(query string, args ...any) *sql.Row {
	return t.conn.QueryRowContext(context.Background(), query, args...)
}

func (t *seedTx) Prepare(query string) (*sql.Stmt, error) {
	return t.conn.PrepareContext(context.Background(), query)
}

func (t *seedTx) Commit() error {
	if _, err := t.Exec(`COMMIT`); err != nil {
		return err
	}
	t.done = true
	return t.conn.Close()
}

// Rollback undoes a seed that did not reach Commit; after Commit it does nothing.
func (t *seedTx) Rollback() {
	if t.done {
		return
	}
	t.done = true
	_, _ = t.Exec(`ROLLBACK`)
	t.conn.Close()
}
