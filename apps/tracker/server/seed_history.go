package main

import (
	"container/heap"
	"fmt"
	"time"
)

// The replayed history (plan section 3, steps 4-10). Every issue has a life drawn by fill (its
// status steps, a priority change, comments) and a plan of which sprint it joins and when
// (planSprints). Every sprint contributes a start and a close. All of it goes into one queue ordered
// by time and is applied in order by applyEvent, which keeps an in-memory state of every issue and
// sprint and appends the rows a live write would make: activity with version_after, sprint_issues,
// audit rows for the last 60 days, notifications for the last 14, and at each Oslo midnight the
// day's sprint_days and project_days from the counters. So the charts, the burndowns, the sprint
// reports and the issue histories agree with each other.

const (
	evCreate = iota
	evJoin
	evStart
	evStep
	evComment
	evClose
)

type histEvent struct {
	at    time.Time
	kind  int
	seq   int
	is    *seedIssue
	step  int
	sp    *seedSprint
	tries int
}

type eventQueue []*histEvent

func (q eventQueue) Len() int { return len(q) }
func (q eventQueue) Less(a, b int) bool {
	if !q[a].at.Equal(q[b].at) {
		return q[a].at.Before(q[b].at)
	}
	if q[a].kind != q[b].kind {
		return q[a].kind < q[b].kind
	}
	return q[a].seq < q[b].seq
}
func (q eventQueue) Swap(a, b int) { q[a], q[b] = q[b], q[a] }
func (q *eventQueue) Push(x any)   { *q = append(*q, x.(*histEvent)) }
func (q *eventQueue) Pop() any {
	old := *q
	e := old[len(old)-1]
	*q = old[:len(old)-1]
	return e
}

type actRow struct {
	issue, actor int64
	kind, field  string
	old, new     string
	at           time.Time
	version      int
}

type sprintRow struct {
	is                     *seedIssue
	added                  time.Time
	committed              bool
	outcome                string
	pointsStart, pointsEnd int
}

type auditRow struct {
	at              time.Time
	user            int64
	action, entity  string
	entityID        int64
	summary, detail string
}

type notifRow struct {
	user, issue, actor int64
	kind, title, body  string
	at                 time.Time
	read               bool
}

type dayRow struct {
	owner int64
	day   string
	vals  [5]int
}

// history is the replay's state and output.
type history struct {
	s           *seeder
	q           eventQueue
	seq         int
	activity    []actRow
	audit       []auditRow
	notes       []notifRow
	sprintDays  []dayRow
	projectDays []dayRow
	counters    map[*seedProject]*projectDay
	wipFrom     time.Time
	auditFrom   time.Time
	notifyFrom  time.Time
	reviewFrom  time.Time
	kids        map[*seedIssue][]*seedIssue
	parked      map[*seedIssue]*histEvent // an epic's done step waiting for its children
}

func (h *history) push(e *histEvent) {
	h.seq++
	e.seq = h.seq
	heap.Push(&h.q, e)
}

func (p *seedProject) category(status string) string { return p.flow[p.indexOf(status)].cat }

func (s *seeder) userName(id int64) string {
	if id <= 0 || int(id) > len(s.users) {
		return ""
	}
	return s.users[id-1].name
}

func (is *seedIssue) keyText() string { return is.p.key + "-" + itoa(is.number) }

