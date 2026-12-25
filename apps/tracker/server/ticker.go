package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/davidtoska/elm-klar/klar-go"
)

// Simulated activity (COMMON 1.17, plan section 6). One step is one event a real company has:
// a customer request, an accept, a status move by the assignee, an assignment, a comment. A step
// is one klar.App.Run as "System" (one transaction, rolled back on an error): it writes its own rows
// and one audit row (c.Audit) whose key is sim-<unique> and whose detail names the acting person.
//
// Spared: demo fixtures, issues a real session changed in the last ten minutes, WEB's "In review",
// planned sprints, issues of the demo people, epics. It starts no sprint and closes none, and it
// notifies only for assignment and mention, a person at most once in 90 seconds.

// fixtureWhere is the SQL condition (aliases p, i) that is true for a demo fixture issue.
const fixtureWhere = `((p.key='WEB' AND (i.number<=18 OR i.number=311)) OR (p.key='API' AND (i.number<=8 OR i.number=87)) OR (p.key='MOB' AND i.number<=3) OR (p.key='LAB' AND i.number<=2))`

// calm is the condition that an issue may be touched: no fixture, not in a planned sprint, not in
// WEB's review column, in a live project and not changed by a real session in the last ten minutes.
func calm(since string) (string, []any) {
	return `i.deleted_at='' AND i.triaged_at<>'' AND p.archived=0 AND NOT ` + fixtureWhere + `
 AND NOT (p.key='WEB' AND i.status='review')
 AND (i.sprint IS NULL OR i.sprint NOT IN (SELECT id FROM sprints WHERE state='planned'))
 AND NOT EXISTS(SELECT 1 FROM klar_audit a WHERE a.entity='issue' AND a.entity_id=i.id AND a.at>? AND a.idempotency_key NOT LIKE 'sim-%')`, []any{since}
}

const openIssue = `EXISTS(SELECT 1 FROM workflow_statuses w WHERE w.project=i.project AND w.key=i.status AND w.category<>'done')`

var simTitles = []string{
	"Export times out for large accounts", "Tooltip covers the save button on narrow screens", "Add a retry to the webhook sender",
	"Password reset mail arrives twice", "Invoice PDF shows the wrong currency symbol", "Dark mode: chart labels are hard to read",
	"Search ignores accents in names", "Calendar sync misses all-day events", "Slow first load after sign-in",
	"Support asks for a bulk archive action",
}

var simComments = []string{
	"I can reproduce this on the staging site.", "Looked at the logs: the first request fails, the second works.",
	"Moving this up, a customer asked about it today.", "Small change, I will pick it up after lunch.",
	"Could we cover this with a test before we change it?", "Added the screenshot to the description.",
	"Same cause as the other one we closed last week.", "Waiting for the design to be final.",
}

var simMentions = []string{"@mia.dahl", "@ola.haugen", "@ivar.berg", "@ada.nilsen", "@tora.lund"}

// simKeys makes the Idempotency-Key of each step unique in this process.
var simKeys atomic.Int64

// simulateOnce runs one step as the system: one transaction, one audit row (none when the step found
// nothing to do). now is the moment of the step's rows.
func simulateOnce(app *klar.App[*Actor], now time.Time, rng *rand.Rand) error {
	key := "sim-" + strconv.FormatInt(time.Now().UnixNano(), 36) + "-" + strconv.FormatInt(simKeys.Add(1), 36)
	return app.Run(klar.Job{Actor: "System", Key: key}, func(c *Ctx) (any, error) {
		return nil, simulateStep(c, now, rng)
	})
}

// simulateStep makes one event happen. now comes from the server's clock, so under --clock the rows
// carry times that advance from the given moment. A step that finds nothing to do does nothing.
func simulateStep(c *Ctx, now time.Time, rng *rand.Rand) error {
	sim := &simulation{c: c, db: c.DB, now: now, rng: rng, at: stamp(now)}
	switch n := rng.IntN(100); {
	case n < 35:
		return sim.comment()
	case n < 55:
		return sim.move()
	case n < 70:
		return sim.assign()
	case n < 90:
		return sim.request()
	default:
		return sim.accept()
	}
}

type simulation struct {
	c   *Ctx
	db  DB
	now time.Time
	rng *rand.Rand
	at  string
}

