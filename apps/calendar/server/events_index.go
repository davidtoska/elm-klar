package main

// Mirror calendars and the indexing of what is stored already (N6a): the second half of
// events_repo.go, which has the rules both follow.

import (
	"database/sql"
	"encoding/json"
	"sort"
)

// Mirror (Google) calendars: raw records, written by the sync, indexed by putMirror.

func putMirrorRecord(tx *sql.Tx, calID, id string, ev object) error {
	raw, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	_, err = tx.Exec("INSERT INTO events(calendar_id,id,record) VALUES(?,?,?) ON CONFLICT(calendar_id,id) DO UPDATE SET record=excluded.record", calID, id, string(raw))
	return err
}

func deleteMirrorExceptions(tx *sql.Tx, calID, masterID string) error {
	_, err := tx.Exec("DELETE FROM events WHERE calendar_id=? AND json_extract(record,'$.recurringEventId')=?", calID, masterID)
	return err
}

func calendarByID(tx *sql.Tx, id string) (*calendar, error) {
	var raw string
	if err := tx.QueryRow("SELECT record FROM calendars WHERE id=?", id).Scan(&raw); err != nil {
		return nil, err
	}
	var c calendar
	if err := json.Unmarshal([]byte(raw), &c); err != nil {
		return nil, err
	}
	return &c, nil
}

// putMirror rewrites the columns and occurrences of an external calendar from its projection
// (exceptions become EXDATEs of the master and rows of their own).
func putMirror(tx *sql.Tx, calID string) error {
	c, err := calendarByID(tx, calID)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	if c.Events, err = eventRecords(tx, calID); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM occurrences WHERE calendar_id=?", calID); err != nil {
		return err
	}
	projected := googleProjection(c)
	ids := make([]string, 0, len(projected))
	for id := range projected {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		ev := projected[id]
		if err = writeColumns(tx, c, id, ev); err != nil {
			return err
		}
		if str(ev["status"]) == "cancelled" {
			continue
		}
		if err = writeOccurrences(tx, c, id, ev); err != nil {
			return err
		}
	}
	return nil
}

// eachLocalEvent calls fn for every event of a local calendar; external calendars are
// listed in mirrors. Records are read fully before fn runs (fn writes).
func eachLocalEvent(tx *sql.Tx, fn func(c *calendar, id string, ev object) error) (mirrors []string, err error) {
	rows, err := tx.Query("SELECT id,record FROM calendars ORDER BY id")
	if err != nil {
		return nil, err
	}
	cals := map[string]*calendar{}
	for rows.Next() {
		var id, raw string
		if err = rows.Scan(&id, &raw); err != nil {
			rows.Close()
			return nil, err
		}
		var c calendar
		if err = json.Unmarshal([]byte(raw), &c); err != nil {
			rows.Close()
			return nil, err
		}
		cals[id] = &c
		if c.External {
			mirrors = append(mirrors, id)
		}
	}
	rows.Close()
	type row struct {
		cal, id string
		ev      object
	}
	var all []row
	if rows, err = tx.Query("SELECT calendar_id,id,record FROM events ORDER BY calendar_id,id"); err != nil {
		return nil, err
	}
	for rows.Next() {
		var r row
		var raw string
		if err = rows.Scan(&r.cal, &r.id, &raw); err == nil {
			err = json.Unmarshal([]byte(raw), &r.ev)
		}
		if err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, r)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for _, r := range all {
		c := cals[r.cal]
		if c == nil || c.External {
			continue
		}
		if err = fn(c, r.id, r.ev); err != nil {
			return nil, err
		}
	}
	return mirrors, nil
}

// reindexCalendar rewrites the columns and occurrences of one calendar's events (after its
// zone changed: floating times are read in that zone).
func reindexCalendar(tx *sql.Tx, c *calendar) error {
	if c.External {
		return putMirror(tx, c.ID)
	}
	records, err := eventRecords(tx, c.ID)
	if err != nil {
		return err
	}
	ids := make([]string, 0, len(records))
	for id := range records {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		if err = writeColumns(tx, c, id, records[id]); err == nil {
			err = rewriteOccurrences(tx, c, id, records[id])
		}
		if err != nil {
			return err
		}
	}
	return nil
}

// The backfills of the three N6a migrations.

func backfillEventColumns(tx *sql.Tx) error {
	_, err := eachLocalEvent(tx, func(c *calendar, id string, ev object) error { return writeColumns(tx, c, id, ev) })
	return err
}

func backfillAttendees(tx *sql.Tx) error {
	_, err := eachLocalEvent(tx, func(c *calendar, id string, ev object) error { return writeAttendees(tx, c, id, ev) })
	return err
}

func writeAllOccurrences(tx *sql.Tx) error {
	mirrors, err := eachLocalEvent(tx, func(c *calendar, id string, ev object) error { return writeOccurrences(tx, c, id, ev) })
	if err != nil {
		return err
	}
	for _, id := range mirrors {
		if err = putMirror(tx, id); err != nil {
			return err
		}
	}
	return nil
}