// replay runs the queue and leaves the final state on the issues and sprints.
func (s *seeder) replay() *history {
	h := &history{s: s, counters: map[*seedProject]*projectDay{}, reviewFrom: s.reviewCutoff(), kids: map[*seedIssue][]*seedIssue{}, parked: map[*seedIssue]*histEvent{},
		wipFrom: s.today.AddDate(0, 0, -30), auditFrom: s.today.AddDate(0, 0, -60), notifyFrom: s.today.AddDate(0, 0, -14)}
	for _, p := range s.projects {
		h.counters[p] = &projectDay{}
		for _, sp := range p.sprints {
			sp.rowOf = map[*seedIssue]*sprintRow{}
			sp.live = "planned"
			if sp.state != "planned" {
				h.push(&histEvent{at: sp.startAt, kind: evStart, sp: sp})
			}
			if sp.state == "closed" {
				h.push(&histEvent{at: sp.closeAt, kind: evClose, sp: sp})
			}
		}
	}
	for _, is := range s.issues {
		is.cur = is.p.initial()
		if is.parent != nil {
			h.kids[is.parent] = append(h.kids[is.parent], is)
		}
		h.push(&histEvent{at: is.created, kind: evCreate, is: is})
		if is.joinSp != nil {
			h.push(&histEvent{at: is.joinAt, kind: evJoin, is: is, sp: is.joinSp})
		}
		for k, c := range is.comments {
			h.push(&histEvent{at: c.at, kind: evComment, is: is, step: k})
		}
	}
	// The limits bind from 30 days back: an audit row of that day says so.
	for _, p := range s.projects {
		for _, st := range p.flow {
			if st.limit > 0 {
				h.audit = append(h.audit, auditRow{at: at(h.wipFrom, 9, 0), user: p.lead, action: "workflow.update", entity: "project", entityID: p.id,
					summary: fmt.Sprintf("WIP limit set: %s in %s at %d", st.name, p.key, st.limit)})
			}
		}
	}
	day := s.start
	for h.q.Len() > 0 {
		e := heap.Pop(&h.q).(*histEvent)
		for !e.at.Before(day.AddDate(0, 0, 1)) {
			h.writeDay(day)
			day = day.AddDate(0, 0, 1)
		}
		h.apply(e)
	}
	for day.Before(s.today) {
		h.writeDay(day)
		day = day.AddDate(0, 0, 1)
	}
	return h
}

// writeDay writes the rows of one finished Oslo day from the counters.
func (h *history) writeDay(day time.Time) {
	d := ymd(day)
	for _, p := range h.s.projects {
		c := h.counters[p]
		if !day.Before(h.s.start) {
			h.projectDays = append(h.projectDays, dayRow{p.id, d, [5]int{c.todo, c.doing, c.done, c.created, c.closed}})
		}
		*c = c.nextDay()
		for _, sp := range p.sprints {
			if sp.live == "active" && d >= ymd(sp.start) && d <= ymd(sp.end) {
				h.sprintDay(sp, d)
			}
		}
	}
}

func (h *history) sprintDay(sp *seedSprint, d string) {
	var members []sprintMember
	for _, r := range sp.rows {
		if r.is.curSp == sp {
			members = append(members, sprintMember{r.is.estimate, r.is.p.category(r.is.cur) == "done"})
		}
	}
	v := sprintDayOf(members)
	h.sprintDays = append(h.sprintDays, dayRow{sp.id, d, [5]int{v.remaining, v.completed, v.scope, v.open}})
}

// change bumps an issue's version and records the field change as a live write would.
func (h *history) change(is *seedIssue, actor int64, field, old, new string, t time.Time) {
	is.ver++
	is.updated = t
	h.activity = append(h.activity, actRow{issue: is.id, actor: actor, kind: "changed", field: field, old: old, new: new, at: t, version: is.ver})
	if !t.Before(h.auditFrom) && (field != "status" || h.s.rng.IntN(100) < 45) {
		h.audit = append(h.audit, auditRow{at: t, user: actor, action: "issue.update", entity: "issue", entityID: is.id,
			summary: fmt.Sprintf("%s: %s %s -> %s", is.keyText(), field, orDash(old), orDash(new))})
	}
	if field == "status" || field == "sprint" {
		h.notify(is, actor, "change", fmt.Sprintf("%s moved to %s", is.keyText(), new), t)
	}
}

func orDash(v string) string {
	if v == "" {
		return "-"
	}
	return v
}

// notify tells some of the watchers (not the actor) about an event of the last 14 days.
func (h *history) notify(is *seedIssue, actor int64, kind, title string, t time.Time) {
	if t.Before(h.notifyFrom) {
		return
	}
	for _, w := range is.watchers {
		if w == actor || h.s.isGuest(w) || h.s.rng.IntN(100) >= pick(h.s.cfg.full(), 14, 22) {
			continue
		}
		read := t.Before(h.s.today.AddDate(0, 0, -2)) && h.s.rng.IntN(100) < 70
		h.notes = append(h.notes, notifRow{user: w, issue: is.id, actor: actor, kind: kind, title: title, body: is.title, at: t, read: read})
	}
}

