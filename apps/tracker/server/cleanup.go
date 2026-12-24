package main

import (
	"log"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// How long things are kept that nobody asks for any more.
const (
	trashKept  = 30 * 24 * time.Hour // a deleted issue in the trash
	importKept = 24 * time.Hour      // the rows of a CSV file that was read and never imported
	keyKept    = 24 * time.Hour      // the stored answer of a write, for a repeat with the same key
)

// purgeStep is how many issues one transaction takes: it holds the write lock.
const purgeStep = 100

// cleanUp removes what is older than that. klar forgets old idempotency keys itself when
// something is written; a server nobody writes to is covered here.
func (s *Server) cleanUp() error {
	now := s.now()
	if _, err := s.store.db.Exec(`DELETE FROM klar_idempotency WHERE at<?`, stamp(now.Add(-keyKept))); err != nil {
		return err
	}
	if _, err := s.store.db.Exec(`DELETE FROM imports WHERE state='open' AND created_at<?`, stamp(now.Add(-importKept))); err != nil {
		return err
	}
	for {
		n, err := s.purgeOldTrash(stamp(now.Add(-trashKept)))
		if err != nil || n < purgeStep {
			return err
		}
	}
}

// purgeOldTrash deletes for good at most purgeStep issues that went to the trash before the
// moment, each with its audit row. An issue waits while another one, deleted or not, names it as
// its parent; a child goes first and the parent in the next round.
func (s *Server) purgeOldTrash(before string) (int, error) {
	n := 0
	err := s.app.Run(klar.Job{Actor: "System"}, func(c *Ctx) (any, error) {
		rows, err := c.DB.Query(`SELECT i.id,p.key||'-'||i.number||' '||i.title FROM issues i JOIN projects p ON p.id=i.project
WHERE i.deleted_at<>'' AND i.deleted_at<? AND NOT EXISTS(SELECT 1 FROM issues k WHERE k.parent=i.id) ORDER BY i.deleted_at,i.id LIMIT ?`, before, purgeStep)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		names := map[int64]string{}
		var ids []int64
		for rows.Next() {
			var id int64
			var name string
			if err = rows.Scan(&id, &name); err != nil {
				return nil, err
			}
			ids, names[id] = append(ids, id), name
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
		rows.Close()
		for _, id := range ids {
			if _, err = c.DB.Exec(`DELETE FROM issues WHERE id=?`, id); err != nil {
				return nil, err
			}
			if err = c.Audit("purge", "issue", id, "Deleted for good "+names[id], map[string]any{"reason": "30 days in the trash"}); err != nil {
				return nil, err
			}
		}
		n = len(ids)
		return nil, nil
	})
	return n, err
}

// runCleanup cleans up now and then once every interval until stop is closed.
func (s *Server) runCleanup(every time.Duration, stop <-chan struct{}) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		if err := s.cleanUp(); err != nil {
			log.Printf("clean-up: %v", err)
		}
		select {
		case <-stop:
			return
		case <-t.C:
		}
	}
}