// pick returns the id of a random issue that matches the condition, or 0.
func (s *simulation) pick(extra string, args ...any) (int64, error) {
	calmSQL, calmArgs := calm(stamp(s.now.Add(-10 * time.Minute)))
	from := ` FROM issues i JOIN projects p ON p.id=i.project WHERE ` + calmSQL + ` AND ` + extra
	all := append(append([]any{}, calmArgs...), args...)
	var n int
	if err := s.db.QueryRow(`SELECT count(*)`+from, all...).Scan(&n); err != nil || n == 0 {
		return 0, err
	}
	var id int64
	err := s.db.QueryRow(`SELECT i.id`+from+` ORDER BY i.id LIMIT 1 OFFSET ?`, append(all, s.rng.IntN(n))...).Scan(&id)
	return id, err
}

// member is a random active staff person of the project without a demo password.
func (s *simulation) member(project int64) (int64, string, error) {
	const from = ` FROM project_members pm JOIN users u ON u.id=pm.user WHERE pm.project=? AND u.active=1 AND u.password_hash='' AND u.role IN('member','lead')`
	var n int
	if err := s.db.QueryRow(`SELECT count(*)`+from, project).Scan(&n); err != nil || n == 0 {
		return 0, "", err
	}
	var id int64
	var name string
	err := s.db.QueryRow(`SELECT u.id,u.name`+from+` ORDER BY u.id LIMIT 1 OFFSET ?`, project, s.rng.IntN(n)).Scan(&id, &name)
	return id, name, err
}

