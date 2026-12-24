package main

import (
	"database/sql"
	"os"
	"testing"
)

// What must hold on any database the simulator has worked on (plan 3.1 and 9). Each query counts the rows that
// break it.
var simulationInvariants = []struct{ name, query string }{
	{"L1: a log line is never older than the line before it",
		`SELECT COUNT(*) FROM (SELECT ts, LAG(ts) OVER (ORDER BY id) AS before FROM logs) WHERE before>ts`},
	{"L2: the rollup counts the kept lines of each whole bucket",
		`WITH ends AS (SELECT (MIN(ts)/300000+1)*300 AS lo, MAX(ts)/300000*300 AS hi FROM logs),
		 kept AS (SELECT ts/300000*300 AS bucket, service_id, level, COUNT(*) AS n FROM logs GROUP BY 1,2,3),
		 both AS (SELECT bucket,service_id,level,n FROM kept UNION ALL SELECT bucket,service_id,level,-n FROM log_rollup)
		 SELECT COUNT(*) FROM (SELECT SUM(n) AS d FROM both, ends WHERE bucket>=lo AND bucket<hi GROUP BY bucket,service_id,level HAVING d<>0)`},
	{"O1: two overrides of one schedule never overlap",
		`SELECT COUNT(*) FROM overrides a JOIN overrides b ON a.schedule_id=b.schedule_id AND a.id<b.id AND a.starts_at<b.ends_at AND b.starts_at<a.ends_at`},
	{"a rule does not fire twice for a service without an end between",
		`SELECT COUNT(*) FROM (SELECT to_state, LAG(to_state) OVER (PARTITION BY rule_id,service_id ORDER BY at,id) AS before FROM alert_events) WHERE to_state='firing' AND before='firing'`},
	{"a triggered incident has a next escalation or has run out of levels",
		`SELECT COUNT(*) FROM incidents WHERE status='triggered' AND next_escalation_at IS NULL AND escalation_level>0 AND NOT EXISTS(SELECT 1 FROM incident_events e WHERE e.incident_id=incidents.id AND e.body_md LIKE 'No level%')`},
	{"only a triggered incident escalates",
		`SELECT COUNT(*) FROM incidents WHERE status<>'triggered' AND next_escalation_at IS NOT NULL`},
	{"an incident is opened, acknowledged and resolved in that order",
		`SELECT COUNT(*) FROM incidents WHERE resolved_at IS NOT NULL AND (acked_at>resolved_at OR opened_at>acked_at)`},
	{"one incident at most for a fault episode",
		`SELECT COUNT(*) FROM (SELECT episode_id FROM incidents WHERE episode_id IS NOT NULL AND source='alert' AND merged_into_id IS NULL GROUP BY episode_id HAVING COUNT(*)>1)`},
}

func checkInvariants(t *testing.T, db *sql.DB) {
	t.Helper()
	for _, inv := range simulationInvariants {
		var n int
		if err := db.QueryRow(inv.query).Scan(&n); err != nil {
			t.Fatalf("%s: %v", inv.name, err)
		}
		if n != 0 {
			t.Errorf("broken %d times: %s", n, inv.name)
		}
	}
}

// TestInvariantsOfDatabase checks a database the server has run on, for example half an hour of --simulate:
//
//	PULSE_CHECK_DB=<file> go test ./server -run TestInvariantsOfDatabase -count=1 -v
func TestInvariantsOfDatabase(t *testing.T) {
	file := os.Getenv("PULSE_CHECK_DB")
	if file == "" {
		t.Skip("set PULSE_CHECK_DB to a database file")
	}
	if _, err := os.Stat(file); err != nil {
		t.Fatal(err)
	}
	store, err := openStore(file)
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	checkInvariants(t, store.db)
	for _, q := range []string{
		`SELECT 'incidents opened in the last 30 minutes of the clock', COUNT(*) FROM incidents WHERE opened_at>=(SELECT strftime('%Y-%m-%dT%H:%M:%SZ',MAX(ts)/1000-1800,'unixepoch') FROM logs)`,
		`SELECT 'incidents resolved in them', COUNT(*) FROM incidents WHERE resolved_at>=(SELECT strftime('%Y-%m-%dT%H:%M:%SZ',MAX(ts)/1000-1800,'unixepoch') FROM logs)`,
		`SELECT 'log lines written in them', COUNT(*) FROM logs WHERE ts>=(SELECT MAX(ts)-1800000 FROM logs)`,
	} {
		var what string
		var n int
		if err := store.db.QueryRow(q).Scan(&what, &n); err != nil {
			t.Fatal(err)
		}
		t.Logf("%s: %d", what, n)
	}
}
