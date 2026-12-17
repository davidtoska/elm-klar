package main

import (
	"database/sql"
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"
)

// The three workflow templates of section 3 in both languages, the key-free check, the create
// from a template and the workflow editor's save with every rule of 5.2 and the remap.

var templateKeys = []string{"scrum", "kanban", "simple"}

// norwegian names the template statuses and transitions in Norwegian (status names are data,
// but a new project's are created in the creator's language).
var norwegian = map[string]string{
	"Backlog": "Etterslep", "To do": "Å gjøre", "In progress": "Pågår", "In review": "Til gjennomgang",
	"Done": "Ferdig", "Cancelled": "Avbrutt", "Ready": "Klar", "Doing": "Under arbeid", "Review": "Gjennomgang",
	"Plan": "Planlegg", "Move to backlog": "Flytt til etterslep", "Start work": "Start arbeid", "Put back": "Legg tilbake",
	"Request review": "Be om gjennomgang", "Finish": "Fullfør", "Request changes": "Be om endringer", "Approve": "Godkjenn",
	"Cancel": "Avbryt", "Reopen": "Gjenåpne", "Pull": "Trekk",
}

type WorkflowStatus struct {
	Key        string `json:"key"`
	Name       string `json:"name"`
	Category   string `json:"category"`
	WipLimit   *int   `json:"wipLimit"`
	Resolution string `json:"resolution"`
	Initial    bool   `json:"initial"`
}

type Workflow struct {
	Mode        string           `json:"mode"`
	Statuses    []WorkflowStatus `json:"statuses"`
	Transitions []TransitionInfo `json:"transitions"`
}

type WorkflowTemplate struct {
	Key         string `json:"key"`
	Name        string `json:"name"`
	Description string `json:"description"`
	Workflow
}

func templateFor(c *Ctx, key string) Workflow {
	no := c.Say("en", "no") == "no"
	say := func(s string) string {
		if no && norwegian[s] != "" {
			return norwegian[s]
		}
		return s
	}
	sts, trs, mode := workflowFor(key, "")
	w := Workflow{Mode: mode, Statuses: []WorkflowStatus{}, Transitions: []TransitionInfo{}}
	for i, st := range sts {
		ws := WorkflowStatus{Key: st.key, Name: say(st.name), Category: st.cat, Resolution: st.res, Initial: i == 0}
		if st.limit > 0 {
			n := st.limit
			ws.WipLimit = &n
		}
		w.Statuses = append(w.Statuses, ws)
	}
	for _, t := range trs {
		w.Transitions = append(w.Transitions, TransitionInfo{From: t.from, To: t.to, Name: say(t.name)})
	}
	return w
}