func (s *simulation) keyOf(issue int64) (key string, project int64, err error) {
	err = s.db.QueryRow(`SELECT p.key||'-'||i.number,i.project FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, issue).Scan(&key, &project)
	return
}

// audit writes the one row of the step: System as the user (the Run's Job), the actor in the detail.
func (s *simulation) audit(action string, issue int64, summary, actor string) error {
	return s.c.Audit(action, "issue", issue, summary, map[string]string{"actor": actor, "simulated": "true"})
}

// notify writes one notification for assigned or mention, unless the person switched the kind off
// or already got one in the last 90 seconds.
func (s *simulation) notify(user, actor int64, kind string, issue int64, key, title string) error {
	var off, recent int
	_ = s.db.QueryRow(`SELECT count(*) FROM notification_settings WHERE user=? AND kind=? AND enabled=0`, user, kind).Scan(&off)
	_ = s.db.QueryRow(`SELECT count(*) FROM notifications WHERE user=? AND at>?`, user, stamp(s.now.Add(-90*time.Second))).Scan(&recent)
	if off > 0 || recent > 0 || user == actor || !mayRead(s.db, user, issue) {
		return nil
	}
	var by any
	if actor != 0 {
		by = actor
	}
	_, err := s.db.Exec(`INSERT INTO notifications(user,kind,issue,actor,title,body,at) VALUES(?,?,?,?,?,?,?)`, user, kind, issue, by, title, key, s.at)
	return err
}

func (s *simulation) comment() error {
	id, err := s.pick(openIssue)
	if err != nil || id == 0 {
		return err
	}
	key, project, err := s.keyOf(id)
	if err != nil {
		return err
	}
	author, name, err := s.member(project)
	if err != nil || author == 0 {
		return err
	}
	body := simComments[s.rng.IntN(len(simComments))]
	mention := ""
	if s.rng.IntN(5) == 0 {
		mention = simMentions[s.rng.IntN(len(simMentions))]
		body = mention + " " + body
	}
	if _, err = s.db.Exec(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`, id, author, body, s.at); err != nil {
		return err
	}
	for _, q := range []string{
		`UPDATE issues SET comment_count=comment_count+1 WHERE id=?`,
		`INSERT OR IGNORE INTO watchers(issue,user) VALUES(?,` + strconv.FormatInt(author, 10) + `)`,
	} {
		if _, err = s.db.Exec(q, id); err != nil {
			return err
		}
	}
	if _, err = s.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'commented','','','',?)`, id, author, s.at); err != nil {
		return err
	}
	if mention != "" {
		mentioned, _ := mentionedUsers(s.db, body)
		for _, u := range mentioned {
			if err = s.notify(u, author, "mention", id, key, name+" mentioned you on "+key); err != nil {
				return err
			}
		}
	}
	return s.audit("comment.add", id, name+" commented on "+key, name)
}

// moveTargets are the statuses an issue may move to: any (free workflow) or by a transition (strict),
// not the review column of WEB, and not a status at its WIP limit.
func (s *simulation) moveTarget(project int64, from string) (string, error) {
	var mode string
	if err := s.db.QueryRow(`SELECT workflow_mode FROM projects WHERE id=?`, project).Scan(&mode); err != nil {
		return "", err
	}
	q := `SELECT w.key FROM workflow_statuses w WHERE w.project=? AND w.key<>? AND w.category<>'done'`
	if mode == "strict" {
		q = `SELECT t.to_status FROM workflow_transitions t JOIN workflow_statuses w ON w.project=t.project AND w.key=t.to_status WHERE t.project=? AND t.from_status=? AND w.category<>'done'`
	}
	rows, err := s.db.Query(q+` ORDER BY 1`, project, from)
	if err != nil {
		return "", err
	}
	var keys []string
	for rows.Next() {
		var k string
		if err = rows.Scan(&k); err != nil {
			rows.Close()
			return "", err
		}
		keys = append(keys, k)
	}
	rows.Close()
	s.rng.Shuffle(len(keys), func(i, j int) { keys[i], keys[j] = keys[j], keys[i] })
	for _, k := range keys {
		var projectKey string
		_ = s.db.QueryRow(`SELECT key FROM projects WHERE id=?`, project).Scan(&projectKey)
		if projectKey == "WEB" && k == "review" {
			continue
		}
		if limit := wipLimitOf(s.db, project, k); limit > 0 && wipCount(s.db, project, k) >= limit {
			continue
		}
		return k, nil
	}
	return "", nil
}

// move changes the status of an issue its (non-demo) assignee has.
func (s *simulation) move() error {
	id, err := s.pick(openIssue + ` AND i.type<>'epic' AND i.assignee IN (SELECT id FROM users WHERE password_hash='' AND active=1)`)
	if err != nil || id == 0 {
		return err
	}
	var project, assignee int64
	var from, key, assigneeName string
	var version int
	if err = s.db.QueryRow(`SELECT i.project,i.status,i.version,i.assignee,u.name,p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project JOIN users u ON u.id=i.assignee WHERE i.id=?`, id).
		Scan(&project, &from, &version, &assignee, &assigneeName, &key); err != nil {
		return err
	}
	to, err := s.moveTarget(project, from)
	if err != nil || to == "" {
		return err
	}
	catAfter, _ := statusCategory(s.db, project, to)
	var startedAt, closedAt, resolution string
	_ = s.db.QueryRow(`SELECT started_at,closed_at,resolution FROM issues WHERE id=?`, id).Scan(&startedAt, &closedAt, &resolution)
	if catAfter == "doing" && startedAt == "" {
		startedAt = s.at
	}
	if _, err = s.db.Exec(`UPDATE issues SET status=?,started_at=?,closed_at=?,resolution=?,version=?,updated_at=? WHERE id=?`, to, startedAt, closedAt, resolution, version+1, s.at, id); err != nil {
		return err
	}
	if _, err = s.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at,version_after) VALUES(?,?,'changed','status',?,?,?,?)`, id, assignee, from, to, s.at, version+1); err != nil {
		return err
	}
	return s.audit("update", id, fmt.Sprintf("%s moved %s to %s", assigneeName, key, to), assigneeName)
}

