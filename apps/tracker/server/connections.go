package main

import (
	"context"
	"database/sql"
)

// poolSize is the number of connections klar opens at most.
const poolSize = 4

const pageCache = "PRAGMA cache_size=-32768" // KiB: 32 MB for each connection

// warmPool gives every connection of the pool a page cache that holds the tables a list reads.
// KLAR-GO GAP: klar opens the database with SQLite's own 2 MB a connection and keeps two of its four
// connections idle, so a list over 30 000 issues read the file again for every request: the count
// alone took 350 ms, and takes 40 ms with this.
func warmPool(db *sql.DB) error {
	db.SetMaxIdleConns(poolSize)
	ctx := context.Background()
	var held []*sql.Conn
	defer func() {
		for _, c := range held {
			_ = c.Close() // back to the pool, with its cache
		}
	}()
	for range poolSize {
		c, err := db.Conn(ctx)
		if err != nil {
			return err
		}
		held = append(held, c)
		if _, err = c.ExecContext(ctx, pageCache); err != nil {
			return err
		}
	}
	return nil
}
