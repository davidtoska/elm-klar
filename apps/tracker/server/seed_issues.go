package main

import (
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
	"time"
)

var workHours = []int{8, 9, 9, 10, 10, 11, 11, 12, 13, 13, 14, 14, 15, 15, 16, 16, 17}

// workTime moves an instant to a weekday between 08:00 and 17:00 in Oslo (a weekend goes to
// Monday, an evening to the next morning).
func workTime(t time.Time) time.Time {
	t = t.In(oslo)
	if t.Hour() < 8 {
		t = at(t, 8, t.Minute())
	}
	if t.Hour() >= 17 {
		t = at(t.AddDate(0, 0, 1), 8, t.Minute())
	}
	for t.Weekday() == time.Saturday || t.Weekday() == time.Sunday {
		t = at(t.AddDate(0, 0, 1), 8, t.Minute())
	}
	return t
}

// dayWeight is the relative creation volume of a day: weekends are quiet, July and the
// days around Christmas dip.
func dayWeight(d time.Time) float64 {
	w := 1.0
	if d.Weekday() == time.Saturday || d.Weekday() == time.Sunday {
		w = 0.12
	}
	if d.Month() == time.July {
		w *= 0.55
	}
	if (d.Month() == time.December && d.Day() >= 20) || (d.Month() == time.January && d.Day() <= 2) {
		w *= 0.4
	}
	return w
}

func (s *seeder) drawCreated() time.Time {
	win := float64(s.cfg.window() - 1)
	for {
		back := int(win * (1 - math.Pow(s.rng.Float64(), 0.75)))
		d := s.today.AddDate(0, 0, -back)
		if s.rng.Float64() > dayWeight(d) {
			continue
		}
		t := at(d, workHours[s.rng.IntN(len(workHours))], s.rng.IntN(60))
		if t.After(s.now) {
			continue
		}
		return t
	}
}

var medianDays = map[string]float64{"bug": 4, "task": 6, "story": 9, "epic": 40}

// makeIssues builds every issue (the hand-written core first), fills each one with its final
// state and inserts them with their labels, watchers, comments, links and first activity.
func (s *seeder) makeIssues() {
	var all []*seedIssue
	core := s.fixtures()
	all = append(all, core...)
	var web7 *seedIssue
	for _, is := range core {
		if is.key == "WEB-7" {
			web7 = is
		}
	}
	total := s.cfg.Issues
	free := max(0, total-len(all))
	children := 220 // the small company's 300 issues hold 220 of them under WEB-7
	if free < 300-len(core) {
		children = free * 70 / 100
	}
	queue := max(0, min(s.cfg.untriaged()-4, free-children))
	rest := max(0, free-children-queue)
	web := s.byKey["WEB"]
	for i := 0; i < children; i++ {
		all = append(all, &seedIssue{p: web, forceParent: web7})
	}
	for i := 0; i < queue; i++ {
		is := &seedIssue{untriaged: true, recent: 1 + s.rng.IntN(13)}
		is.p = s.byKey[[]string{"WEB", "API", "WEB", "API", "SUP"}[i%5]]
		if i < 5 {
			is.typ, is.noSteps = "bug", true
		}
		all = append(all, is)
	}
	// In the small company WEB is mostly WEB-7's children, so the free issues go mostly to API: its
	// sprints need a history and its next sprint 14 open issues (the demo fixture).
	weightOf := func(p *seedProject) int {
		if !s.cfg.full() && p.key == "API" {
			return p.weight * 4
		}
		return p.weight
	}
	weights := 0
	for _, p := range s.projects {
		if !p.archived {
			weights += weightOf(p)
		}
	}
	for i := 0; i < rest; i++ {
		w := s.rng.IntN(weights)
		for _, p := range s.projects {
			if p.archived {
				continue
			}
			if w < weightOf(p) {
				all = append(all, &seedIssue{p: p})
				break
			}
			w -= weightOf(p)
		}
	}
	// The archived project holds a few old finished issues (full seed only).
	if leg := s.byKey["LEG"]; leg != nil {
		for i := 0; i < 60; i++ {
			all = append(all, &seedIssue{p: leg})
		}
	}
	for _, is := range all {
		switch {
		case is.created.IsZero() && is.recent > 0:
			is.created = workTime(at(s.today.AddDate(0, 0, -is.recent), 8, 0).Add(time.Duration(s.rng.IntN(540)) * time.Minute))
			if is.created.After(s.now) {
				is.created = s.now.Add(-time.Hour)
			}
		case is.created.IsZero():
			is.created = s.drawCreated()
		}
	}
	sort.SliceStable(all, func(a, b int) bool { return all[a].created.Before(all[b].created) })
	keys := map[string]*seedIssue{}
	for i, is := range all {
		is.id = int64(i + 1)
		is.number = is.p.next
		is.p.next++
		keys[is.p.key+"-"+itoa(is.number)] = is
	}
	for _, is := range all {
		if is.key != "" && keys[is.key] != is {
			s.err = errf("fixture %s got the number %s-%d", is.key, is.p.key, is.number)
			return
		}
	}
	s.issues = all
	for _, is := range all {
		s.fill(is, keys)
	}
	s.epicRule()
	s.duplicatesOfTitles()
	s.demoScript(keys)
	s.planSprints()
	h := s.replay()
	s.insertIssues(keys)
	s.writeHistory(h)
	s.links(keys)
}

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

