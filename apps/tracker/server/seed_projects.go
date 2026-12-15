package main

import (
	"fmt"
	"strings"
	"time"
)

type wfStatus struct {
	key, name, cat, res string
	limit               int
}

type wfTransition struct{ from, to, name string }

type seedSprint struct {
	id               int64
	n                int
	name             string
	project          *seedProject
	state            string
	start, end       time.Time
	from, until      time.Time // the instants of the first and the one after the last moment
	startAt, closeAt time.Time // the start on the first morning, the close on the last afternoon
	// The replay's state and output.
	live                                   string
	rows                                   []*sprintRow
	rowOf                                  map[*seedIssue]*sprintRow
	committedPts, committedN, completedPts int
}

type seedProject struct {
	id       int64
	lead     int64
	live     []*seedIssue // the issues the replay has created so far
	key      string
	template string
	flow     []wfStatus // the order of the workflow; a cancelled status comes last
	weight   int
	archived bool
	members  []int64
	labels   []int64
	sprints  []*seedSprint
	epics    []*seedIssue
	next     int64
	inStatus map[string]int // open issues per status, to hold the WIP limits
}

var projectDefs = []struct {
	key, name, about, template string
	weight                     int
	small                      bool
}{
	{"WEB", "Web Platform", "The customer-facing web application.", "scrum", 25, true},
	{"API", "Public API", "REST and webhook interfaces for partners.", "scrum", 20, true},
	{"MOB", "Mobile App", "iOS and Android clients.", "scrum", 12, false},
	{"INF", "Infrastructure", "Hosting, deployment and observability.", "kanban", 6, false},
	{"DAT", "Data Pipeline", "Ingest, warehouse and reports.", "scrum", 8, false},
	{"DSN", "Design System", "Components, tokens and guidelines.", "scrum", 5, false},
	{"BIL", "Billing", "Plans, invoices and payments.", "scrum", 7, false},
	{"INT", "Integrations", "Connectors to the tools customers already use.", "scrum", 5, false},
	{"SEC", "Security", "Access, audits and hardening.", "kanban", 4, false},
	{"SUP", "Customer Support", "Requests from customers; guests see only their own.", "kanban", 5, true},
	{"LAB", "Research Lab", "Private experiments of the mobile team.", "simple", 2, true},
	{"LEG", "Legacy Portal", "The retired portal, kept for reference (archived).", "simple", 1, false},
}

var labelSeeds = []struct{ Name, Color string }{
	{"frontend", "#2f6fdd"}, {"backend", "#6a4fc9"}, {"ux", "#d9558c"}, {"performance", "#e08a1e"}, {"security", "#c93c3c"},
	{"tech-debt", "#6b7280"}, {"customer", "#1f9d6b"}, {"accessibility", "#0e8aa6"}, {"docs", "#8a6d3b"}, {"release", "#4b5563"},
}

// workflowFor is one of the three templates of section 3 (Scrum, Kanban, Simple), with the
// limits of the plan and named transitions (one name per source status).
func workflowFor(template, key string) ([]wfStatus, []wfTransition, string) {
	switch template {
	case "scrum":
		return []wfStatus{
			{"backlog", "Backlog", "todo", "", 0}, {"todo", "To do", "todo", "", 0}, {"in_progress", "In progress", "doing", "", 0},
			{"review", "In review", "doing", "", 5}, {"done", "Done", "done", "done", 0}, {"cancelled", "Cancelled", "done", "wontfix", 0},
		}, []wfTransition{
			{"backlog", "todo", "Plan"}, {"todo", "backlog", "Move to backlog"}, {"todo", "in_progress", "Start work"},
			{"in_progress", "todo", "Put back"}, {"in_progress", "review", "Request review"}, {"in_progress", "done", "Finish"},
			{"review", "in_progress", "Request changes"}, {"review", "done", "Approve"},
			{"backlog", "cancelled", "Cancel"}, {"todo", "cancelled", "Cancel"}, {"in_progress", "cancelled", "Cancel"}, {"review", "cancelled", "Cancel"},
			{"done", "todo", "Reopen"}, {"cancelled", "backlog", "Reopen"},
		}, "strict"
	case "kanban":
		doing, review := 6, 4
		switch key {
		case "INF":
			doing = 12
		case "SEC":
			doing = 8
		}
		return []wfStatus{
			{"ready", "Ready", "todo", "", 0}, {"doing", "Doing", "doing", "", doing}, {"review", "Review", "doing", "", review}, {"done", "Done", "done", "done", 0},
		}, []wfTransition{
			{"ready", "doing", "Pull"}, {"doing", "ready", "Put back"}, {"doing", "review", "Request review"}, {"doing", "done", "Finish"},
			{"review", "doing", "Request changes"}, {"review", "done", "Approve"}, {"done", "ready", "Reopen"},
		}, "strict"
	}
	return []wfStatus{{"todo", "To do", "todo", "", 0}, {"in_progress", "In progress", "doing", "", 0}, {"done", "Done", "done", "done", 0}}, nil, "free"
}

