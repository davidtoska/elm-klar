package main

import (
	"database/sql"
	"errors"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// OrganisationDetail is the organisation page (screen 12): the row of the list, what the
// form edits, the SLA plans that apply to its tickets, twelve months of ticket counts and
// the open tickets that are due first.
type OrganisationDetail struct {
	Organisation
	Notes   string `json:"notes"`
	Version int    `json:"version"`
	// SlaPlans names the plans its tickets get: more than one when a plan matches a queue.
	SlaPlans    []string     `json:"slaPlans"`
	Months      []OrgMonth   `json:"months"`
	OpenTickets []OrgTicket  `json:"openTickets"`
	Allowed     OrgAllowance `json:"allowed"`
	// SlaPlanChanges is how many active tickets a save moved to another SLA plan.
	SlaPlanChanges int `json:"slaPlanChanges"`
}

type OrgAllowance struct {
	Edit bool `json:"edit"`
}

type OrgMonth struct {
	Key     string `json:"key"`
	Tickets int    `json:"tickets"`
}

type OrgTicket struct {
	ID       int64  `json:"id"`
	Subject  string `json:"subject"`
	Status   string `json:"status"`
	Priority string `json:"priority"`
	Queue    string `json:"queue"`
	SlaPlan  string `json:"slaPlan"`
	Assignee string `json:"assignee"`
}

func (c *Ctx) organisationDetail(id int64) (OrganisationDetail, error) {
	out := OrganisationDetail{SlaPlans: []string{}, Months: []OrgMonth{}, OpenTickets: []OrgTicket{}}
	vis := c.visibleTickets()
	org, err := scanOrg(c.DB.QueryRow("SELECT "+c.orgColumnList(vis)+" FROM "+orgFrom+` WHERE o.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return out, c.Fail(404, "notFound", "That organisation does not exist.", "Organisasjonen finnes ikke.")
	}
	if err != nil {
		return out, err
	}
	out.Organisation = org
	out.Allowed.Edit = c.User.Can("organisation.write")
	if err = c.DB.QueryRow(`SELECT notes,version FROM organisations WHERE id=?`, id).Scan(&out.Notes, &out.Version); err != nil {
		return out, err
	}
	if out.SlaPlans, err = c.plansFor(org.Plan); err != nil {
		return out, err
	}
	if out.Months, err = c.orgMonths(id, vis); err != nil {
		return out, err
	}
	rows, err := c.DB.Query(`SELECT t.id,t.subject,t.status,t.priority,q.name,COALESCE(p.name,''),COALESCE(u.name,'')
	  FROM tickets t JOIN queues q ON q.id=t.queue_id LEFT JOIN sla_plans p ON p.id=t.sla_plan_id LEFT JOIN users u ON u.id=t.assignee_id
	  WHERE t.org_id=? AND `+activeSQL+` AND `+vis+` ORDER BY t.next_due_at='',t.next_due_at,t.id LIMIT 10`, id)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	for rows.Next() {
		var t OrgTicket
		if err = rows.Scan(&t.ID, &t.Subject, &t.Status, &t.Priority, &t.Queue, &t.SlaPlan, &t.Assignee); err != nil {
			return out, err
		}
		out.OpenTickets = append(out.OpenTickets, t)
	}
	return out, rows.Err()
}

// plansFor names the SLA plans an organisation plan leads to, over the queues the user sees.
func (c *Ctx) plansFor(orgPlan string) ([]string, error) {
	plans, err := loadSlaPlans(c.DB)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT q.id FROM queues q WHERE ` + c.visibleQueues() + ` ORDER BY q.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	names := []string{}
	for rows.Next() {
		var queue int
		if err = rows.Scan(&queue); err != nil {
			return nil, err
		}
		if p := choosePlan(plans, orgPlan, queue); p != nil && !slices.Contains(names, p.Name) {
			names = append(names, p.Name)
		}
	}
	return names, rows.Err()
}

// orgMonths counts the tickets created in each of the last twelve calendar months.
func (c *Ctx) orgMonths(id int64, vis string) ([]OrgMonth, error) {
	today := localDay(c.Now()).Add(12 * time.Hour)
	first := time.Date(today.Year(), today.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -11, 0)
	out := make([]OrgMonth, 12)
	index := map[string]int{}
	for i := range out {
		out[i].Key = first.AddDate(0, i, 0).Format("2006-01")
		index[out[i].Key] = i
	}
	rows, err := c.DB.Query(`SELECT substr(t.created_day,1,7),COUNT(*) FROM tickets t WHERE t.org_id=? AND t.created_day>=? AND `+vis+` GROUP BY 1`,
		id, first.Format("2006-01-02"))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var key string
		var n int
		if err = rows.Scan(&key, &n); err != nil {
			return nil, err
		}
		if i, ok := index[key]; ok {
			out[i].Tickets = n
		}
	}
	return out, rows.Err()
}

func showOrganisation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return c.organisationDetail(id)
}

var organisationPlans = []string{"standard", "business", "enterprise"}

// planChanges lists the organisation's active tickets that get another SLA plan when its
// plan is orgPlan. It counts every queue: the change moves them all.
func planChanges(db DB, env *slaEnv, id int64, orgPlan string) ([]int64, error) {
	rows, err := db.Query(`SELECT t.id,t.queue_id,COALESCE(t.sla_plan_id,0) FROM tickets t WHERE t.org_id=? AND `+activeSQL+` ORDER BY t.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var ticket int64
		var queue, plan int
		if err = rows.Scan(&ticket, &queue, &plan); err != nil {
			return nil, err
		}
		if p := choosePlan(env.plans, orgPlan, queue); p != nil && p.ID != plan {
			out = append(out, ticket)
		}
	}
	return out, rows.Err()
}

// previewPlanChange answers the form's question before a save: how many active tickets get
// another SLA plan if the organisation moves to `plan`.
func previewPlanChange(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if !exists(c.DB, `SELECT COUNT(*) FROM organisations WHERE id=?`, id) {
		return nil, c.Fail(404, "notFound", "That organisation does not exist.", "Organisasjonen finnes ikke.")
	}
	plan := c.Param("plan")
	if !slices.Contains(organisationPlans, plan) {
		return nil, c.Invalid("plan", "Choose a plan.", "Velg en plan.")
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	moved, err := planChanges(c.DB, env, id, plan)
	if err != nil {
		return nil, err
	}
	names, err := c.plansFor(plan)
	if err != nil {
		return nil, err
	}
	return map[string]any{"slaPlanChanges": len(moved), "slaPlans": names}, nil
}

type organisationInput struct {
	// Name and Domain are left as they are by a change that does not carry them.
	Name             *string `json:"name"`
	Domain           *string `json:"domain"`
	Plan             string  `json:"plan"`
	MrrMinor         int64   `json:"mrrMinor"`
	AccountManagerID *int64  `json:"accountManagerId"`
	Notes            string  `json:"notes"`
	Version          int     `json:"version"`
}

func (c *Ctx) validateOrganisation(in *organisationInput, cur OrganisationDetail) error {
	f := c.Fields()
	if in.Name == nil {
		in.Name = &cur.Name
	}
	if in.Domain == nil {
		in.Domain = &cur.Domain
	}
	name, domain := strings.TrimSpace(*in.Name), strings.ToLower(strings.TrimSpace(*in.Domain))
	in.Name, in.Domain = &name, &domain
	if n := length(name); n < 2 || n > 120 {
		f.Add("name", "The name must be 2 to 120 characters.", "Navnet må være 2 til 120 tegn.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM organisations WHERE name=? COLLATE NOCASE AND id<>?`, name, cur.ID) {
		f.Add("name", "An organisation with this name exists.", "Det finnes en organisasjon med dette navnet.")
	}
	if domain != "" && (length(domain) > 120 || !strings.Contains(domain, ".") || strings.ContainsAny(domain, " @/,;")) {
		f.Add("domain", "Write the domain only, such as example.com.", "Skriv bare domenet, som eksempel.no.")
	}
	in.Notes = strings.TrimSpace(in.Notes)
	if !slices.Contains(organisationPlans, in.Plan) {
		f.Add("plan", "Choose a plan.", "Velg en plan.")
	}
	if in.MrrMinor < 0 || in.MrrMinor > 100_000_000_000 {
		f.Add("mrrMinor", "The MRR must be from 0 to 1 000 000 000.", "MRR må være fra 0 til 1 000 000 000.")
	}
	if in.AccountManagerID != nil && (cur.AccountManagerID == nil || *cur.AccountManagerID != *in.AccountManagerID) &&
		!exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, *in.AccountManagerID) {
		f.Add("accountManagerId", "Choose an active user.", "Velg en aktiv bruker.")
	}
	if length(in.Notes) > 2000 {
		f.Add("notes", "The notes can be at most 2 000 characters.", "Notatene kan være høyst 2 000 tegn.")
	}
	return f.Err()
}

// createOrganisation is POST /organisations.
func createOrganisation(c *Ctx) (any, error) {
	var in organisationInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateOrganisation(&in, OrganisationDetail{}); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO organisations(name,domain,plan,mrr_minor,account_manager_id,notes) VALUES(?,?,?,?,?,?)`,
		*in.Name, *in.Domain, in.Plan, in.MrrMinor, in.AccountManagerID, in.Notes)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("organisation.create", "organisation", id, *in.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return c.organisationDetail(id)
}

// updateOrganisation saves the name, the domain, the plan, the MRR, the account manager and the notes. A new plan
// chooses the SLA plan of every active ticket again and derives its clocks.
func updateOrganisation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in organisationInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.organisationDetail(id)
	if err != nil {
		return nil, err
	}
	if cur.Version != in.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this organisation. Review the current version.", "Noen andre har endret organisasjonen. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateOrganisation(&in, cur); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE organisations SET name=?,domain=?,plan=?,mrr_minor=?,account_manager_id=?,notes=?,version=version+1 WHERE id=?`,
		*in.Name, *in.Domain, in.Plan, in.MrrMinor, in.AccountManagerID, in.Notes, id); err != nil {
		return nil, err
	}
	var changes []klar.Change
	if *in.Name != cur.Name {
		changes = append(changes, klar.Change{Field: "name", From: cur.Name, To: *in.Name})
	}
	if *in.Domain != cur.Domain {
		changes = append(changes, klar.Change{Field: "domain", From: cur.Domain, To: *in.Domain})
	}
	moved := 0
	if in.Plan != cur.Plan {
		changes = append(changes, klar.Change{Field: "plan", From: cur.Plan, To: in.Plan})
		env, err := loadSlaEnv(c.DB)
		if err != nil {
			return nil, err
		}
		tickets, err := planChanges(c.DB, env, id, in.Plan)
		if err != nil {
			return nil, err
		}
		for _, t := range tickets {
			if err = applySLA(c.DB, env, t, c.Now(), slaChange{replan: true, who: userActor(c.User)}); err != nil {
				return nil, err
			}
		}
		moved = len(tickets)
	}
	if in.MrrMinor != cur.MrrMinor {
		changes = append(changes, klar.Change{Field: "mrrMinor", From: strconv.FormatInt(cur.MrrMinor, 10), To: strconv.FormatInt(in.MrrMinor, 10)})
	}
	next, err := c.organisationDetail(id)
	if err != nil {
		return nil, err
	}
	if from, to := personText(cur.AccountManager), personText(next.AccountManager); from != to {
		changes = append(changes, klar.Change{Field: "accountManager", From: from, To: to})
	}
	if err = c.Audit("organisation.update", "organisation", id, *in.Name, changes); err != nil {
		return nil, err
	}
	next.SlaPlanChanges = moved
	return next, nil
}

func personText(name *string) string {
	if name == nil {
		return "none"
	}
	return *name
}