func errf(format string, args ...any) error { return fmt.Errorf(format, args...) }

// assigneeOf: ten people of a project take 40 % of the assignments.
func (s *seeder) assigneeOf(p *seedProject) int64 {
	if s.rng.IntN(100) < 40 {
		return p.members[s.rng.IntN(min(10, len(p.members)))]
	}
	return p.members[s.rng.IntN(len(p.members))]
}

func (s *seeder) staffOf(p *seedProject) int64 {
	for {
		id := p.members[s.rng.IntN(len(p.members))]
		if s.isGuest(id) {
			continue
		}
		return id
	}
}

func (s *seeder) isGuest(id int64) bool {
	u := s.users[id-1]
	return u.role == roleGuest
}

func (s *seeder) openStatus(p *seedProject, age float64) string {
	var keys []string
	var weights []int
	switch p.template {
	case "scrum":
		keys, weights = []string{"backlog", "todo", "in_progress", "review"}, []int{35, 25, 25, 15}
	case "kanban":
		keys, weights = []string{"ready", "doing", "review"}, []int{60, 20, 20}
	default:
		keys, weights = []string{"todo", "in_progress"}, []int{50, 50}
	}
	if age < 5 && s.rng.IntN(2) == 0 {
		return p.initial()
	}
	w := s.rng.IntN(100)
	i := 0
	for ; i < len(keys)-1; i++ {
		if w < weights[i] {
			break
		}
		w -= weights[i]
	}
	// WEB's "In review" belongs to the five demo fixtures (plan section 3).
	if p.key == "WEB" && keys[i] == "review" {
		i--
	}
	// Hold the WIP limits: a full status sends the issue one step back.
	for i > 0 {
		st := p.flow[p.indexOf(keys[i])]
		if st.limit == 0 || p.inStatus[st.key] < st.limit {
			break
		}
		i--
	}
	return keys[i]
}

