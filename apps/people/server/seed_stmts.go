package main

import "database/sql"

// stmtCache is a DB over a transaction that prepares each distinct statement once.
// The seed runs the same few statements tens of thousands of times; parsing them
// each time was most of its run time.
type stmtCache struct {
	tx    *sql.Tx
	stmts map[string]*sql.Stmt
}

func newStmtCache(tx *sql.Tx) *stmtCache {
	return &stmtCache{tx: tx, stmts: map[string]*sql.Stmt{}}
}

func (c *stmtCache) stmt(query string) (*sql.Stmt, error) {
	if s, ok := c.stmts[query]; ok {
		return s, nil
	}
	s, err := c.tx.Prepare(query)
	if err != nil {
		return nil, err
	}
	c.stmts[query] = s
	return s, nil
}

func (c *stmtCache) Exec(query string, args ...any) (sql.Result, error) {
	s, err := c.stmt(query)
	if err != nil {
		return nil, err
	}
	return s.Exec(args...)
}

func (c *stmtCache) Query(query string, args ...any) (*sql.Rows, error) {
	s, err := c.stmt(query)
	if err != nil {
		return nil, err
	}
	return s.Query(args...)
}

func (c *stmtCache) QueryRow(query string, args ...any) *sql.Row {
	// A failed prepare is reported by the plain path, which returns the error in the Row.
	s, err := c.stmt(query)
	if err != nil {
		return c.tx.QueryRow(query, args...)
	}
	return s.QueryRow(args...)
}

func (c *stmtCache) Close() {
	for _, s := range c.stmts {
		s.Close()
	}
}
