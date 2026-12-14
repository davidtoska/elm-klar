package main

import (
	"database/sql"
	"fmt"
	"math"
	"math/rand/v2"
	"sort"
	"time"
)

// Demo sign-in personas (section 2 of the plan). The passwords are documented in README.md and
// follow tracker-<role>-<n>; only these users can sign in. Liam is a seeded reporter without one.
// The first five keep their positions: the saved views below belong to userIDs[0] and userIDs[2].
var demoUsers = []struct{ Name, Email, Role, Password, Title string }{
	{"Ada Nilsen", "ada@northwind.test", roleAdmin, "tracker-admin-1", "Workspace administrator"},
	{"Ivar Berg", "ivar@northwind.test", roleLead, "tracker-lead-1", "Engineering lead"},
	{"Mia Dahl", "mia@northwind.test", roleMember, "tracker-member-1", "Developer"},
	{"Ola Haugen", "ola@northwind.test", roleMember, "tracker-member-2", "Developer"},
	{"Vera Moen", "vera@northwind.test", roleViewer, "tracker-viewer-1", "Auditor"},
	{"Tora Lund", "tora@northwind.test", roleLead, "tracker-lead-2", "Mobile lead"},
	{"Gus Fjeld", "gus@fjordbank.test", roleGuest, "tracker-guest-1", "Customer contact, Fjordbank"},
	{"Hanne Vik", "hanne@nordkraft.test", roleGuest, "tracker-guest-2", "Customer contact, Nordkraft"},
	{"Liam Aasen", "liam@bergenmedia.test", roleGuest, "", "Customer contact, Bergen Media"},
}

var firstNames = []string{"Anna", "Bjorn", "Camilla", "Daniel", "Elin", "Fredrik", "Greta", "Henrik", "Ingrid", "Jonas", "Kari", "Lars", "Marte", "Nils", "Oda", "Per", "Ragnhild", "Sindre", "Tora", "Unni", "Vegard", "Wilma", "Yngve", "Aase", "Magnus", "Sofie", "Tobias", "Live", "Erik", "Hanna"}
var lastNames = []string{"Berg", "Dahl", "Eide", "Foss", "Haugen", "Lund", "Moen", "Nygaard", "Olsen", "Strand", "Solberg", "Vik", "Aas", "Brekke", "Hagen"}

var projectSeeds = []struct{ Key, Name, About string }{
	{"WEB", "Web Platform", "The customer-facing web application."},
	{"API", "Public API", "REST and webhook interfaces for partners."},
	{"MOB", "Mobile App", "iOS and Android clients."},
	{"INF", "Infrastructure", "Hosting, deployment and observability."},
	{"DAT", "Data Pipeline", "Ingest, warehouse and reports."},
	{"DSN", "Design System", "Components, tokens and guidelines."},
	{"BIL", "Billing", "Plans, invoices and payments."},
	{"SEC", "Security", "Access, audits and hardening."},
	{"SUP", "Customer Support", "Requests from customers; guests see only their own."},
	{"LAB", "Research Lab", "Private experiments of the mobile team."},
}

var labelSeeds = []struct{ Name, Color string }{
	{"frontend", "#2f6fdd"}, {"backend", "#6a4fc9"}, {"ux", "#d9558c"}, {"performance", "#e08a1e"}, {"security", "#c93c3c"},
	{"tech-debt", "#6b7280"}, {"customer", "#1f9d6b"}, {"accessibility", "#0e8aa6"}, {"docs", "#8a6d3b"}, {"release", "#4b5563"},
}

var titleVerbs = []string{"Fix", "Add", "Remove", "Improve", "Refactor", "Document", "Investigate", "Migrate", "Speed up", "Simplify", "Validate", "Cache"}
var titleObjects = []string{"login flow", "invoice export", "search index", "email templates", "permission checks", "dashboard charts", "upload limits", "retry logic", "audit trail", "notification settings", "pagination", "date handling", "webhook delivery", "cache invalidation", "onboarding wizard", "report scheduler", "session timeout", "rate limiting", "payment retries", "keyboard shortcuts", "dark theme", "import wizard", "role mapping", "health checks", "build pipeline", "error pages", "data export", "tenant settings", "address form", "tax rules"}
var titleTails = []string{"for large accounts", "on slow networks", "after the last release", "in Safari", "with empty data", "for new customers", "under load", "in the admin area", "for partners", "when offline", "before launch", "in the mobile layout", ""}