func (s *seeder) fill(is *seedIssue, keys map[string]*seedIssue) {
	p := is.p
	rng := s.rng
	// Type, title, description.
	if is.typ == "" {
		switch r := rng.IntN(100); {
		case r < 5 && p.key != "SUP": // a customer's request is never an epic
			is.typ = "epic"
		case r < 40:
			is.typ = "story"
		case r < 70:
			is.typ = "task"
		default:
			is.typ = "bug"
		}
		if is.forceParent != nil && is.typ == "epic" {
			is.typ = "story"
		}
	}
	if is.title == "" {
		is.title = s.text.title(is.typ, p.key)
	}
	guestMade := false
	if p.key == "SUP" && is.reporterEmail == "" && !is.untriaged {
		guestMade = rng.IntN(100) < 70
	}
	if is.desc == "" && !is.bare {
		switch {
		case p.key == "SUP" && (is.reporterEmail != "" || guestMade):
			is.desc = s.text.supportDescription(is.title)
		default:
			is.desc = s.text.description(is.typ, is.title, !is.noSteps)
		}
	}
	if is.priority == 0 {
		switch r := rng.IntN(100); {
		case r < 25:
			is.priority = 1
		case r < 70:
			is.priority = 2
		case r < 92:
			is.priority = 3
		default:
			is.priority = 4
		}
	}
	age := s.now.Sub(is.created).Hours() / 24
	// People.
	switch {
	case is.reporterEmail != "":
		is.reporter = s.who(is.reporterEmail)
	case guestMade:
		is.reporter = s.who([]string{"gus@fjordbank.test", "hanne@nordkraft.test", "liam@bergenmedia.test"}[int(is.id)%3])
	default:
		is.reporter = s.staffOf(p)
	}
	if is.assigneeMail != "" {
		is.assignee = s.who(is.assigneeMail)
	} else if !is.fixture && !is.untriaged && rng.IntN(100) < 88 {
		is.assignee = s.assigneeOf(p)
		if s.isGuest(is.assignee) {
			is.assignee = s.staffOf(p)
		}
	}
	// Status.
	switch {
	case is.untriaged:
		is.status = p.initial()
	case is.status != "":
	case guestMade || rng.Float64() < 0.93*math.Min(1, age/60):
		is.status = p.lastDone()
		if c := p.cancelled(); c != "" && rng.IntN(100) < 5 && !guestMade {
			is.status = c
		}
	default:
		is.status = s.openStatus(p, age)
	}
	st := p.flow[p.indexOf(is.status)]
	done := st.cat == "done"
	if !done && !is.untriaged {
		p.inStatus[st.key]++
	}
	// Dates of the life: steps along the workflow.
	is.version = 1
	is.updated = is.created
	if !is.untriaged {
		path := p.path(is.status)
		if len(path) > 3 && path[len(path)-2] == "review" && rng.IntN(100) < 30 {
			path = append(path[:len(path)-2], path[len(path)-1])
		}
		cycle := medianDays[is.typ] * math.Exp(rng.NormFloat64()*0.7)
		span := math.Min(age*0.95, cycle)
		actor := is.reporter
		if is.assignee != 0 {
			actor = is.assignee
		}
		for k := 1; k < len(path); k++ {
			t := workTime(is.created.Add(time.Duration(float64(24*time.Hour) * span * float64(k) / float64(len(path)))))
			if t.After(s.now) {
				t = s.now
			}
			is.steps = append(is.steps, seedStep{t, "status", path[k-1], path[k], actor})
			is.version++
			is.updated = t
			if cat := p.flow[p.indexOf(path[k])].cat; cat == "doing" && is.started.IsZero() {
				is.started = t
			}
			if cat := p.flow[p.indexOf(path[k])].cat; cat == "done" {
				is.closed, is.resolution = t, p.flow[p.indexOf(path[k])].res
			}
		}
		if !done {
			is.closed, is.resolution = time.Time{}, ""
		}
		// workTime can move a later step before an earlier one (an evening to the next morning, a
		// weekend to Monday): the moves keep the order of the path.
		times := make([]time.Time, len(is.steps))
		for k := range is.steps {
			times[k] = is.steps[k].at
		}
		sort.Slice(times, func(a, b int) bool { return times[a].Before(times[b]) })
		is.started = time.Time{}
		for k := range is.steps {
			is.steps[k].at = times[k]
			switch is.p.category(is.steps[k].new) {
			case "doing":
				if is.started.IsZero() {
					is.started = times[k]
				}
			case "done":
				if done {
					is.closed = times[k]
				}
			}
		}
		if rng.IntN(100) < 20 && !is.fixture {
			t := workTime(is.created.Add(time.Duration(1+rng.IntN(48)) * time.Hour))
			if t.After(s.now) {
				t = s.now
			}
			is.steps = append(is.steps, seedStep{t, "priority", "medium", priorityNames[is.priority], is.reporter})
			is.version++
			if t.After(is.updated) {
				is.updated = t
			}
		}
		sort.SliceStable(is.steps, func(a, b int) bool { return is.steps[a].at.Before(is.steps[b].at) })
		if is.reviewSlot > 0 {
			s.reviewLife(is)
		}
		is.triaged = true
	}
	if is.reporter != 0 && s.isGuest(is.reporter) && !is.untriaged {
		is.triaged = true
	}
	// Estimate.
	if is.typ != "epic" && !is.fixture {
		if rng.IntN(100) < 60 {
			is.estimate = 1 + rng.IntN(3)
		} else {
			is.estimate = []int{5, 5, 8, 13, 20}[rng.IntN(5)]
		}
		if !done && rng.IntN(100) < 12 {
			is.estimate = 0
		}
		is.hasEst = is.estimate > 0
	}
	// Parent.
	switch {
	case is.forceParent != nil:
		is.parent = is.forceParent
	case is.parentKey != "":
		is.parent = keys[is.parentKey]
	case !is.fixture && !is.bare && is.typ != "epic" && len(p.epics) > 0 && rng.IntN(100) < 45:
		is.parent = p.epics[rng.IntN(len(p.epics))]
	}
	if is.typ == "epic" && !is.fixture {
		p.epics = append(p.epics, is)
	}
	// Dates, sprint, labels.
	switch {
	case is.dueDays != nil:
		is.due = ymd(s.today.AddDate(0, 0, *is.dueDays))
	case is.fixture || is.bare:
	case is.typ == "epic":
		is.start = ymd(is.created)
		is.due = ymd(is.created.AddDate(0, 0, 30+rng.IntN(120)))
		if !done && is.due < ymd(s.today) && p.key != "WEB" && p.key != "API" {
			is.due = ymd(s.today.AddDate(0, 0, 14+rng.IntN(100)))
		}
	case done:
		if rng.IntN(100) < 30 {
			is.due = ymd(is.created.AddDate(0, 0, 7+rng.IntN(48)))
		}
	case rng.IntN(100) < 3:
		is.due = ymd(s.today.AddDate(0, 0, -(1 + rng.IntN(30))))
	case rng.IntN(100) < 22:
		is.due = ymd(s.today.AddDate(0, 0, 3+rng.IntN(58)))
	}
	if is.typ == "epic" && is.start == "" && is.dueDays != nil {
		is.start = ymd(is.created)
	}
	if !is.fixture && !is.bare && !is.untriaged {
		for _, k := range rng.Perm(len(p.labels))[:[]int{0, 1, 1, 2, 2, 3, 4}[rng.IntN(7)]] {
			is.labels = append(is.labels, p.labels[k])
		}
	}
	for _, name := range is.labelNames {
		for k, l := range labelSeeds {
			if l.Name == name {
				is.labels = append(is.labels, p.labels[k])
			}
		}
	}
	// Watchers and comments.
	if !is.bare {
		is.watchers = append(is.watchers, is.reporter)
		if is.assignee != 0 {
			is.watchers = append(is.watchers, is.assignee)
		}
		if !is.fixture {
			for n := []int{0, 0, 1, 1, 2, 3}[rng.IntN(6)] + pick(s.cfg.full(), 1, 0)*rng.IntN(2); n > 0; n-- {
				w := s.staffOf(p)
				is.watchers = append(is.watchers, w)
			}
		}
	}
	s.comments(is)
}