func (h *history) setSprint(is *seedIssue, sp *seedSprint, actor int64, t time.Time) {
	old, new := "", ""
	if is.curSp != nil {
		old = is.curSp.name
	}
	if sp != nil {
		new = sp.name
		if sp.rowOf[is] == nil {
			r := &sprintRow{is: is, added: t}
			sp.rowOf[is] = r
			sp.rows = append(sp.rows, r)
		}
	}
	is.curSp = sp
	h.change(is, actor, "sprint", old, new, t)
}

// wipCount is how many triaged issues are in a status within the project's work in play: the active
// sprint when there is one, else the whole project.
func (h *history) wipCount(p *seedProject, status string, mover *seedIssue) (int, bool) {
	var active *seedSprint
	for _, sp := range p.sprints {
		if sp.live == "active" {
			active = sp
		}
	}
	if active != nil && mover.curSp != active {
		return 0, false
	}
	n := 0
	for _, is := range p.live {
		if is.cur == status && !is.untriaged && (active == nil || is.curSp == active) {
			n++
		}
	}
	return n, true
}

func (h *history) apply(e *histEvent) {
	s := h.s
	switch e.kind {
	case evCreate:
		is := e.is
		is.live, is.ver, is.updated = true, 1, e.at
		is.started, is.closed, is.resolution = time.Time{}, time.Time{}, ""
		is.p.live = append(is.p.live, is)
		c := h.counters[is.p]
		c.created++
		c.count(is.p.category(is.cur), 1)
		h.activity = append(h.activity, actRow{issue: is.id, actor: is.reporter, kind: "created", new: is.title, at: e.at, version: 1})
		if len(is.steps) > 0 {
			h.push(&histEvent{at: is.steps[0].at, kind: evStep, is: is, step: 0})
		}
	case evJoin:
		if e.sp.live == "closed" || e.is.curSp != nil {
			return
		}
		h.setSprint(e.is, e.sp, e.is.p.lead, e.at)
	case evStart:
		sp := e.sp
		sp.live = "active"
		for _, r := range sp.rows {
			if r.is.curSp == sp {
				r.committed, r.pointsStart = true, r.is.estimate
				sp.committedPts += r.is.estimate
				sp.committedN++
			}
		}
		if !e.at.Before(h.auditFrom) {
			h.audit = append(h.audit, auditRow{at: e.at, user: sp.project.lead, action: "sprint.start", entity: "sprint", entityID: sp.id,
				summary: fmt.Sprintf("Started %s with %d issues", sp.name, sp.committedN)})
		}
	case evStep:
		h.step(e)
	case evComment:
		c := e.is.comments[e.step]
		h.activity = append(h.activity, actRow{issue: e.is.id, actor: c.author, kind: "commented", at: e.at})
		h.notify(e.is, c.author, "comment", fmt.Sprintf("%s commented on %s", s.userName(c.author), e.is.keyText()), e.at)
	case evClose:
		sp := e.sp
		h.sprintDay(sp, ymd(sp.end)) // the last day is the state at the close
		var next *seedSprint
		for k, x := range sp.project.sprints {
			if x == sp && k+1 < len(sp.project.sprints) {
				next = sp.project.sprints[k+1]
			}
		}
		var open []*seedIssue
		for _, r := range sp.rows {
			if r.is.curSp != sp {
				continue
			}
			r.pointsEnd = r.is.estimate
			if sp.project.category(r.is.cur) == "done" {
				r.outcome = "completed"
				sp.completedPts += r.is.estimate
			} else {
				r.outcome = "carried"
				open = append(open, r.is)
			}
		}
		sp.live = "closed"
		for _, is := range open {
			if next != nil && next.live != "closed" {
				h.setSprint(is, next, sp.project.lead, e.at)
			} else {
				h.setSprint(is, nil, sp.project.lead, e.at)
			}
		}
		if !e.at.Before(h.auditFrom) {
			h.audit = append(h.audit, auditRow{at: e.at, user: sp.project.lead, action: "sprint.close", entity: "sprint", entityID: sp.id,
				summary: fmt.Sprintf("Closed %s: %d of %d points, %d issues carried", sp.name, sp.completedPts, sp.committedPts, len(open))})
		}
	}
}