func (s *Server) workflowTemplates(c *Ctx) (any, error) {
	items := []WorkflowTemplate{}
	for _, k := range templateKeys {
		t := WorkflowTemplate{Key: k, Workflow: templateFor(c, k)}
		switch k {
		case "scrum":
			t.Name, t.Description = "Scrum", c.Say("Sprints, a backlog and a review step; strict transitions.", "Sprinter, etterslep og et gjennomgangssteg; faste overganger.")
		case "kanban":
			t.Name, t.Description = "Kanban", c.Say("A pull flow with WIP limits on Doing and Review; strict transitions.", "En trekkflyt med WIP-grenser på Under arbeid og Gjennomgang; faste overganger.")
		default:
			t.Name, t.Description = c.Say("Simple", "Enkel"), c.Say("Three statuses and free moves between them.", "Tre statuser og frie flytt mellom dem.")
		}
		items = append(items, t)
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}

func (s *Server) keyFree(c *Ctx) (any, error) {
	key := strings.ToUpper(strings.TrimSpace(c.Param("key")))
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM projects WHERE key=?`, key).Scan(&n)
	return map[string]any{"free": n == 0 && projectKeyPattern.MatchString(key), "valid": projectKeyPattern.MatchString(key)}, nil
}

// workflowFull reads a project's whole workflow for the editor.
func workflowFull(db DB, project int64) (Workflow, error) {
	w := Workflow{Statuses: []WorkflowStatus{}}
	if err := db.QueryRow(`SELECT workflow_mode FROM projects WHERE id=?`, project).Scan(&w.Mode); err != nil {
		return w, err
	}
	rows, err := db.Query(`SELECT key,name,category,wip_limit,resolution,is_initial FROM workflow_statuses WHERE project=? ORDER BY position`, project)
	if err != nil {
		return w, err
	}
	for rows.Next() {
		var st WorkflowStatus
		var lim sql.NullInt64
		if err = rows.Scan(&st.Key, &st.Name, &st.Category, &lim, &st.Resolution, &st.Initial); err != nil {
			rows.Close()
			return w, err
		}
		if lim.Valid {
			n := int(lim.Int64)
			st.WipLimit = &n
		}
		w.Statuses = append(w.Statuses, st)
	}
	rows.Close()
	w.Transitions, err = transitionsOf(db, project)
	return w, err
}

// checkWorkflow applies the rules of 5.2 and answers field messages by path.
func checkWorkflow(c *Ctx, w Workflow) map[string]string {
	bad := map[string]string{}
	keys := map[string]bool{}
	cats := map[string]bool{}
	initial := ""
	nInitial := 0
	for i, st := range w.Statuses {
		field := fmt.Sprintf("statuses.%d", i)
		switch {
		case !statusKeyPattern.MatchString(st.Key):
			bad[field+".key"] = c.Say("Use lower-case letters, digits and underscores.", "Bruk små bokstaver, sifre og understrek.")
		case keys[st.Key]:
			bad[field+".key"] = c.Say("Each key can appear once.", "Hver nøkkel kan bare brukes én gang.")
		}
		if strings.TrimSpace(st.Name) == "" || utf8.RuneCountInString(st.Name) > 40 {
			bad[field+".name"] = c.Say("Enter a name of 1 to 40 characters.", "Skriv inn et navn på 1 til 40 tegn.")
		}
		if st.Category != "todo" && st.Category != "doing" && st.Category != "done" {
			bad[field+".category"] = c.Say("Choose todo, doing or done.", "Velg todo, doing eller done.")
		}
		if st.WipLimit != nil {
			if st.Category == "done" {
				bad[field+".wipLimit"] = c.Say("A done status has no WIP limit.", "En status i Ferdig har ingen WIP-grense.")
			} else if *st.WipLimit < 1 || *st.WipLimit > 50 {
				bad[field+".wipLimit"] = c.Say("Use a limit from 1 to 50.", "Bruk en grense fra 1 til 50.")
			}
		}
		if st.Initial {
			nInitial++
			initial = st.Key
		}
		keys[st.Key] = true
		cats[st.Category] = true
	}
	switch {
	case len(w.Statuses) < 2 || len(w.Statuses) > 12:
		bad["statuses"] = c.Say("A workflow has 2 to 12 statuses.", "En arbeidsflyt har 2 til 12 statuser.")
	case !cats["todo"] || !cats["done"]:
		bad["statuses"] = c.Say("A workflow needs at least one todo and one done status.", "En arbeidsflyt trenger minst én todo- og én done-status.")
	case nInitial != 1:
		bad["statuses"] = c.Say("Mark exactly one status as the initial one.", "Merk nøyaktig én status som startstatus.")
	}
	if w.Mode != "free" && w.Mode != "strict" {
		bad["mode"] = c.Say("Choose free or strict.", "Velg fri eller streng.")
	}
	names := map[string]bool{}
	pairs := map[string]bool{}
	next := map[string][]string{}
	for i, t := range w.Transitions {
		field := fmt.Sprintf("transitions.%d", i)
		switch {
		case !keys[t.From] || !keys[t.To] || t.From == t.To:
			bad[field] = c.Say("A transition joins two different statuses of this workflow.", "En overgang går mellom to ulike statuser i denne arbeidsflyten.")
		case pairs[t.From+">"+t.To]:
			bad[field] = c.Say("This transition is there twice.", "Denne overgangen finnes to ganger.")
		case strings.TrimSpace(t.Name) == "" || utf8.RuneCountInString(t.Name) > 40:
			bad[field+".name"] = c.Say("Enter a name of 1 to 40 characters.", "Skriv inn et navn på 1 til 40 tegn.")
		case names[t.From+">"+strings.TrimSpace(t.Name)]:
			bad[field+".name"] = c.Say("Transitions out of one status need different names.", "Overganger fra én status må ha ulike navn.")
		}
		pairs[t.From+">"+t.To] = true
		names[t.From+">"+strings.TrimSpace(t.Name)] = true
		next[t.From] = append(next[t.From], t.To)
	}
	if w.Mode == "strict" && initial != "" && bad["statuses"] == "" {
		seen := map[string]bool{initial: true}
		queue := []string{initial}
		for len(queue) > 0 {
			k := queue[0]
			queue = queue[1:]
			for _, to := range next[k] {
				if !seen[to] {
					seen[to] = true
					queue = append(queue, to)
				}
			}
		}
		for i, st := range w.Statuses {
			if !seen[st.Key] {
				bad[fmt.Sprintf("statuses.%d", i)] = fmt.Sprintf(c.Say("\"%s\" cannot be reached from the initial status.", "«%s» kan ikke nås fra startstatusen."), st.Name)
			}
		}
	}
	return bad
}

// writeWorkflow rewrites both tables. Statuses that stay keep their rows until the issues moved.
func writeWorkflow(db DB, project int64, w Workflow) error {
	if _, err := db.Exec(`DELETE FROM workflow_transitions WHERE project=?`, project); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE projects SET workflow_mode=? WHERE id=?`, w.Mode, project); err != nil {
		return err
	}
	for i, st := range w.Statuses {
		res := st.Resolution
		if st.Category == "done" && res != "wontfix" {
			res = "done"
		} else if st.Category != "done" {
			res = ""
		}
		var lim any
		if st.WipLimit != nil {
			lim = *st.WipLimit
		}
		if _, err := db.Exec(`INSERT INTO workflow_statuses(project,key,name,category,position,wip_limit,resolution,is_initial) VALUES(?,?,?,?,?,?,?,?)
 ON CONFLICT(project,key) DO UPDATE SET name=excluded.name,category=excluded.category,position=excluded.position,wip_limit=excluded.wip_limit,resolution=excluded.resolution,is_initial=excluded.is_initial`,
			project, st.Key, strings.TrimSpace(st.Name), st.Category, i, lim, res, b2i(st.Initial)); err != nil {
			return err
		}
	}
	for i, t := range w.Transitions {
		if _, err := db.Exec(`INSERT INTO workflow_transitions(project,from_status,to_status,name,position) VALUES(?,?,?,?,?)`, project, t.From, t.To, strings.TrimSpace(t.Name), i); err != nil {
			return err
		}
	}
	return nil
}

