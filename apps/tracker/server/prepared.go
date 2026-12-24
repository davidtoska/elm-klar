package main

import (
	"database/sql"
	"fmt"
)

// preparedDB runs each statement text through one prepared statement. A bulk change runs the same
// eight statements for each of up to 5 000 issues, and SQLite spends most of a short statement on
// reading its text. KLAR-GO GAP: Ctx.DB prepares every call anew.
type preparedDB struct {
	db interface {
		DB
		Prepare(string) (*sql.Stmt, error)
	}
	texts map[string]*sql.Stmt
}

// prepareAll makes c.DB prepare each text once; call the function it returns when the work is done.
func prepareAll(c *Ctx) (done func(), err error) {
	db, ok := c.DB.(interface {
		DB
		Prepare(string) (*sql.Stmt, error)
	})
	if !ok {
		return nil, fmt.Errorf("%T cannot prepare statements", c.DB)
	}
	p := &preparedDB{db: db, texts: map[string]*sql.Stmt{}}
	before := c.DB
	c.DB = p
	return func() {
		c.DB = before
		for _, s := range p.texts {
			_ = s.Close()
		}
	}, nil
}

func (p *preparedDB) statement(text string) (*sql.Stmt, error) {
	if s, ok := p.texts[text]; ok {
		return s, nil
	}
	s, err := p.db.Prepare(text)
	if err == nil {
		p.texts[text] = s
	}
	return s, err
}

func (p *preparedDB) Exec(text string, args ...any) (sql.Result, error) {
	s, err := p.statement(text)
	if err != nil {
		return nil, err
	}
	return s.Exec(args...)
}

func (p *preparedDB) Query(text string, args ...any) (*sql.Rows, error) {
	s, err := p.statement(text)
	if err != nil {
		return nil, err
	}
	return s.Query(args...)
}

func (p *preparedDB) QueryRow(text string, args ...any) *sql.Row {
	s, err := p.statement(text)
	if err != nil {
		return p.db.QueryRow(text, args...) // the row carries the same error
	}
	return s.QueryRow(args...)
}