func (s *seeder) comments(is *seedIssue) {
	if is.bare || is.untriaged {
		return
	}
	n := is.commentN
	if n == 0 && !is.fixture && s.rng.IntN(1000) < s.cfg.commentsPerThousand() {
		n = 1 + s.rng.IntN(4)
	}
	if n > 0 && is.commentN > 0 {
		n = max(5, min(is.commentN, s.cfg.Issues*is.commentN/300))
	}
	p := is.p
	authorOf := func(k int) int64 {
		switch {
		case k%3 == 1 && is.assignee != 0:
			return is.assignee
		case k%3 == 2:
			return s.staffOf(p)
		}
		return is.reporter
	}
	first := func(id int64) string {
		for _, u := range s.users {
			if u.id == id {
				return strings.ToLower(strings.ReplaceAll(u.name, " ", "."))
			}
		}
		return "team"
	}
	sl := commentSlots{
		key:      is.p.key + "-" + itoa(is.number),
		dup:      is.p.key + "-" + itoa(max(1, is.number-1-is.number%5)),
		reporter: first(is.reporter),
		helper:   first(is.reporter),
		release:  strings.ToLower(is.p.key) + " 1." + itoa(20+is.number%6),
	}
	if is.assignee != 0 {
		sl.helper = first(is.assignee)
	}
	switch is.p.key {
	case "WEB":
		sl.release = "web 4." + itoa(9+is.number%4)
	case "API":
		sl.release = "api 2026." + itoa(8+is.number%4)
	}
	step := 7 * time.Hour
	if is.commentN > 0 {
		step = 3 * time.Hour
	}
	t := is.created
	for k := 0; k < n; k++ {
		t = workTime(t.Add(step))
		if t.After(s.now) {
			t = s.now
		}
		is.comments = append(is.comments, seedComment{t, authorOf(k), situationalComment(sl, is.id, k)})
	}
	for _, c := range is.extra {
		t = workTime(t.Add(step))
		if t.After(s.now) {
			t = s.now
		}
		is.comments = append(is.comments, seedComment{t, s.who(c.author), c.body})
	}
	if len(is.comments) > 0 && is.comments[len(is.comments)-1].at.After(is.updated) && !is.fixture {
		is.updated = is.comments[len(is.comments)-1].at
	}
}

