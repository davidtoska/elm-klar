package main

import (
	"database/sql"
	"strings"
)

// rowInserter writes many rows of one table, `batch` rows to a statement. The statement is parsed once
// and used again: for the points of a simulation step the parsing used to cost more than the writing.
// The rows that are left when the caller calls flush go in a statement of their own size.
type rowInserter struct {
	tx      DB
	head    string // INSERT INTO ... VALUES
	tuple   string
	tail    string // an ON CONFLICT clause, or nothing
	batch   int
	pending []any
	rows    int
	full    *sql.Stmt
}

func newRowInserter(tx DB, head string, columns int) *rowInserter {
	return &rowInserter{tx: tx, head: head, tuple: "(" + placeholders(columns) + ")", batch: 100}
}

// newPointInserter writes metric points, over the ones that are there. A step writes two for each series
// (210 in the small seed, 448 in the full), so its batch is small.
func newPointInserter(tx DB) *rowInserter {
	r := newRowInserter(tx, `INSERT INTO metric_points(series_id,tier,ts,value,peak) VALUES `, 5)
	r.tail = ` ON CONFLICT(series_id,tier,ts) DO UPDATE SET value=excluded.value, peak=excluded.peak`
	r.batch = 30
	return r
}

func (r *rowInserter) query(rows int) string {
	return r.head + strings.TrimSuffix(strings.Repeat(r.tuple+",", rows), ",") + r.tail
}

func (r *rowInserter) add(values ...any) error {
	r.pending = append(r.pending, values...)
	r.rows++
	if r.rows < r.batch {
		return nil
	}
	if r.full == nil {
		db, ok := r.tx.(interface {
			Prepare(query string) (*sql.Stmt, error)
		})
		if !ok { // a transaction that cannot prepare still writes
			_, err := r.tx.Exec(r.query(r.rows), r.pending...)
			r.pending, r.rows = r.pending[:0], 0
			return err
		}
		var err error
		if r.full, err = db.Prepare(r.query(r.batch)); err != nil {
			return err
		}
	}
	_, err := r.full.Exec(r.pending...)
	r.pending, r.rows = r.pending[:0], 0
	return err
}

// flush writes the rows that are left and gives the statement back.
func (r *rowInserter) flush() error {
	if r.full != nil {
		err := r.full.Close()
		r.full = nil
		if err != nil {
			return err
		}
	}
	if r.rows == 0 {
		return nil
	}
	_, err := r.tx.Exec(r.query(r.rows), r.pending...)
	r.pending, r.rows = r.pending[:0], 0
	return err
}