// putWorkflow takes the whole workflow, the project's version and a remap for removed statuses in use.
func (s *Server) putWorkflow(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "workflow.manage", id); err != nil {
		return nil, err
	}
	if err = requireWritable(c, id); err != nil {
		return nil, err
	}
	var in struct {
		Workflow
		Version *int              `json:"version"`
		Remap   map[string]string `json:"remap"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Mode == "" {
		in.Mode = "free"
	}
	var version int
	var key string
	if err = c.DB.QueryRow(`SELECT version,key FROM projects WHERE id=?`, id).Scan(&version, &key); err != nil {
		return nil, err
	}
	if in.Version != nil && *in.Version != version {
		p := c.Fail(http.StatusConflict, "conflict", "Someone else saved this workflow first. Reload it and make your change again.", "Noen andre lagret denne arbeidsflyten først. Last den på nytt og gjør endringen igjen.")
		cur, _ := workflowEditor(c.DB, id)
		p.Current = cur
		return nil, p
	}
	if len(in.Statuses) > 0 && !anyInitial(in.Statuses) {
		in.Statuses[0].Initial = true // the plain shape of S2b: the first status starts
	}
	bad := checkWorkflow(c, in.Workflow)
	keys := map[string]bool{}
	for _, st := range in.Statuses {
		keys[st.Key] = true
	}
	old, err := workflowOf(c.DB, id)
	if err != nil {
		return nil, err
	}
	type move struct {
		from, to string
	}
	moves := []move{}
	for _, st := range old {
		if keys[st.Key] {
			continue
		}
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM issues WHERE project=? AND status=?`, id, st.Key).Scan(&n)
		if n == 0 {
			continue
		}
		to, ok := in.Remap[st.Key]
		if !ok || !keys[to] {
			bad["remap."+st.Key] = fmt.Sprintf(c.Say("Choose where the %d issue(s) in \"%s\" go.", "Velg hvor de %d sakene i «%s» skal."), n, st.Name)
			continue
		}
		moves = append(moves, move{st.Key, to})
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if err = writeWorkflow(c.DB, id, in.Workflow); err != nil {
		return nil, err
	}
	moved := 0
	for _, m := range moves {
		ids := []int64{}
		rows, err := c.DB.Query(`SELECT id FROM issues WHERE project=? AND status=?`, id, m.from)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var n int64
			if err = rows.Scan(&n); err != nil {
				rows.Close()
				return nil, err
			}
			ids = append(ids, n)
		}
		rows.Close()
		for _, issue := range ids {
			before, err := loadIssue(c.DB, issue)
			if err != nil {
				return nil, err
			}
			rec := *before
			rec.Status = m.to
			if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
				return nil, err
			}
			moved++
		}
	}
	args := []any{id}
	ph := []string{}
	for k := range keys {
		ph = append(ph, "?")
		args = append(args, k)
	}
	if _, err = c.DB.Exec(`DELETE FROM workflow_statuses WHERE project=? AND key NOT IN (`+strings.Join(ph, ",")+`)`, args...); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE projects SET version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.Audit("update", "workflow", id, fmt.Sprintf("Changed the workflow of %s to %d statuses and %d transitions; %d issue(s) moved", key, len(in.Statuses), len(in.Transitions), moved), request(c)); err != nil {
		return nil, err
	}
	return workflowEditor(c.DB, id)
}