// path is the statuses an issue passes on its way to a final one.
func (p *seedProject) path(final string) []string {
	if c := p.cancelled(); c != "" && final == c {
		return []string{p.flow[0].key, final}
	}
	var out []string
	for i := 0; i <= p.indexOf(final); i++ {
		out = append(out, p.flow[i].key)
	}
	return out
}

// epicRule: an epic is done only when all its children are. An epic that is done with an open
// child goes back to the last status before the finish.
func (s *seeder) epicRule() {
	open := map[*seedIssue]bool{}
	for _, is := range s.issues {
		if is.parent != nil {
			if cat := is.p.flow[is.p.indexOf(is.status)].cat; cat != "done" {
				open[is.parent] = true
			}
		}
	}
	for e := range open {
		if cat := e.p.flow[e.p.indexOf(e.status)].cat; cat != "done" {
			continue
		}
		for len(e.steps) > 0 && e.p.flow[e.p.indexOf(e.steps[len(e.steps)-1].new)].cat == "done" {
			e.steps = e.steps[:len(e.steps)-1]
			e.version--
		}
		e.status = e.p.initial()
		if len(e.steps) > 0 {
			e.status = e.steps[len(e.steps)-1].new
			e.updated = e.steps[len(e.steps)-1].at
		} else {
			e.updated = e.created
		}
		e.closed, e.resolution = time.Time{}, ""
		if len(e.steps) == 0 {
			e.status = e.p.initial()
		}
	}
}

// duplicatesOfTitles gives eight of the issues in the triage queue the title of an open issue
// (near-duplicates for the triage screens to find).
func (s *seeder) duplicatesOfTitles() {
	var victims []*seedIssue
	for _, is := range s.issues {
		if !is.fixture && !is.untriaged && is.typ != "epic" && (is.p.key == "WEB" || is.p.key == "API") && is.p.flow[is.p.indexOf(is.status)].cat != "done" && !is.created.IsZero() {
			victims = append(victims, is)
		}
	}
	n := 0
	for _, is := range s.issues {
		if !is.untriaged || is.fixture || is.noSteps || n >= 8 || (is.p.key != "WEB" && is.p.key != "API") {
			continue
		}
		for k := 0; k < len(victims); k++ {
			v := victims[(n*7+k*3)%len(victims)]
			if !v.created.Before(is.created) || v.p != is.p {
				continue
			}
			switch n % 4 {
			case 0:
				is.title = strings.ToLower(v.title[:1]) + v.title[1:]
			case 1:
				is.title = v.title + " - again"
			case 2:
				is.title = "Same as '" + v.title + "'?"
			default:
				is.title = "URGENT " + v.title
			}
			is.typ = v.typ
			n++
			break
		}
	}
}