// step applies one step of an issue's life and queues the next. A move into a full status (from 30
// days back) is put back one working day, at most five times, and then dropped with the rest of the
// life: the issue stays where it is.
func (h *history) step(e *histEvent) {
	is, st := e.is, e.is.steps[e.step]
	p := is.p
	if e.at.After(h.s.now) {
		return
	}
	if st.field == "status" && p.key == "WEB" && !is.fixture && st.new == "review" && !e.at.Before(h.reviewFrom) {
		h.queueNext(e) // the five in review at today are the demo fixtures
		return
	}
	if st.field == "status" {
		lim := p.flow[p.indexOf(st.new)].limit
		if lim > 0 && !is.fixture && !e.at.Before(h.wipFrom) {
			if n, binds := h.wipCount(p, st.new, is); binds && n >= lim {
				if later := workTime(e.at.Add(24 * time.Hour)); e.tries < 5 && !later.After(h.s.now) {
					h.push(&histEvent{at: later, kind: evStep, is: is, step: e.step, tries: e.tries + 1})
					return
				}
				// Give up on this status: the issue passes it by and its life goes on.
				h.queueNext(e)
				return
			}
		}
		// An epic is done only when all its children are: until then its step waits.
		if is.typ == "epic" && p.category(st.new) == "done" && !h.kidsDone(is) {
			h.parked[is] = e
			return
		}
		old := is.cur
		oldCat, newCat := p.category(old), p.category(st.new)
		c := h.counters[p]
		c.count(oldCat, -1)
		c.count(newCat, 1)
		is.cur = st.new
		if newCat == "doing" && is.started.IsZero() {
			is.started = e.at
		}
		if newCat == "done" && oldCat != "done" {
			c.closed++
			is.closed, is.resolution = e.at, p.flow[p.indexOf(st.new)].res
		}
		if newCat != "done" {
			is.closed, is.resolution = time.Time{}, ""
		}
		h.change(is, st.actor, "status", old, st.new, e.at)
		if newCat == "done" && is.parent != nil {
			if pe := h.parked[is.parent]; pe != nil && h.kidsDone(is.parent) {
				delete(h.parked, is.parent)
				h.push(&histEvent{at: e.at.Add(time.Minute), kind: evStep, is: pe.is, step: pe.step})
			}
		}
	} else {
		h.change(is, st.actor, st.field, st.old, st.new, e.at)
	}
	h.queueNext(e)
}

func (h *history) queueNext(e *histEvent) {
	is := e.is
	if k := e.step + 1; k < len(is.steps) {
		next := is.steps[k].at
		if !next.After(e.at) {
			next = e.at.Add(time.Minute)
		}
		if next.After(h.s.now) {
			next = h.s.now
		}
		h.push(&histEvent{at: next, kind: evStep, is: is, step: k})
	}
}

func (h *history) kidsDone(epic *seedIssue) bool {
	for _, k := range h.kids[epic] {
		if k.p.category(k.cur) != "done" {
			return false
		}
	}
	return true
}

// planSprints decides for every issue of a sprint project which sprint it joins and when; the
// replay's sprint closes carry the open ones on. Done issues join the sprint of their closing day,
// a fifth of them one sprint earlier (and are carried), 15 % after the start; open ones the active
// sprint, a quarter of the rest a planned one. API is between sprints (the demo fixture).
func (s *seeder) planSprints() {
	for _, p := range s.projects {
		if !p.sprinted() {
			continue
		}
		if p.key == "API" {
			s.planAPI(p)
		}
		active := p.active()
		var planned []*seedSprint
		for _, sp := range p.sprints {
			if sp.state == "planned" {
				planned = append(planned, sp)
			}
		}
		for _, is := range s.issues {
			if is.p != p || is.typ == "epic" || is.untriaged || is.bare || is.noSprint || is.joinSp != nil {
				continue
			}
			if is.activeSprint {
				if active != nil {
					s.joinAtStart(is, active)
				}
				continue
			}
			if is.fixture {
				continue
			}
			if p.category(is.status) == "done" {
				s.planDone(is)
				continue
			}
			if p.key == "API" {
				continue
			}
			work := is.created.AddDate(0, 0, s.rng.IntN(10))
			switch {
			case active != nil && !work.Before(active.from):
				prev := p.before(active)
				if prev != nil && is.created.Before(prev.startAt) && s.rng.IntN(100) < 25 {
					s.joinAtStart(is, prev)
				} else {
					s.joinAtStart(is, active)
				}
			case len(planned) > 0 && s.rng.IntN(100) < 25:
				s.joinPlanned(is, planned[s.rng.IntN(len(planned))])
			}
		}
	}
}

