package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"time"
)

// seedVersion is written to meta.seed_version. A database seeded by other code is never reset by
// startup: with --demo the server prints the reset instruction and exits (checkSeedVersion).
const seedVersion = "2"

// seedConfig is the size of the demo company. Issues is the number of issues including the hand-written
// core; the other numbers follow from it: the full size (30 000 issues) has 90 people, 12 projects,
// 24 months of history and about 330 sprints, every smaller one the small company of 20 people,
// 4 projects and 120 days.
type seedConfig struct{ Issues int }

var (
	fullSeed  = seedConfig{Issues: 30000}
	smallSeed = seedConfig{Issues: 300} // Go and browser tests
)

func (c seedConfig) full() bool         { return c.Issues >= 2000 }
func (c seedConfig) users() int         { return pick(c.full(), 90, 20) }
func (c seedConfig) closedSprints() int { return pick(c.full(), 44, 8) }
func (c seedConfig) window() int        { return pick(c.full(), 730, 120) }
func (c seedConfig) untriaged() int     { return min(40, c.Issues/6) }

// commentsPerThousand is how many of 1 000 issues get a thread of one to four comments.
func (c seedConfig) commentsPerThousand() int { return pick(c.full(), 600, 200) }

func (c seedConfig) releasesFor(key string) int {
	if !c.full() {
		return pick(key == "WEB" || key == "API", 3, 0)
	}
	switch key {
	case "INF", "SEC":
		return 1
	case "SUP", "LAB", "LEG":
		return 0
	}
	return 14
}

func pick[T any](cond bool, a, b T) T {
	if cond {
		return a
	}
	return b
}

func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }
func ymd(t time.Time) string   { return t.Format("2006-01-02") }

// at is the instant of a calendar day at a wall-clock time in Oslo.
func at(d time.Time, h, m int) time.Time {
	return time.Date(d.Year(), d.Month(), d.Day(), h, m, 0, 0, oslo)
}

// osloMidnight is the start of the Oslo calendar day of an instant.
func osloMidnight(t time.Time) time.Time {
	t = t.In(oslo)
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, oslo)
}

// seeder holds what the parts of the seed share. One transaction, one generator, no clock but today.
type seeder struct {
	tx       *sql.Tx
	err      error
	rng      *rand.Rand
	cfg      seedConfig
	today    time.Time // midnight in Oslo
	now      time.Time // the latest moment a seeded event may have: 07:00 on today
	start    time.Time // the first day of the history window
	text     *textGen
	users    []*seedUser
	byEmail  map[string]*seedUser
	staff    []int64
	byKey    map[string]*seedProject
	projects []*seedProject
	issues   []*seedIssue
}

func (s *seeder) exec(q string, args ...any) int64 {
	if s.err != nil {
		return 0
	}
	res, err := s.tx.Exec(q, args...)
	if err != nil {
		s.err = fmt.Errorf("%s: %w", q[:min(len(q), 48)], err)
		return 0
	}
	id, _ := res.LastInsertId()
	return id
}

func (s *seeder) monday() time.Time {
	d := s.today
	for d.Weekday() != time.Monday {
		d = d.AddDate(0, 0, -1)
	}
	return d
}

func (s *seeder) lastWorkingDay() time.Time {
	d := s.today.AddDate(0, 0, -1)
	for d.Weekday() == time.Saturday || d.Weekday() == time.Sunday {
		d = d.AddDate(0, 0, -1)
	}
	return d
}

// seed fills an empty database with the deterministic company of the tests' fixed day (16 Dec 2026).
func (s *Store) seed(cfg seedConfig) error {
	return seedDemo(s, time.Date(2026, 12, 16, 0, 0, 0, 0, oslo), cfg)
}

// checkSeedVersion refuses a database that holds data seeded by other code.
func (s *Store) checkSeedVersion() error {
	var n int
	if err := s.db.QueryRow(`SELECT count(*) FROM workspaces`).Scan(&n); err != nil || n == 0 {
		return err
	}
	var v string
	_ = s.db.QueryRow(`SELECT value FROM meta WHERE key='seed_version'`).Scan(&v)
	if v != seedVersion {
		return fmt.Errorf("the demo database was seeded by older code (seed version %q, this build %q): run node scripts/run.mjs --reset-demo to delete data/tracker.sqlite and seed again", v, seedVersion)
	}
	return nil
}