// assign gives an unassigned issue to a person of its project, who is told once in a while.
func (s *simulation) assign() error {
	id, err := s.pick(openIssue + ` AND i.type<>'epic' AND i.assignee IS NULL`)
	if err != nil || id == 0 {
		return err
	}
	key, project, err := s.keyOf(id)
	if err != nil {
		return err
	}
	user, name, err := s.member(project)
	if err != nil || user == 0 {
		return err
	}
	var version int
	if err = s.db.QueryRow(`SELECT version FROM issues WHERE id=?`, id).Scan(&version); err != nil {
		return err
	}
	if _, err = s.db.Exec(`UPDATE issues SET assignee=?,version=?,updated_at=? WHERE id=?`, user, version+1, s.at, id); err != nil {
		return err
	}
	if _, err = s.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at,version_after) VALUES(?,?,'changed','assignee','',?,?,?)`, id, user, name, s.at, version+1); err != nil {
		return err
	}
	if err = s.notify(user, 0, "assigned", id, key, key+" was assigned to you"); err != nil {
		return err
	}
	return s.audit("update", id, key+" was assigned to "+name, name)
}

// request is a customer writing a request: a guest creates an untriaged issue in the project of
// their latest request.
func (s *simulation) request() error {
	var guest, project int64
	var guestName, projectKey string
	var number int
	err := s.db.QueryRow(`SELECT u.id,u.name,p.id,p.key,p.next_number FROM users u JOIN issues i ON i.reporter=u.id JOIN projects p ON p.id=i.project
 WHERE u.role='guest' AND u.active=1 AND u.password_hash<>'' AND p.archived=0 ORDER BY i.id DESC, u.id LIMIT 1 OFFSET ?`, s.rng.IntN(3)).Scan(&guest, &guestName, &project, &projectKey, &number)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	var initial string
	if err = s.db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? AND is_initial=1`, project).Scan(&initial); err != nil {
		return nil
	}
	title := simTitles[s.rng.IntN(len(simTitles))]
	typ := []string{"bug", "task", "story"}[s.rng.IntN(3)]
	res, err := s.db.Exec(`INSERT INTO issues(project,number,type,title,description,status,priority,estimate,reporter,version,created_at,updated_at) VALUES(?,?,?,?,?,?,2,0,?,1,?,?)`,
		project, number, typ, title, "Sent from the customer portal.", initial, guest, s.at, s.at)
	if err != nil {
		return err
	}
	id, _ := res.LastInsertId()
	if err = finishIssue(s.db, id, true); err != nil {
		return err
	}
	if _, err = s.db.Exec(`UPDATE projects SET next_number=next_number+1 WHERE id=?`, project); err != nil {
		return err
	}
	if _, err = s.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'created','','',?,?)`, id, guest, title, s.at); err != nil {
		return err
	}
	return s.audit("create", id, fmt.Sprintf("Created %s-%d %s", projectKey, number, title), guestName)
}

// accept triages a request the ticker itself wrote, as the project's lead would.
func (s *simulation) accept() error {
	var id int64
	err := s.db.QueryRow(`SELECT i.id FROM issues i WHERE i.triaged_at='' AND i.deleted_at='' AND EXISTS(SELECT 1 FROM klar_audit a WHERE a.entity='issue' AND a.entity_id=i.id AND a.action='create' AND a.idempotency_key LIKE 'sim-%')
 AND NOT EXISTS(SELECT 1 FROM klar_audit a WHERE a.entity='issue' AND a.entity_id=i.id AND a.idempotency_key NOT LIKE 'sim-%' AND a.at>?) ORDER BY i.id LIMIT 1`, stamp(s.now.Add(-10*time.Minute))).Scan(&id)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	key, project, err := s.keyOf(id)
	if err != nil {
		return err
	}
	var status string
	_ = s.db.QueryRow(`SELECT status FROM issues WHERE id=?`, id).Scan(&status)
	if limit := wipLimitOf(s.db, project, status); limit > 0 && wipCount(s.db, project, status) >= limit {
		return nil
	}
	var lead sql.NullString
	_ = s.db.QueryRow(`SELECT u.name FROM projects p JOIN users u ON u.id=p.lead WHERE p.id=?`, project).Scan(&lead)
	who := strings.TrimSpace(lead.String)
	if who == "" {
		who = "Ivar Berg"
	}
	if _, err = s.db.Exec(`UPDATE issues SET triaged_at=? WHERE id=?`, s.at, id); err != nil {
		return err
	}
	return s.audit("triage", id, who+" accepted "+key, who)
}

// runTicker makes the company move until stop is closed: one step (simulateOnce) per interval.
func runTicker(app *klar.App[*Actor], now func() time.Time, every time.Duration, stop <-chan struct{}) {
	rng := rand.New(rand.NewPCG(uint64(now().UnixNano()), 11))
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-stop:
			return
		case <-t.C:
		}
		_ = simulateOnce(app, now(), rng) // a refused step is rolled back and skipped
	}
}