func (s *seeder) insertIssues(keys map[string]*seedIssue) {
	ins, err := s.tx.Prepare(`INSERT INTO issues(id,project,number,type,title,description,status,priority,estimate,has_estimate,assignee,reporter,sprint,parent,start_date,due_date,rank,resolution,triaged_at,started_at,closed_at,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		s.err = err
		return
	}
	defer ins.Close()
	insLabel, _ := s.tx.Prepare(`INSERT OR IGNORE INTO issue_labels VALUES(?,?)`)
	insWatch, _ := s.tx.Prepare(`INSERT OR IGNORE INTO watchers VALUES(?,?)`)
	insCom, _ := s.tx.Prepare(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`)
	defer insLabel.Close()
	defer insWatch.Close()
	defer insCom.Close()
	nullable := func(v int64) any {
		if v == 0 {
			return nil
		}
		return v
	}
	text := func(t time.Time) string {
		if t.IsZero() {
			return ""
		}
		return stamp(t)
	}
	for _, is := range s.issues {
		var parent any
		if is.parent != nil {
			parent = is.parent.id
		}
		triaged := ""
		if is.triaged {
			triaged = stamp(is.created)
			if s.isGuest(is.reporter) {
				triaged = stamp(is.created.Add(4 * time.Hour))
			}
		}
		var sprint int64
		if is.curSp != nil {
			sprint = is.curSp.id
		}
		if _, s.err = ins.Exec(is.id, is.p.id, is.number, is.typ, is.title, is.desc, is.cur, is.priority, is.estimate, b2i(is.hasEst), nullable(is.assignee), is.reporter, nullable(sprint), parent, is.start, is.due,
			is.id*1024, is.resolution, triaged, text(is.started), text(is.closed), is.ver, stamp(is.created), stamp(is.updated)); s.err != nil {
			return
		}
		for _, l := range is.labels {
			insLabel.Exec(is.id, l)
		}
		for _, w := range is.watchers {
			insWatch.Exec(is.id, w)
		}
		for _, c := range is.comments {
			if _, s.err = insCom.Exec(is.id, c.author, c.body, stamp(c.at)); s.err != nil {
				return
			}
		}
	}
}

// links: the fixtures' blockers first, then a random set of relations between ordinary issues.
// "blocks" always points from the older issue to the newer one, so no cycle can form; a
// duplicate is a finished issue that points at an older one.
func (s *seeder) links(keys map[string]*seedIssue) {
	for _, is := range s.issues {
		for _, b := range is.blockedBy {
			if src := keys[b]; src != nil {
				s.exec(`INSERT OR IGNORE INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,'blocks',?,?)`, src.id, is.id, is.reporter, stamp(is.created.Add(time.Hour)))
			}
		}
	}
	var pool []*seedIssue
	for _, is := range s.issues {
		if !is.fixture && !is.untriaged && is.typ != "epic" {
			pool = append(pool, is)
		}
	}
	if len(pool) < 10 {
		return
	}
	want := len(pool) / 7
	for tries := 0; tries < want*3 && want > 0; tries++ {
		a, b := pool[s.rng.IntN(len(pool))], pool[s.rng.IntN(len(pool))]
		if a == b {
			continue
		}
		if a.id > b.id {
			a, b = b, a
		}
		kind := []string{"blocks", "blocks", "relates", "relates", "duplicates"}[s.rng.IntN(5)]
		src, dst := a, b
		if kind == "duplicates" {
			src, dst = b, a // the newer issue duplicates the older one
			if src.p.flow[src.p.indexOf(src.status)].cat != "done" {
				continue
			}
			s.exec(`UPDATE issues SET resolution='duplicate' WHERE id=?`, src.id)
		}
		s.exec(`INSERT OR IGNORE INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,?,?,?)`, src.id, dst.id, kind, src.reporter, stamp(b.created.Add(2*time.Hour)))
		want--
	}
}