// seedDemo fills an empty database with the demo company, relative to today (the Oslo date).
// The same size and day always produce the same rows. Final states are drawn directly; the
// replayed history of part 2 replaces the activity rows later.
func seedDemo(store *Store, today time.Time, cfg seedConfig) error {
	var n int
	if err := store.db.QueryRow(`SELECT count(*) FROM workspaces`).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return nil
	}
	rng := rand.New(rand.NewPCG(20260101, 7))
	day := osloMidnight(today)
	s := &seeder{rng: rng, cfg: cfg, today: day, now: at(day, 7, 0), start: day.AddDate(0, 0, -cfg.window()),
		byEmail: map[string]*seedUser{}, byKey: map[string]*seedProject{}}
	s.text = newTextGen(rng, 3)
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	s.tx = tx
	s.exec(`INSERT INTO workspaces(id,name) VALUES(1,'Northwind Labs')`)
	s.people()
	s.projectSet()
	if s.err == nil {
		s.makeIssues()
	}
	if s.err == nil {
		s.finish()
	}
	if s.err != nil {
		return s.err
	}
	return tx.Commit()
}

// finish writes what follows from the issues: sprint membership and totals, release links,
// next numbers, saved views, the audit trail of the seed and the version.
func (s *seeder) finish() {
	s.exec(`INSERT INTO sprint_issues(sprint,issue,added_at,removed_at,committed,outcome,points_at_start,points_at_end)
SELECT i.sprint, i.id, CASE WHEN sp.started_at<>'' AND sp.started_at>i.created_at THEN sp.started_at ELSE i.created_at END, '',
 CASE WHEN sp.state<>'planned' THEN 1 ELSE 0 END, CASE WHEN sp.state='closed' THEN 'completed' ELSE '' END, i.estimate, CASE WHEN sp.state='closed' THEN i.estimate ELSE 0 END
FROM issues i JOIN sprints sp ON sp.id=i.sprint WHERE i.deleted_at=''`)
	s.exec(`UPDATE sprints SET
 committed_points=COALESCE((SELECT sum(estimate) FROM issues WHERE sprint=sprints.id AND deleted_at = ''),0),
 committed_issues=(SELECT count(*) FROM issues WHERE sprint=sprints.id AND deleted_at = ''),
 completed_points=COALESCE((SELECT sum(i.estimate) FROM issues i WHERE i.sprint=sprints.id AND i.deleted_at = '' AND i.closed_at<>''),0)
 WHERE state<>'planned'`)
	s.exec(`UPDATE issues SET release=(SELECT r.id FROM releases r WHERE r.project=issues.project AND r.target_date>=substr(issues.closed_at,1,10) ORDER BY r.target_date LIMIT 1) WHERE closed_at<>'' AND type<>'epic' AND id%2=0`)
	for _, p := range s.projects {
		s.exec(`UPDATE projects SET next_number=? WHERE id=?`, p.next, p.id)
	}
	// Not finishRows: its triage backfill would take the queue's issues out of the queue.
	s.exec(derivedProjectColumns)
	s.exec(`UPDATE issues SET comment_count=(SELECT count(*) FROM comments WHERE comments.issue=issues.id)`)
	ada, mia := s.who("ada@northwind.test"), s.who("mia@northwind.test")
	created := stamp(at(s.today.AddDate(0, 0, -1), 9, 0))
	s.exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'My open bugs','{"assignee":"me","type":"bug","open":"1"}',0,?)`, mia, created)
	s.exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'Urgent and open','{"priority":"urgent","open":"1"}',1,?)`, ada, created)
	s.exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'Unassigned backlog','{"assignee":"none","sprint":"none","open":"1"}',1,?)`, ada, created)
	s.exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,?,'Ada Nilsen','SEED','','seed','workspace',1,?)`, created, ada, fmt.Sprintf("Seeded %d issues", len(s.issues)))
	s.exec(`INSERT OR REPLACE INTO meta(key,value) VALUES('seed_version',?)`, seedVersion)
	s.exec(`INSERT OR REPLACE INTO meta(key,value) VALUES('zone','Europe/Oslo')`)
}