func (p *seedProject) initial() string { return p.flow[0].key }

func (p *seedProject) indexOf(key string) int {
	for i, st := range p.flow {
		if st.key == key {
			return i
		}
	}
	return 0
}

// lastDone is the key of the ordinary done status (the one before a cancelled status).
func (p *seedProject) lastDone() string {
	for i := len(p.flow) - 1; i >= 0; i-- {
		if p.flow[i].cat == "done" && p.flow[i].res == "done" {
			return p.flow[i].key
		}
	}
	return p.flow[len(p.flow)-1].key
}

func (p *seedProject) cancelled() string {
	for _, st := range p.flow {
		if st.res == "wontfix" {
			return st.key
		}
	}
	return ""
}

func (p *seedProject) sprinted() bool { return p.template == "scrum" }

func (p *seedProject) active() *seedSprint {
	for _, sp := range p.sprints {
		if sp.state == "active" {
			return sp
		}
	}
	return nil
}

func (s *seeder) projectSet() {
	for _, d := range projectDefs {
		if !s.cfg.full() && !d.small {
			continue
		}
		p := &seedProject{key: d.key, template: d.template, weight: d.weight, next: 1, inStatus: map[string]int{}, archived: d.key == "LEG"}
		var transitions []wfTransition
		var mode string
		p.flow, transitions, mode = workflowFor(d.template, d.key)
		lead := s.staff[s.rng.IntN(len(s.staff))]
		switch d.key { // the leads of section 2: Ivar leads WEB and API, Tora leads MOB and LAB
		case "WEB", "API":
			lead = s.who("ivar@northwind.test")
		case "MOB", "LAB":
			lead = s.who("tora@northwind.test")
		}
		vis := "workspace"
		if d.key == "LAB" {
			vis = "private"
		}
		p.id = s.exec(`INSERT INTO projects(workspace,key,name,description,lead,visibility,template,workflow_mode,archived,color,created_at) VALUES(1,?,?,?,?,?,?,?,?,?,?)`,
			d.key, d.name, d.about, lead, vis, d.template, mode, b2i(p.archived), avatarColors[len(s.projects)%len(avatarColors)], stamp(s.start))
		for i, st := range p.flow {
			var limit any
			if st.limit > 0 {
				limit = st.limit
			}
			s.exec(`INSERT INTO workflow_statuses(project,key,name,category,position,wip_limit,resolution,is_initial) VALUES(?,?,?,?,?,?,?,?)`, p.id, st.key, st.name, st.cat, i, limit, st.res, b2i(i == 0))
		}
		for i, t := range transitions {
			s.exec(`INSERT INTO workflow_transitions(project,from_status,to_status,name,position) VALUES(?,?,?,?,?)`, p.id, t.from, t.to, t.name, i)
		}
		p.lead = lead
		s.members(p, lead)
		for _, l := range labelSeeds {
			p.labels = append(p.labels, s.exec(`INSERT INTO labels(project,name,color) VALUES(?,?,?)`, p.id, l.Name, l.Color))
		}
		if p.sprinted() {
			s.sprintGrid(p)
		}
		s.releases(p)
		s.projects = append(s.projects, p)
		s.byKey[p.key] = p
	}
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}

