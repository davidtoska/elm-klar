package main

import (
	"strings"
	"testing"
	"time"
)

// moments that may lie ahead: ends, deadlines and the next try.
var aheadColumns = map[string]bool{
	"tenants.support_access_until": true, "tenants.trial_ends_at": true, "tenants.delete_after": true,
	"sessions.expires_at": true, "klar_sessions.expires_at": true, "invitations.expires_at": true,
	"impersonations.ends_at": true, "api_keys.expires_at": true, "api_keys.grace_ends_at": true,
	"deliveries.next_attempt_at": true, "webhook_endpoints.old_secret_until": true, "sso_connections.cert_not_after": true,
	"klar_replays.expires_at": true,
}

// Nothing in the demo data has happened later than the start of the seed's day (console-f1-8).
func TestSeedHasNoMomentsAhead(t *testing.T) {
	ts := seedFresh(t, testToday, smallSeed)
	limit := stamp(testToday)
	seen := 0
	for _, table := range ts.tables() {
		if table == "schema_migrations" {
			continue
		}
		rows, err := ts.store.db.Query(`SELECT name FROM pragma_table_info(?) WHERE type='TEXT'`, table)
		if err != nil {
			t.Fatal(err)
		}
		var columns []string
		for rows.Next() {
			var name string
			if err := rows.Scan(&name); err != nil {
				t.Fatal(err)
			}
			columns = append(columns, name)
		}
		_ = rows.Close()
		for _, column := range columns {
			if (column != "at" && !strings.HasSuffix(column, "_at") && !strings.HasSuffix(column, "_until") && !strings.HasSuffix(column, "_after")) || aheadColumns[table+"."+column] {
				continue
			}
			seen++
			if n := ts.one(`SELECT COUNT(*) FROM `+table+` WHERE `+column+`>?`, limit); n > 0 {
				t.Errorf("%s.%s: %d rows later than %s", table, column, n, limit)
			}
		}
	}
	if seen < 25 {
		t.Errorf("only %d columns were read", seen)
	}
}

// The versions of a flag are in time order, inside the life of the flag (console-f1-8).
func TestSeedFlagVersionsAreInOrder(t *testing.T) {
	ts := seedFresh(t, testToday, smallSeed)
	if n := ts.one(`SELECT COUNT(*) FROM flag_versions a JOIN flag_versions b ON b.flag_id=a.flag_id AND b.env=a.env AND b.n=a.n+1 WHERE b.at<=a.at`); n != 0 {
		t.Errorf("%d versions are not later than the one before", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM flag_versions v JOIN flags f ON f.id=v.flag_id WHERE v.at<f.created_at OR v.at>COALESCE(f.archived_at,'9999')`); n != 0 {
		t.Errorf("%d versions lie outside the life of their flag", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM flag_envs e WHERE e.updated_at<>(SELECT MAX(at) FROM flag_versions v WHERE v.flag_id=e.flag_id AND v.env=e.env)`); n != 0 {
		t.Errorf("%d environments were not last changed by their last version", n)
	}
}

// A time drawn on the seed's own day falls on the day before.
func TestSeedTimeOfDay(t *testing.T) {
	g := &gen{rng: areaRand(1), today: testToday}
	for back := 0; back < 3; back++ {
		if at := g.at(g.day(back)); at.After(testToday) || at.Before(testToday.AddDate(0, 0, -back-1)) {
			t.Errorf("%d days back: %s", back, at.Format(time.RFC3339))
		}
	}
}
