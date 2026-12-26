package main

import (
	"database/sql"
	"encoding/json"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The automation routes (slice S22): the list and the one rule read-only plus the active
// switch, and the run log. Creating and editing rules in full is S29; the J11 test makes
// its rule through insertAutomation, which S29's POST route will use.

type Automation struct {
	ID          int64           `json:"id"`
	Name        string          `json:"name"`
	Description string          `json:"description"`
	Kind        string          `json:"kind"`
	Event       string          `json:"event"`
	Combinator  string          `json:"combinator"`
	Conditions  []autoCondition `json:"conditions"`
	Actions     []autoAction    `json:"actions"`
	RuleJSON    string          `json:"ruleJson"`
	Position    int             `json:"position"`
	Active      bool            `json:"active"`
	RunCount    int             `json:"runCount"`
	LastRunAt   *moment         `json:"lastRunAt"`
	Version     int             `json:"version"`
}

func toAutomation(r autoRule) Automation {
	a := Automation{ID: r.ID, Name: r.Name, Description: r.Description, Kind: r.Kind, Event: r.Event, Combinator: r.Combinator,
		Conditions: r.Conditions, Actions: r.Actions, RuleJSON: r.RuleJSON, Position: r.Position, Active: r.Active, RunCount: r.RunCount, Version: r.Version}
	if a.Conditions == nil {
		a.Conditions = []autoCondition{}
	}
	if a.Actions == nil {
		a.Actions = []autoAction{}
	}
	if r.LastRunAt != "" {
		m := moment(r.LastRunAt)
		a.LastRunAt = &m
	}
	return a
}

// readAutomations are the rules as this person reads them: their runs are counted as the run log
// lists them, so the number does not tell of tickets the person may not see.
func (c *Ctx) readAutomations(rules []autoRule) ([]Automation, error) {
	if len(c.hiddenQueues()) > 0 || c.hiddenFailed {
		for i := range rules {
			rules[i].RunCount, rules[i].LastRunAt = 0, ""
		}
		rows, err := c.DB.Query(`SELECT automation_id,COUNT(*),MAX(at) FROM automation_runs WHERE ticket_id NOT IN (SELECT t.id FROM tickets t WHERE NOT (` + c.visibleTickets() + `)) GROUP BY automation_id`)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var id int64
			var runs int
			var last string
			if err = rows.Scan(&id, &runs, &last); err != nil {
				return nil, err
			}
			for i := range rules {
				if rules[i].ID == id {
					rules[i].RunCount, rules[i].LastRunAt = runs, last
				}
			}
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	items := []Automation{}
	for _, r := range rules {
		items = append(items, toAutomation(r))
	}
	return items, nil
}

func (c *Ctx) automation(r autoRule) (Automation, error) {
	items, err := c.readAutomations([]autoRule{r})
	if err != nil {
		return Automation{}, err
	}
	return items[0], nil
}

func listAutomations(c *Ctx) (any, error) {
	rules, err := loadRules(c.DB, ``)
	if err != nil {
		return nil, err
	}
	items, err := c.readAutomations(rules)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "total": len(items), "page": 1, "pageSize": len(items)}, nil
}

func showAutomation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	rules, err := loadRules(c.DB, `WHERE id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(rules) == 0 {
		return nil, c.Fail(404, "notFound", "That automation does not exist.", "Automatiseringen finnes ikke.")
	}
	return c.automation(rules[0])
}

// saveAutomation is PUT /automations/{id}: for now only the active switch (S29 adds the rest).
func saveAutomation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	// A body with a name is the wizard's full rule; without one it is the active switch.
	var in struct {
		Automation
		Active *bool `json:"active"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	rules, err := loadRules(c.DB, `WHERE id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(rules) == 0 {
		return nil, c.Fail(404, "notFound", "That automation does not exist.", "Automatiseringen finnes ikke.")
	}
	r := rules[0]
	if r.Version != in.Version {
		return nil, automationConflict(c, r)
	}
	if in.Name != "" {
		full := in.Automation
		if in.Active != nil {
			full.Active = *in.Active
		} else {
			full.Active = r.Active
		}
		return updateAutomationFull(c, r, full)
	}
	if in.Active == nil {
		return nil, c.Invalid("active", "Say whether the rule is active.", "Si om regelen er aktiv.")
	}
	if _, err = c.DB.Exec(`UPDATE automations SET active=?,version=version+1 WHERE id=?`, boolInt(*in.Active), id); err != nil {
		return nil, err
	}
	verb := "Switched off"
	if *in.Active {
		verb = "Switched on"
	}
	if err = c.Audit("automation.update", "automation", id, verb+": "+r.Name, []klar.Change{{Field: "active", From: boolText(r.Active), To: boolText(*in.Active)}}); err != nil {
		return nil, err
	}
	rules, err = loadRules(c.DB, `WHERE id=?`, id)
	if err != nil {
		return nil, err
	}
	return c.automation(rules[0])
}

type AutomationRun struct {
	ID           int64        `json:"id"`
	AutomationID int64        `json:"automationId"`
	Automation   string       `json:"automation"`
	TicketID     int64        `json:"ticketId"`
	Subject      string       `json:"subject"`
	At           moment       `json:"at"`
	Outcome      string       `json:"outcome"`
	Detail       string       `json:"detail"`
	Changes      []autoChange `json:"changes"`
}

var runSorts = map[string]string{"id": "r.id", "at": "r.at", "automation": "a.name COLLATE NOCASE", "outcome": "r.outcome", "ticket": "r.ticket_id"}

// listAutomationRuns is GET /automation-runs: newest first, for the tickets the user may see.
func listAutomationRuns(c *Ctx) (any, error) {
	l := &klar.List{Columns: `r.id,r.automation_id,a.name,r.ticket_id,t.subject,r.at,r.outcome,r.detail,r.changes`,
		From: `automation_runs r JOIN automations a ON a.id=r.automation_id JOIN tickets t ON t.id=r.ticket_id`, Sorts: runSorts, Sort: "at", Desc: true, Key: "r.id"}
	l.Where(c.visibleTickets())
	l.Search(c.Param("q"), "a.name", "t.subject")
	if v := c.Param("outcome"); v != "" {
		klar.In(l, "r.outcome", csv(v))
	}
	if v := c.Param("automation"); v != "" {
		n, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("automation", "Automation must be an id.", "Automatisering må være en id.")
		}
		l.Where("r.automation_id=?", n)
	}
	if v := c.Param("ticket"); v != "" {
		n, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("ticket", "Ticket must be an id.", "Sak må være en id.")
		}
		l.Where("r.ticket_id=?", n)
	}
	if err := c.dateRange(l, "r.at"); err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var r AutomationRun
		var raw string
		if err := rows.Scan(&r.ID, &r.AutomationID, &r.Automation, &r.TicketID, &r.Subject, &r.At, &r.Outcome, &r.Detail, &raw); err != nil {
			return nil, err
		}
		r.Changes = []autoChange{}
		_ = json.Unmarshal([]byte(raw), &r.Changes)
		r.Detail = c.runWords(r.Changes, r.Detail)
		return r, nil
	})
}

// createAutomation is POST /automations (the wizard of S29 uses it; the rules are checked
// here already so a bad rule never reaches the engine).
func createAutomation(c *Ctx) (any, error) {
	var in Automation
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := validateAutomation(c, in, nil); err != nil {
		return nil, err
	}
	id, err := insertAutomation(c.DB, in)
	if err != nil {
		return nil, c.Invalid("name", "A rule with that name exists.", "Det finnes en regel med det navnet.")
	}
	if err = c.Audit("automation.create", "automation", id, "Created: "+in.Name, nil); err != nil {
		return nil, err
	}
	rules, err := loadRules(c.DB, `WHERE id=?`, id)
	if err != nil {
		return nil, err
	}
	c.Status = 201
	return c.automation(rules[0])
}

// insertAutomation writes a rule and its actions in the caller's transaction.
func insertAutomation(db DB, a Automation) (int64, error) {
	cond, _ := json.Marshal(append([]autoCondition{}, a.Conditions...))
	var pos int
	_ = db.QueryRow(`SELECT COALESCE(MAX(position),0)+1 FROM automations`).Scan(&pos)
	res, err := db.Exec(`INSERT INTO automations(name,description,kind,event,combinator,conditions,rule_json,position,active) VALUES(?,?,?,?,?,?,?,?,?)`,
		a.Name, a.Description, a.Kind, a.Event, a.Combinator, string(cond), a.RuleJSON, pos, boolInt(a.Active))
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	for i, x := range a.Actions {
		if _, err = db.Exec(`INSERT INTO automation_actions(automation_id,position,kind,value) VALUES(?,?,?,?)`, id, i, x.Kind, x.Value); err != nil {
			return 0, err
		}
	}
	return id, nil
}