func anyInitial(list []WorkflowStatus) bool {
	for _, st := range list {
		if st.Initial {
			return true
		}
	}
	return false
}

// WorkflowEditor is what screen 18 loads: the workflow, the project's version and the issue
// count per status (the remap asks only for statuses in use).
type WorkflowEditor struct {
	Workflow
	ProjectID int64          `json:"projectId"`
	Key       string         `json:"key"`
	Template  string         `json:"template"`
	Version   int            `json:"version"`
	Counts    map[string]int `json:"counts"`
}

func workflowEditor(db DB, id int64) (*WorkflowEditor, error) {
	w, err := workflowFull(db, id)
	if err != nil {
		return nil, err
	}
	e := &WorkflowEditor{Workflow: w, ProjectID: id, Counts: map[string]int{}}
	if err = db.QueryRow(`SELECT key,template,version FROM projects WHERE id=?`, id).Scan(&e.Key, &e.Template, &e.Version); err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT status,count(*) FROM issues WHERE project=? AND deleted_at='' GROUP BY status`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var k string
		var n int
		if err = rows.Scan(&k, &n); err != nil {
			return nil, err
		}
		e.Counts[k] = n
	}
	return e, rows.Err()
}

func (s *Server) getWorkflow(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProjectVisible(c, id); err != nil {
		return nil, err
	}
	return workflowEditor(c.DB, id)
}