func (p *seedProject) before(sp *seedSprint) *seedSprint {
	for k, x := range p.sprints {
		if x == sp && k > 0 {
			return p.sprints[k-1]
		}
	}
	return nil
}

// joinAtStart: in the sprint from its planning on the first morning, or from creation when later.
func (s *seeder) joinAtStart(is *seedIssue, sp *seedSprint) {
	is.joinSp, is.joinAt = sp, at(sp.start, 8, 0)
	if is.created.After(is.joinAt) {
		is.joinAt = is.created
	}
}

func (s *seeder) joinPlanned(is *seedIssue, sp *seedSprint) {
	is.joinSp, is.joinAt = sp, at(s.lastWorkingDay(), 14, 0)
	if is.created.After(is.joinAt) {
		is.joinAt = is.created
	}
}

func (s *seeder) planDone(is *seedIssue) {
	p := is.p
	var w *seedSprint
	for _, sp := range p.sprints {
		if sp.state != "planned" && !is.closed.Before(sp.from) && is.closed.Before(sp.until) {
			w = sp
		}
	}
	if w == nil {
		return
	}
	r := s.rng.IntN(100)
	prev := p.before(w)
	switch {
	case r < 15 && is.created.Before(w.startAt) && is.closed.After(w.startAt.Add(2*time.Hour)):
		// Scope added after the start.
		span := is.closed.Sub(w.startAt)
		is.joinSp, is.joinAt = w, workTime(w.startAt.Add(time.Duration(s.rng.Int64N(int64(span/2)))))
		if !is.joinAt.Before(is.closed) {
			s.joinAtStart(is, w)
		}
	case r < 35 && prev != nil && is.created.Before(prev.startAt):
		s.joinAtStart(is, prev)
	default:
		s.joinAtStart(is, w)
	}
}

// planAPI: API Sprint n closed on the last working day with scope added after its start and three
// issues carried over; API Sprint n+1 is planned, starts today and holds 14 issues, two of them
// without an estimate; one person is over capacity in it.
func (s *seeder) planAPI(p *seedProject) {
	var last, next *seedSprint
	for _, sp := range p.sprints {
		if sp.state == "closed" {
			last = sp
		}
		if sp.state == "planned" && next == nil {
			next = sp
		}
	}
	if last == nil || next == nil {
		return
	}
	var open []*seedIssue
	for _, is := range s.issues {
		if is.p == p && is.typ != "epic" && !is.untriaged && !is.bare && p.category(is.status) != "done" && is.created.Before(last.closeAt.Add(-24*time.Hour)) {
			open = append(open, is)
		}
	}
	for k, is := range open {
		switch {
		case k < 2:
			s.joinAtStart(is, last)
			s.estimated(is)
		case k == 2:
			s.estimated(is)
			is.joinSp, is.joinAt = last, at(last.start.AddDate(0, 0, 1), 10, 0)
			if is.created.After(is.joinAt) {
				is.joinAt = is.created.Add(time.Minute)
			}
		case k < 14:
			s.joinPlanned(is, next)
			if k >= 12 {
				is.estimate, is.hasEst = 0, false
			} else if !is.hasEst {
				is.estimate, is.hasEst = 2, true
			}
		default:
			is.noSprint = true
		}
	}
}