var epicNames = []string{"Self-service onboarding", "Multi-tenant settings", "Faster search", "Audit and compliance", "Partner API v2", "Offline mode", "Billing overhaul", "Accessibility pass", "Observability stack", "Data warehouse", "Design tokens", "Single sign-on", "Usage analytics", "Notification center", "Import and export", "Performance budget"}

type seedConfig struct{ Issues int }

var (
	fullSeed  = seedConfig{Issues: 12000}
	smallSeed = seedConfig{Issues: 300} // Go and browser tests
)

type seedIssue struct {
	id, project, number        int64
	typ, title, status         string
	priority, estimate         int
	assignee, reporter, sprint int64
	parent                     int64
	start, due                 string
	created, updated           time.Time
	labels                     []int64
	steps                      []seedStep
	comments                   int
	version                    int
}

type seedStep struct {
	at       time.Time
	field    string
	old, new string
	actor    int64
}

func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// seed fills an empty database with a deterministic company. The same configuration always
// produces the same rows.
func (s *Store) seed(cfg seedConfig) error {
	var n int
	if err := s.db.QueryRow(`SELECT count(*) FROM workspaces`).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return nil
	}
	rng := rand.New(rand.NewPCG(20260101, 7))
	pick := func(n int) int { return rng.IntN(n) }
	anchor := time.Date(2026, 12, 7, 18, 0, 0, 0, time.UTC)
	first := time.Date(2026, 1, 5, 8, 0, 0, 0, time.UTC)

	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	exec := func(q string, args ...any) int64 {
		if err != nil {
			return 0
		}
		var res sql.Result
		res, err = tx.Exec(q, args...)
		if err != nil {
			err = fmt.Errorf("%s: %w", q[:min(len(q), 40)], err)
			return 0
		}
		id, _ := res.LastInsertId()
		return id
	}

	exec(`INSERT INTO workspaces(id,name) VALUES(1,'Northwind Labs')`)

	// Users: the demo personas first, then the rest of the company without passwords.
	var userIDs, memberIDs []int64
	for _, u := range demoUsers {
		hash := ""
		if u.Password != "" {
			hash = hashPassword(u.Password)
		}
		id := exec(`INSERT INTO users(workspace,email,name,role,title,password_hash) VALUES(1,?,?,?,?,?)`, u.Email, u.Name, u.Role, u.Title, hash)
		userIDs = append(userIDs, id)
		if u.Role != roleViewer && u.Role != roleGuest {
			memberIDs = append(memberIDs, id)
		}
	}
	for i := 0; i < 55; i++ {
		name := firstNames[i%len(firstNames)] + " " + lastNames[(i*7+i/len(firstNames))%len(lastNames)]
		role := roleMember
		if i%11 == 10 {
			role = roleViewer
		}
		email := fmt.Sprintf("user%02d@northwind.test", i+1)
		id := exec(`INSERT INTO users(workspace,email,name,role) VALUES(1,?,?,?)`, email, name, role)
		userIDs = append(userIDs, id)
		if role != roleViewer {
			memberIDs = append(memberIDs, id)
		}
	}

	// Projects, workflows, members, labels, sprints.
	type projectInfo struct {
		id      int64
		flow    []string
		members []int64
		labels  []int64
		sprints []int64
		starts  []time.Time
		states  []string
		epics   []int64
		weight  int
		nextNum int64
	}
	projects := make([]*projectInfo, len(projectSeeds))
	for i, ps := range projectSeeds {
		lead := memberIDs[pick(len(memberIDs))]
		switch ps.Key { // the leads of section 2: Ivar leads WEB and API, Tora leads MOB
		case "WEB", "API":
			lead = userIDs[1]
		case "MOB", "LAB":
			lead = userIDs[5]
		}
		pid := exec(`INSERT INTO projects(workspace,key,name,description,lead,created_at) VALUES(1,?,?,?,?,?)`, ps.Key, ps.Name, ps.About, lead, stamp(first))
		p := &projectInfo{id: pid, weight: 3 + (len(projectSeeds)-i)%5, nextNum: 1}
		flow := defaultWorkflow
		if ps.Key == "MOB" {
			flow = []StatusInfo{{"backlog", "Backlog", "todo", 0}, {"todo", "To do", "todo", 1}, {"in_progress", "In progress", "doing", 2}, {"blocked", "Blocked", "doing", 3}, {"review", "In review", "doing", 4}, {"done", "Done", "done", 5}}
		}
		for _, st := range flow {
			exec(`INSERT INTO workflow_statuses(project,key,name,category,position) VALUES(?,?,?,?,?)`, pid, st.Key, st.Name, st.Category, st.Position)
			p.flow = append(p.flow, st.Key)
		}
		for _, k := range rng.Perm(len(memberIDs))[:16] {
			exec(`INSERT INTO project_members(project,user) VALUES(?,?)`, pid, memberIDs[k])
			p.members = append(p.members, memberIDs[k])
		}
		exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?)`, pid, lead)
		switch ps.Key { // section 2: who is on which project
		case "WEB":
			exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?),(?,?)`, pid, userIDs[2], pid, userIDs[3])
		case "API", "DSN":
			exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?)`, pid, userIDs[2])
		case "MOB":
			exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?)`, pid, userIDs[3])
		case "SUP": // the three customer contacts
			exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?),(?,?),(?,?)`, pid, userIDs[6], pid, userIDs[7], pid, userIDs[8])
		case "LAB":
			exec(`UPDATE projects SET visibility='private' WHERE id=?`, pid)
		}
		for _, l := range labelSeeds {
			p.labels = append(p.labels, exec(`INSERT INTO labels(project,name,color) VALUES(?,?,?)`, pid, l.Name, l.Color))
		}
		for k := 0; k < 15; k++ {
			start := time.Date(2026, 11, 30, 0, 0, 0, 0, time.UTC).AddDate(0, 0, 14*(k-12))
			state := "closed"
			switch {
			case k == 12:
				state = "active"
			case k > 12:
				state = "planned"
			}
			capacity := 150 + pick(120)
			sid := exec(`INSERT INTO sprints(project,name,goal,state,start_date,end_date,capacity,created_at) VALUES(?,?,?,?,?,?,?,?)`,
				pid, fmt.Sprintf("%s Sprint %d", ps.Key, k+1), "", state, start.Format("2006-01-02"), start.AddDate(0, 0, 13).Format("2006-01-02"), capacity, stamp(start.AddDate(0, 0, -14)))
			p.sprints = append(p.sprints, sid)
			p.starts = append(p.starts, start)
			p.states = append(p.states, state)
		}
		projects[i] = p
	}
	if err != nil {
		return err
	}

	// Issues are generated in the order they are created, so ids and numbers follow time.
	total := cfg.Issues
	times := make([]time.Time, total)
	for i := range times {
		u := rng.Float64()
		times[i] = first.Add(time.Duration(float64(anchor.Sub(first)) * math.Pow(u, 0.75)))
	}
	sort.Slice(times, func(a, b int) bool { return times[a].Before(times[b]) })
	weightSum := 0
	for _, p := range projects {
		weightSum += p.weight
	}
	issues := make([]*seedIssue, total)
	byID := map[int64]*seedIssue{}
	for i := 0; i < total; i++ {
		w := pick(weightSum)
		var p *projectInfo
		for _, c := range projects {
			if w < c.weight {
				p = c
				break
			}
			w -= c.weight
		}
		is := &seedIssue{id: int64(i + 1), project: p.id, number: p.nextNum, created: times[i], version: 1}
		p.nextNum++
		// Type.
		switch r := pick(100); {
		case r < 4:
			is.typ = "epic"
		case r < 44:
			is.typ = "story"
		case r < 74:
			is.typ = "task"
		default:
			is.typ = "bug"
		}
		if is.typ == "epic" {
			is.title = epicNames[pick(len(epicNames))]
			if pick(2) == 0 {
				is.title += " " + fmt.Sprint(2026+pick(2))
			}
			p.epics = append(p.epics, is.id)
		} else {
			is.title = titleVerbs[pick(len(titleVerbs))] + " " + titleObjects[pick(len(titleObjects))]
			if t := titleTails[pick(len(titleTails))]; t != "" {
				is.title += " " + t
			}
			if is.typ == "bug" && pick(3) == 0 {
				is.title = "Crash: " + is.title
			}
		}
		switch r := pick(100); {
		case r < 25:
			is.priority = 1
		case r < 70:
			is.priority = 2
		case r < 92:
			is.priority = 3
		default:
			is.priority = 4
		}
		if is.typ != "epic" {
			is.estimate = []int{0, 1, 1, 2, 2, 3, 3, 5, 5, 8, 13}[pick(11)]
		}
		is.reporter = p.members[pick(len(p.members))]
		if pick(100) < 88 {
			is.assignee = p.members[pick(len(p.members))]
		}
		if is.typ != "epic" && len(p.epics) > 0 && pick(100) < 45 {
			is.parent = p.epics[pick(len(p.epics))]
			if is.parent == is.id {
				is.parent = 0
			}
		}
		// Status: older issues are mostly done.
		age := anchor.Sub(is.created).Hours() / 24
		doneChance := 0.9 * min(1, age/70)
		last := len(p.flow) - 1
		final := 0
		switch r := rng.Float64(); {
		case r < doneChance:
			final = last
		default:
			final = pick(last) // todo .. review
			if age < 5 && pick(2) == 0 {
				final = 0
			}
		}
		is.status = p.flow[final]
		// Movement through the workflow.
		path := []string{}
		for _, k := range p.flow[:final+1] {
			if k != "blocked" || k == p.flow[final] {
				path = append(path, k)
			}
		}
		span := min(age, float64(2+pick(38)))
		is.updated = is.created
		for k := 1; k < len(path); k++ {
			at := is.created.Add(time.Duration(float64(24*time.Hour) * span * float64(k) / float64(len(path))))
			if at.After(anchor) {
				at = anchor
			}
			actor := is.reporter
			if is.assignee != 0 {
				actor = is.assignee
			}
			is.steps = append(is.steps, seedStep{at, "status", path[k-1], path[k], actor})
			is.updated = at
		}
		if pick(100) < 20 {
			at := is.created.Add(time.Duration(float64(time.Hour) * (1 + float64(pick(48)))))
			if at.After(anchor) {
				at = anchor
			}
			is.steps = append(is.steps, seedStep{at, "priority", "medium", priorityNames[is.priority], is.reporter})
			if at.After(is.updated) {
				is.updated = at
			}
		}
		sort.Slice(is.steps, func(a, b int) bool { return is.steps[a].at.Before(is.steps[b].at) })
		is.version = 1 + len(is.steps)
		if pick(100) < 25 {
			is.comments = 1 + pick(6)
		}
		// Sprint by the day the work happened.
		if is.typ != "epic" {
			work := is.created.AddDate(0, 0, pick(10))
			if final == last {
				work = is.updated
			}
			for k := range p.sprints {
				if !work.Before(p.starts[k]) && work.Before(p.starts[k].AddDate(0, 0, 14)) && p.states[k] != "planned" {
					if final == last || p.states[k] == "active" {
						is.sprint = p.sprints[k]
					}
				}
			}
			if is.sprint == 0 && final != last && pick(100) < 25 {
				is.sprint = p.sprints[13+pick(2)]
			}
		}
		// Dates.
		if is.typ == "epic" {
			is.start = is.created.Format("2006-01-02")
			is.due = is.created.AddDate(0, 0, 30+pick(120)).Format("2006-01-02")
		} else if pick(100) < 30 {
			is.due = is.created.AddDate(0, 0, 7+pick(55)).Format("2006-01-02")
		}
		for _, k := range rng.Perm(len(p.labels))[:pick(4)] {
			is.labels = append(is.labels, p.labels[k])
		}
		issues[i] = is
		byID[is.id] = is
	}
	// An epic is done only when all its children are.
	for _, is := range issues {
		if is.parent == 0 {
			continue
		}
		parent := byID[is.parent]
		if parent == nil {
			continue
		}
		var p *projectInfo
		for _, c := range projects {
			if c.id == parent.project {
				p = c
			}
		}
		if is.status != p.flow[len(p.flow)-1] && parent.status == p.flow[len(p.flow)-1] {
			parent.status = "in_progress"
			parent.steps = parent.steps[:0]
		}
	}

	if err != nil {
		return err
	}
	insIssue, perr := tx.Prepare(`INSERT INTO issues(id,project,number,type,title,description,status,priority,estimate,assignee,reporter,sprint,parent,start_date,due_date,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if perr != nil {
		return perr
	}
	insLabel, _ := tx.Prepare(`INSERT INTO issue_labels VALUES(?,?)`)
	insAct, _ := tx.Prepare(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,?,?,?,?,?)`)
	insCom, _ := tx.Prepare(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`)
	commentTexts := []string{"I can reproduce this on the latest build.", "Looks good to me, moving on.", "Blocked until the design is final.", "Can we split this into two issues?", "I added a test that covers the edge case.", "The customer asked about this again today.", "Estimate is too low, there is a migration involved.", "Fixed in the branch, waiting for review.", "Please check the Norwegian copy as well.", "This is a duplicate of an older ticket, but the scope here is wider."}
	for _, is := range issues {
		if err != nil {
			break
		}
		nullable := func(v int64) any {
			if v == 0 {
				return nil
			}
			return v
		}
		desc := "Describe the problem, the expected result and how to check it.\n\n- Steps\n- Expected\n- Actual"
		if _, err = insIssue.Exec(is.id, is.project, is.number, is.typ, is.title, desc, is.status, is.priority, is.estimate, nullable(is.assignee), is.reporter, nullable(is.sprint), nullable(is.parent), is.start, is.due, is.version, stamp(is.created), stamp(is.updated)); err != nil {
			return err
		}
		for _, l := range is.labels {
			if _, err = insLabel.Exec(is.id, l); err != nil {
				return err
			}
		}
		if _, err = insAct.Exec(is.id, is.reporter, "created", "", "", is.title, stamp(is.created)); err != nil {
			return err
		}
		for _, st := range is.steps {
			if _, err = insAct.Exec(is.id, st.actor, "changed", st.field, st.old, st.new, stamp(st.at)); err != nil {
				return err
			}
		}
		for k := 0; k < is.comments; k++ {
			at := is.created.Add(time.Duration(k+1) * 7 * time.Hour)
			if at.After(anchor) {
				at = anchor
			}
			author := is.reporter
			if k%2 == 1 && is.assignee != 0 {
				author = is.assignee
			}
			if _, err = insCom.Exec(is.id, author, commentTexts[(int(is.id)+k)%len(commentTexts)], stamp(at)); err != nil {
				return err
			}
			if _, err = insAct.Exec(is.id, author, "commented", "", "", "", stamp(at)); err != nil {
				return err
			}
		}
	}
	for _, p := range projects {
		exec(`UPDATE projects SET next_number=? WHERE id=?`, p.nextNum, p.id)
	}
	// SUP holds the customers' requests: the three guests report them in turn. One person is deactivated.
	exec(`UPDATE issues SET reporter=CASE id%3 WHEN 0 THEN ? WHEN 1 THEN ? ELSE ? END WHERE project=(SELECT id FROM projects WHERE key='SUP')`, userIDs[6], userIDs[7], userIDs[8])
	exec(`UPDATE users SET active=0, deactivated_at=? WHERE email='user05@northwind.test'`, stamp(anchor))
	// Saved views.
	exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'My open bugs','{"assignee":"me","type":"bug","open":"1"}',0,?)`, userIDs[2], stamp(anchor))
	exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'Urgent and open','{"priority":"urgent","open":"1"}',1,?)`, userIDs[0], stamp(anchor))
	exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,NULL,'Unassigned backlog','{"assignee":"none","sprint":"none","open":"1"}',1,?)`, userIDs[0], stamp(anchor))
	exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,?,'Ada Nilsen','SEED','','seed','workspace',1,?)`, stamp(anchor), userIDs[0], fmt.Sprintf("Seeded %d issues", total))
	if err != nil {
		return err
	}
	if err = finishRows(tx); err != nil {
		return err
	}
	return tx.Commit()
}
