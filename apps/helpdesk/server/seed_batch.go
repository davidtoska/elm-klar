package main

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
)

// The seed's speed (plan S11, "Seed"): one transaction, every statement prepared once
// (stmtCache), rows inserted in multi-row batches (batchInsert), and the secondary indexes of
// the big tables built after the rows are in, not row by row (deferIndexes).

// bulkCache is the page cache of the connection that seeds, in KiB. The default of 2 MiB holds
// a thirtieth of the finished file, so the seed spent a third of its time reading back pages
// it had just written.
const bulkCache = 96 * 1024

// beginBulk starts a transaction on a connection with a large page cache. release rolls back
// what was not committed and hands the connection back with the default cache.
func beginBulk(store *Store) (*sql.Tx, func(), error) {
	ctx := context.Background()
	conn, err := store.db.Conn(ctx)
	if err != nil {
		return nil, nil, err
	}
	if _, err = conn.ExecContext(ctx, fmt.Sprintf("PRAGMA cache_size=-%d", bulkCache)); err != nil {
		conn.Close()
		return nil, nil, err
	}
	tx, err := conn.BeginTx(ctx, nil)
	if err != nil {
		conn.Close()
		return nil, nil, err
	}
	return tx, func() {
		tx.Rollback()
		conn.ExecContext(ctx, "PRAGMA cache_size=-2000")
		conn.Close()
	}, nil
}

// stmtCache is a DB over one transaction that prepares each distinct statement text once.
// A statement text that fails to prepare falls back to the transaction, so the caller sees
// the same error it would have seen without the cache.
type stmtCache struct {
	tx    *sql.Tx
	stmts map[string]*sql.Stmt
}

func newStmtCache(tx *sql.Tx) *stmtCache {
	return &stmtCache{tx: tx, stmts: map[string]*sql.Stmt{}}
}

func (c *stmtCache) stmt(q string) *sql.Stmt {
	if s, ok := c.stmts[q]; ok {
		return s
	}
	s, err := c.tx.Prepare(q)
	if err != nil {
		return nil
	}
	c.stmts[q] = s
	return s
}

func (c *stmtCache) Exec(q string, args ...any) (sql.Result, error) {
	if s := c.stmt(q); s != nil {
		return s.Exec(args...)
	}
	return c.tx.Exec(q, args...)
}

func (c *stmtCache) Query(q string, args ...any) (*sql.Rows, error) {
	if s := c.stmt(q); s != nil {
		return s.Query(args...)
	}
	return c.tx.Query(q, args...)
}

func (c *stmtCache) QueryRow(q string, args ...any) *sql.Row {
	if s := c.stmt(q); s != nil {
		return s.QueryRow(args...)
	}
	return c.tx.QueryRow(q, args...)
}

func (c *stmtCache) Prepare(q string) (*sql.Stmt, error) { return c.tx.Prepare(q) }

// batchInsert collects rows for one table and writes them with multi-row VALUES statements
// of at most chunk rows. Rows reach the database only at flush, so a caller flushes parents
// before children.
type batchInsert struct {
	db     DB
	head   string // "INSERT INTO t(a,b)" (or INSERT OR IGNORE ...)
	cols   int
	chunk  int
	values []any
}

func newBatchInsert(db DB, head string, cols, chunk int) *batchInsert {
	return &batchInsert{db: db, head: head, cols: cols, chunk: chunk}
}

func (b *batchInsert) add(args ...any) { b.values = append(b.values, args...) }

func (b *batchInsert) flush() error {
	per := b.cols * b.chunk
	for len(b.values) > 0 {
		n := len(b.values)
		if n > per {
			n = per
		}
		rows := n / b.cols
		row := "(" + strings.TrimSuffix(strings.Repeat("?,", b.cols), ",") + ")"
		q := b.head + " VALUES " + strings.TrimSuffix(strings.Repeat(row+",", rows), ",")
		if _, err := b.db.Exec(q, b.values[:n]...); err != nil {
			return err
		}
		b.values = b.values[n:]
	}
	b.values = b.values[:0]
	return nil
}

// deferIndexes drops the plain secondary indexes of the given tables and returns the function
// that creates them again, from their stored definitions. Inside one transaction the drop
// and the rebuild are atomic, and building an index once over finished rows is far cheaper
// than keeping twelve of them current through 30 000 inserts and as many updates.
func deferIndexes(db DB, tables ...string) (func() error, error) {
	marks := strings.TrimSuffix(strings.Repeat("?,", len(tables)), ",")
	args := make([]any, len(tables))
	for i, t := range tables {
		args[i] = t
	}
	rows, err := db.Query(fmt.Sprintf(`SELECT name,sql FROM sqlite_master WHERE type='index' AND sql IS NOT NULL AND sql NOT LIKE 'CREATE UNIQUE%%' AND tbl_name IN (%s) ORDER BY rowid`, marks), args...)
	if err != nil {
		return nil, err
	}
	var names, defs []string
	for rows.Next() {
		var name, def string
		if err = rows.Scan(&name, &def); err != nil {
			rows.Close()
			return nil, err
		}
		names, defs = append(names, name), append(defs, def)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for _, name := range names {
		if _, err = db.Exec(`DROP INDEX "` + name + `"`); err != nil {
			return nil, err
		}
	}
	return func() error {
		for _, def := range defs {
			if _, err := db.Exec(def); err != nil {
				return err
			}
		}
		return nil
	}, nil
}
