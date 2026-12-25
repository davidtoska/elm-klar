package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"strings"
	"time"
)

// seedVersion is written to meta.seed_version. A database seeded by other code is never reset by
// startup: with --demo the server prints the reset instruction and exits (checkSeedVersion).
const seedVersion = "7"

// seedConfig is the size of the demo company. Issues is the number of issues including the hand-written
// core; the other numbers follow from it: the full size (30 000 issues) has 90 people, 12 projects,
// 24 months of history and about 330 sprints, every smaller one the small company of 20 people,
// 4 projects and 120 days.
type seedConfig struct{ Issues int }

var (
	fullSeed  = seedConfig{Issues: 30000}
	smallSeed = seedConfig{Issues: 330} // Go and browser tests; 300 left API too few issues for its sprints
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
// The same size and day always produce the same rows. Lives are drawn per issue and replayed in
// time order (seed_history.go), so the activity, sprint membership and day rows agree.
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
	restore := s.quickWrites()
	s.exec(`INSERT INTO workspaces(id,name) VALUES(1,'Northwind Labs')`)
	s.people()
	s.projectSet()
	if s.err == nil {
		s.makeIssues()
	}
	restore()
	if s.err == nil {
		s.finish()
	}
	s.exec(`PRAGMA cache_size=-32768`) // klar's own size again: the connection goes back to the pool
	if s.err != nil {
		return s.err
	}
	return tx.Commit()
}

// quickWrites makes the transaction fit for half a million rows: all of it stays in memory until
// the commit, and the search index and the indexes of the largest tables are built once at the end
// instead of row by row.
// The function it returns builds them again.
func (s *seeder) quickWrites() (restore func()) {
	s.exec(`PRAGMA cache_size=-262144`)
	rows, err := s.tx.Query(`SELECT name,sql FROM sqlite_master WHERE (type='trigger' AND name LIKE '%\_fts\_%' ESCAPE '\')
 OR name IN('activity_at','activity_issue','watchers_user','issue_labels_label')`)
	if err != nil {
		s.err = err
		return func() {}
	}
	defer rows.Close()
	later := map[string]string{}
	for rows.Next() {
		var name, text string
		if err = rows.Scan(&name, &text); err != nil {
			s.err = err
		}
		later[name] = text
	}
	rows.Close()
	for name, text := range later {
		s.exec(`DROP ` + strings.Fields(text)[1] + ` ` + name) // CREATE TRIGGER ..., CREATE INDEX ...
	}
	return func() {
		s.exec(`INSERT INTO issue_fts(issue_fts) VALUES('rebuild')`)
		s.exec(`INSERT INTO comment_fts(comment_fts) VALUES('rebuild')`)
		for _, text := range later {
			s.exec(text)
		}
	}
}

// finish writes what follows from the issues: release links,
// next numbers, saved views, the audit trail of the seed and the version.
func (s *seeder) finish() {
	s.exec(seedReleaseLinks)
	s.exec(seedPlannedRelease)
	for _, p := range s.projects {
		s.exec(`UPDATE projects SET next_number=? WHERE id=?`, p.next, p.id)
	}
	// Not finishRows: its triage backfill would take the queue's issues out of the queue.
	s.exec(derivedProjectColumns)
	// API's next sprint has one person over capacity: the one with the most points gets one less.
	s.exec(`INSERT OR REPLACE INTO sprint_capacity(sprint,user,points)
SELECT i.sprint, i.assignee, sum(i.estimate)-1 FROM issues i
WHERE i.sprint=(SELECT s.id FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key='API' AND s.state='planned' ORDER BY s.start_date LIMIT 1) AND i.assignee IS NOT NULL
GROUP BY i.assignee HAVING sum(i.estimate)>1 ORDER BY sum(i.estimate) DESC, i.assignee LIMIT 1`)
	s.exec(`UPDATE sprints SET capacity=(SELECT sum(points) FROM sprint_capacity WHERE sprint=sprints.id) WHERE EXISTS(SELECT 1 FROM sprint_capacity WHERE sprint=sprints.id)`)
	s.exec(seedCommentCounts)
	s.attachments()
	// The roadmap's epic that is ahead of its due date: issues closed in the last weeks are its children
	// and it is due in eleven weeks.
	var ahead int64
	if s.tx.QueryRow(`SELECT e.id FROM issues e JOIN projects p ON p.id=e.project JOIN workflow_statuses w ON w.project=e.project AND w.key=e.status
 WHERE p.key='WEB' AND e.type='epic' AND w.category<>'done' AND e.number>18 AND e.due_date>? ORDER BY e.id LIMIT 1`, ymd(s.today)).Scan(&ahead) == nil {
		s.exec(`UPDATE issues SET due_date=? WHERE id=?`, ymd(s.today.AddDate(0, 0, 77)), ahead)
		s.exec(`UPDATE issues SET parent=? WHERE id IN (SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.type<>'epic' AND i.parent IS NULL AND i.number>18
 AND i.closed_at>? ORDER BY i.closed_at DESC, i.id LIMIT 12)`, ahead, stamp(s.today.AddDate(0, 0, -40)))
	}
	ada, mia := s.who("ada@northwind.test"), s.who("mia@northwind.test")
	created := stamp(at(s.today.AddDate(0, 0, -1), 9, 0))
	s.exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,?,'My open WEB bugs','{"project":"WEB","assignee":"me","type":"bug","category":"open"}',0,?)`, mia, s.byKey["WEB"].id, created)
	s.exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'Urgent and open','{"priority":"urgent","category":"open"}',1,?)`, ada, created)
	s.exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'Unassigned backlog','{"assignee":"none","sprint":"none","category":"open"}',1,?)`, ada, created)
	s.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,?,'Ada Nilsen','seed','workspace',1,?,'{"method":"SEED","path":""}')`, created, ada, fmt.Sprintf("Seeded %d issues", len(s.issues)))
	s.exec(`INSERT OR REPLACE INTO meta(key,value) VALUES('seed_version',?)`, seedVersion)
	s.exec(`INSERT OR REPLACE INTO meta(key,value) VALUES('zone','Europe/Oslo')`)
}
