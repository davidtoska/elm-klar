package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"net/url"
	"time"
)

// Moved out of google.go without change: the poller, the sync and the projection.

func (a *application) pollGoogle(ctx context.Context) {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			job, cancel := context.WithTimeout(ctx, 45*time.Second)
			a.syncGoogleDue(job, "")
			cancel()
		}
	}
}
func (a *application) syncGoogleDue(ctx context.Context, email string) error {
	rows, err := a.store.db.Query(`SELECT s.email,s.remote_id FROM google_streams s JOIN google_accounts a ON a.email=s.email WHERE s.next_sync<=? AND s.lease<=? AND (?='' OR s.email=?) ORDER BY s.next_sync LIMIT 8`, unixNow(), unixNow(), email, email)
	if err != nil {
		return err
	}
	keys := [][2]string{}
	for rows.Next() {
		var e, r string
		if err = rows.Scan(&e, &r); err != nil {
			rows.Close()
			return err
		}
		keys = append(keys, [2]string{e, r})
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	for _, key := range keys {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if err = a.syncGoogle(ctx, key[0], key[1]); err != nil {
			return err
		}
	}
	return nil
}
func (a *application) syncGoogle(ctx context.Context, email, remote string) (resultErr error) {
	// Lease protects against duplicate browser requests and multiple server processes.
	lease := unixNow() + 90
	res, err := a.store.db.Exec("UPDATE google_streams SET lease=? WHERE email=? AND remote_id=? AND lease<=? AND next_sync<=?", lease, email, remote, unixNow(), unixNow())
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n != 1 {
		return nil
	}
	defer func() {
		if resultErr != nil {
			a.store.db.Exec("UPDATE google_streams SET lease=0,failures=failures+1,error='Local synchronization failed; previous data retained',next_sync=? WHERE email=? AND remote_id=? AND lease=?", unixNow()+60, email, remote, lease)
		}
	}()
	g := googleStream{Email: email, Remote: remote}
	err = a.store.db.QueryRow(`SELECT s.local_id,s.summary,s.cursor,s.failures,a.mode,a.credentials,a.revision,a.fault FROM google_streams s JOIN google_accounts a ON a.email=s.email WHERE s.email=? AND s.remote_id=?`, email, remote).Scan(&g.Local, &g.Summary, &g.Cursor, &g.Failures, &g.Mode, &g.Credentials, &g.Revision, &g.Fault)
	if err != nil {
		return err
	}
	original := g.Cursor
	items := []object{}
	page := ""
	reset := original == ""
	cursor := ""
	var fetchErr error
	for pages := 0; pages < 1000; pages++ {
		v := url.Values{"maxResults": {"2500"}, "showDeleted": {"true"}}
		if g.Cursor != "" {
			v.Set("syncToken", g.Cursor)
		}
		if page != "" {
			v.Set("pageToken", page)
		}
		var data object
		data, fetchErr = a.googleGet(ctx, &g, "/calendars/"+url.PathEscape(remote)+"/events", v)
		var failure *googleFailure
		if errors.As(fetchErr, &failure) && failure.Code == 410 && !reset {
			g.Cursor = ""
			reset = true
			page = ""
			items = nil
			continue
		}
		if fetchErr != nil {
			break
		}
		items = append(items, objects(data["items"])...)
		if len(items) > 50000 {
			fetchErr = errors.New("Calendar exceeds the 50,000-record safety limit; previous data retained")
			break
		}
		page = str(data["nextPageToken"])
		if page == "" {
			cursor = str(data["nextSyncToken"])
			if cursor == "" {
				fetchErr = errors.New("Google returned no final sync token")
			}
			break
		}
	}
	if fetchErr == nil && cursor == "" {
		fetchErr = errors.New("Google pagination exceeded the safety limit")
	}
	if fetchErr != nil {
		failures := g.Failures + 1
		power := failures
		if power > 7 {
			power = 7
		}
		delay := int64(15 * (1 << power))
		var f *googleFailure
		if errors.As(fetchErr, &f) && f.Retry > delay {
			delay = f.Retry
		}
		if delay > 86400 {
			delay = 86400
		}
		var jitter [1]byte
		rand.Read(jitter[:])
		delay += int64(jitter[0] % 16)
		_, err = a.store.db.Exec("UPDATE google_streams SET failures=?,error=?,next_sync=?,lease=0 WHERE email=? AND remote_id=? AND lease=?", failures, fetchErr.Error(), unixNow()+delay, email, remote, lease)
		return err
	}
	tx, err := a.store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var current, local string
	var currentLease int64
	if err = tx.QueryRow("SELECT cursor,local_id,lease FROM google_streams WHERE email=? AND remote_id=?", email, remote).Scan(&current, &local, &currentLease); err != nil {
		return nil
	}
	if current != original || local != g.Local || currentLease != lease {
		return nil
	}
	if reset {
		if _, err = tx.Exec("DELETE FROM events WHERE calendar_id=?", local); err != nil {
			return err
		}
	}
	deletedMasters := []string{}
	for _, ev := range items {
		id := str(ev["id"])
		if id == "" {
			return errors.New("Google event has no id; batch rolled back")
		}
		// Keep recurring cancellation tombstones: the Elm recurrence engine needs them.
		if str(ev["status"]) == "cancelled" && str(ev["recurringEventId"]) == "" {
			_, err = tx.Exec("DELETE FROM events WHERE calendar_id=? AND id=?", local, id)
			deletedMasters = append(deletedMasters, id)
		} else {
			raw, _ := json.Marshal(ev)
			_, err = tx.Exec("INSERT INTO events VALUES(?,?,?) ON CONFLICT(calendar_id,id) DO UPDATE SET record=excluded.record", local, id, string(raw))
		}
		if err != nil {
			return err
		}
	}
	for _, id := range deletedMasters {
		if _, err = tx.Exec("DELETE FROM events WHERE calendar_id=? AND json_extract(record,'$.recurringEventId')=?", local, id); err != nil {
			return err
		}
	}
	var jitter [1]byte
	rand.Read(jitter[:])
	_, err = tx.Exec("UPDATE google_streams SET cursor=?,last_sync=?,next_sync=?,failures=0,error='',lease=0 WHERE email=? AND remote_id=?", cursor, unixNow(), unixNow()+120+int64(jitter[0]%61), email, remote)
	if err != nil {
		return err
	}
	return tx.Commit()
}

// The local Elm event decoder consumes recurrence rules and standalone events.
// Project Google exceptions into EXDATEs without ever altering stored source data:
// incremental changes and reinstated instances must remain reversible.
func googleProjection(c *calendar) map[string]object {
	result := map[string]object{}
	for id, ev := range c.Events {
		result[id] = copyObject(ev)
	}
	for _, ev := range c.Events {
		parent := str(ev["recurringEventId"])
		if parent == "" {
			continue
		}
		master := result[parent]
		if master == nil || len(obj(ev["originalStartTime"])) == 0 {
			continue
		}
		rule := exdate(obj(ev["originalStartTime"]), master, c)
		rules := stringsOf(master["recurrence"])
		exists := false
		for _, previous := range rules {
			if previous == rule {
				exists = true
			}
		}
		if !exists {
			master["recurrence"] = append(rules, rule)
		}
	}
	return result
}