// writeHistory inserts what the replay produced, after the issues exist.
func (s *seeder) writeHistory(h *history) {
	if s.err != nil {
		return
	}
	insAct, err := s.tx.Prepare(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at,version_after) VALUES(?,?,?,?,?,?,?,?)`)
	if err != nil {
		s.err = err
		return
	}
	defer insAct.Close()
	for _, a := range h.activity {
		if _, s.err = insAct.Exec(a.issue, a.actor, a.kind, a.field, a.old, a.new, stamp(a.at), a.version); s.err != nil {
			return
		}
	}
	insRow, _ := s.tx.Prepare(`INSERT INTO sprint_issues(sprint,issue,added_at,removed_at,committed,outcome,points_at_start,points_at_end) VALUES(?,?,?,'',?,?,?,?)`)
	defer insRow.Close()
	for _, p := range s.projects {
		for _, sp := range p.sprints {
			for _, r := range sp.rows {
				if _, s.err = insRow.Exec(sp.id, r.is.id, stamp(r.added), b2i(r.committed), r.outcome, r.pointsStart, r.pointsEnd); s.err != nil {
					return
				}
			}
			s.exec(`UPDATE sprints SET committed_points=?, committed_issues=?, completed_points=? WHERE id=?`, sp.committedPts, sp.committedN, sp.completedPts, sp.id)
		}
	}
	insDay, _ := s.tx.Prepare(`INSERT INTO sprint_days(sprint,day,remaining,completed,scope,open_issues) VALUES(?,?,?,?,?,?)`)
	defer insDay.Close()
	for _, d := range h.sprintDays {
		if _, s.err = insDay.Exec(d.owner, d.day, d.vals[0], d.vals[1], d.vals[2], d.vals[3]); s.err != nil {
			return
		}
	}
	insPD, _ := s.tx.Prepare(`INSERT INTO project_days(project,day,todo,doing,done,created,closed) VALUES(?,?,?,?,?,?,?)`)
	defer insPD.Close()
	for _, d := range h.projectDays {
		if _, s.err = insPD.Exec(d.owner, d.day, d.vals[0], d.vals[1], d.vals[2], d.vals[3], d.vals[4]); s.err != nil {
			return
		}
	}
	s.demoNotifications(h)
	insN, _ := s.tx.Prepare(`INSERT INTO notifications(user,kind,issue,actor,title,body,at,read_at) VALUES(?,?,?,?,?,?,?,?)`)
	defer insN.Close()
	for _, n := range h.notes {
		read := ""
		if n.read {
			read = stamp(n.at.Add(3 * time.Hour))
		}
		if _, s.err = insN.Exec(n.user, n.kind, n.issue, n.actor, n.title, n.body, stamp(n.at), read); s.err != nil {
			return
		}
	}
	insA, _ := s.tx.Prepare(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary,detail) VALUES(?,?,?,'SEED','',?,?,?,?,?)`)
	defer insA.Close()
	for _, a := range h.audit {
		if _, s.err = insA.Exec(stamp(a.at), a.user, s.userName(a.user), a.action, a.entity, a.entityID, a.summary, a.detail); s.err != nil {
			return
		}
	}
}

// demoNotifications: every demo user who can sign in has unread notifications, and Mia exactly two.
func (s *seeder) demoNotifications(h *history) {
	unread := map[int64][]int{}
	for k, n := range h.notes {
		if !n.read {
			unread[n.user] = append(unread[n.user], k)
		}
	}
	var recent []*seedIssue
	for _, is := range s.issues {
		if is.p.key == "WEB" && !is.untriaged && is.updated.After(h.notifyFrom) {
			recent = append(recent, is)
		}
	}
	for k, u := range demoUsers {
		if u.Password == "" || u.Role == roleGuest {
			continue
		}
		id := s.who(u.Email)
		want := 1
		if u.Email == "mia@northwind.test" {
			want = 2
		}
		for len(unread[id]) < want && len(recent) > 0 {
			is := recent[(k*5+len(unread[id]))%len(recent)]
			h.notes = append(h.notes, notifRow{user: id, issue: is.id, actor: is.reporter, kind: "change", title: is.keyText() + " was updated", body: is.title, at: s.now.Add(-time.Duration(30+len(unread[id])) * time.Minute)})
			unread[id] = append(unread[id], len(h.notes)-1)
		}
		if u.Email == "mia@northwind.test" {
			for _, n := range unread[id][:max(0, len(unread[id])-want)] {
				h.notes[n].read = true
			}
		}
	}
}

// estimated gives a carried issue points, so API's next sprint has exactly two without.
func (s *seeder) estimated(is *seedIssue) {
	if !is.hasEst {
		is.estimate, is.hasEst = 2, true
	}
}