// members picks who works in a project (16 of the staff, the people of section 2 always).
func (s *seeder) members(p *seedProject, lead int64) {
	seen := map[int64]bool{}
	add := func(id int64) {
		if !seen[id] {
			seen[id] = true
			s.exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?)`, p.id, id)
			p.members = append(p.members, id)
		}
	}
	add(lead)
	for _, e := range s.mustMembers(p.key) {
		add(s.who(e))
	}
	n := 16
	if p.key == "LAB" {
		n = 6
	}
	for _, k := range s.rng.Perm(len(s.staff)) {
		if len(p.members) >= n {
			break
		}
		add(s.staff[k])
	}
	if p.key == "SUP" {
		for _, e := range []string{"gus@fjordbank.test", "hanne@nordkraft.test", "liam@bergenmedia.test"} {
			add(s.who(e))
		}
	}
}

func (s *seeder) mustMembers(key string) []string {
	switch key {
	case "WEB":
		return []string{"ada@northwind.test", "mia@northwind.test", "ola@northwind.test", "user05@northwind.test"}
	case "API":
		return []string{"mia@northwind.test", "user05@northwind.test"}
	case "DSN":
		return []string{"mia@northwind.test"}
	case "MOB":
		return []string{"ola@northwind.test"}
	case "LAB":
		return []string{"ada@northwind.test"}
	}
	return nil
}

// sprintGrid makes the sprints of one project around today. Every sprint project but API has an
// active sprint that contains today and two planned ones; API is between sprints: its last
// closed sprint ended on the last working day and the next one starts today.
func (s *seeder) sprintGrid(p *seedProject) {
	closed := s.cfg.closedSprints()
	noun := func(n int) string {
		if o := projectObjects[p.key]; len(o) > 0 {
			return o[n%len(o)]
		}
		return "the backlog"
	}
	var spans [][2]time.Time // start, end of each sprint in order
	var states []string
	if p.key == "API" {
		end := s.lastWorkingDay()
		for k := closed - 1; k >= 0; k-- {
			e := end.AddDate(0, 0, -14*k)
			spans = append(spans, [2]time.Time{e.AddDate(0, 0, -13), e})
			states = append(states, "closed")
		}
		for k := 0; k < 2; k++ {
			st := s.today.AddDate(0, 0, 14*k)
			spans = append(spans, [2]time.Time{st, st.AddDate(0, 0, 13)})
			states = append(states, "planned")
		}
	} else {
		activeStart := s.monday().AddDate(0, 0, -7*(len(s.projects)%2))
		for k := closed; k >= -2; k-- {
			st := activeStart.AddDate(0, 0, -14*k)
			spans = append(spans, [2]time.Time{st, st.AddDate(0, 0, 13)})
			switch {
			case k > 0:
				states = append(states, "closed")
			case k == 0:
				states = append(states, "active")
			default:
				states = append(states, "planned")
			}
		}
	}
	for i, sp := range spans {
		n := i + 1
		sprint := &seedSprint{n: n, name: fmt.Sprintf("%s Sprint %d", p.key, n), project: p, state: states[i], start: sp[0], end: sp[1], from: at(sp[0], 0, 0), until: at(sp[1].AddDate(0, 0, 1), 0, 0),
			startAt: at(sp[0], 8, 30), closeAt: at(sp[1], 17, 30).Add(30 * time.Second)} // no other seeded moment has seconds
		var startedAt, closedAt string
		if sprint.state != "planned" {
			startedAt = stamp(sprint.startAt)
		}
		if sprint.state == "closed" {
			closedAt = stamp(sprint.closeAt)
		}
		capacity := 80 + s.rng.IntN(60)
		sprint.id = s.exec(`INSERT INTO sprints(project,name,goal,state,start_date,end_date,capacity,created_at,started_at,closed_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
			p.id, sprint.name, sprintGoal(p.key, noun(n), n), sprint.state, ymd(sprint.start), ymd(sprint.end), capacity, stamp(at(sprint.start.AddDate(0, 0, -14), 9, 0)), startedAt, closedAt)
		p.sprints = append(p.sprints, sprint)
		if sprint.state != "closed" { // per-person capacity for what is running and what is coming
			total := 0
			for _, m := range p.members[:min(6, len(p.members))] {
				pts := 8 + s.rng.IntN(7)
				total += pts
				s.exec(`INSERT OR IGNORE INTO sprint_capacity(sprint,user,points) VALUES(?,?,?)`, sprint.id, m, pts)
			}
			s.exec(`UPDATE sprints SET capacity=? WHERE id=?`, total, sprint.id)
		}
	}
}

// releases are versions per project: web 4.12, api 2026.11, and so on; the newest two are planned.
func (s *seeder) releases(p *seedProject) {
	n := s.cfg.releasesFor(p.key)
	for k := 0; k < n; k++ {
		target := s.today.AddDate(0, 0, 30*(k-n+3))
		var name string
		switch p.key {
		case "WEB":
			name = fmt.Sprintf("web 4.%d", 12-(n-3-k))
		case "API":
			name = fmt.Sprintf("api %d.%02d", target.Year(), int(target.Month()))
		default:
			name = fmt.Sprintf("%s 1.%d", strings.ToLower(p.key), 20+k)
		}
		state, releasedAt := "released", stamp(at(target, 14, 0))
		switch {
		case target.After(s.today):
			state, releasedAt = "planned", ""
		case k < n/6:
			state = "archived"
		}
		s.exec(`INSERT OR IGNORE INTO releases(project,name,state,target_date,released_at,notes) VALUES(?,?,?,?,?,?)`, p.id, name, state, ymd(target), releasedAt, "Release notes of "+name+" (demo data).")
	}
}
