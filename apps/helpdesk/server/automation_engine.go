package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// The automation engine (plan section 3, F4, slice S22). A trigger rule runs inside the
// write transaction of the event that caused it; a time rule runs from the scheduler once
// per hour. Each rule's actions run inside their own savepoint. The actions write with
// direct SQL and never call a hook, so an automation's own changes never trigger another
// automation (TestAutomationDoesNotTriggerAutomation).

// autoStrings is a list of condition values: a wire value may be a string or a number.
type autoStrings []string

func (s *autoStrings) UnmarshalJSON(b []byte) error {
	var raw []any
	if err := json.Unmarshal(b, &raw); err != nil {
		return err
	}
	*s = autoStrings{}
	for _, v := range raw {
		switch x := v.(type) {
		case string:
			*s = append(*s, x)
		case float64:
			*s = append(*s, strconv.FormatFloat(x, 'f', -1, 64))
		case bool:
			*s = append(*s, strconv.FormatBool(x))
		default:
			return fmt.Errorf("a condition value must be text or a number")
		}
	}
	return nil
}

type autoCondition struct {
	Field  string      `json:"field"`
	Op     string      `json:"op"`
	Values autoStrings `json:"values"`
}

var autoFields = []string{"status", "priority", "type", "queue", "topic", "channel", "assignee", "tag", "orgPlan", "customerLanguage",
	"slaState", "subject", "lastCustomerMessage", "csatScore", "hoursInStatus", "hoursSinceCustomerReply", "businessHours"}
var autoOps = []string{"is", "isNot", "isAnyOf", "isNoneOf", "contains", "notContains", "lessThan", "greaterThan", "isEmpty", "isNotEmpty"}
var autoNumeric = []string{"csatScore", "hoursInStatus", "hoursSinceCustomerReply"}
var autoActionKinds = []string{"setStatus", "setPriority", "setQueue", "setType", "setTopic", "setWaitingOn", "assignTo", "assignRoundRobin",
	"unassign", "addTag", "removeTag", "addFollower", "addNote", "sendReply", "notify"}
var autoEvents = []string{"ticket.created", "ticket.updated", "message.customer", "message.agent", "sla.atRisk", "sla.breached", "csat.received"}

// autoFacts is one ticket as the conditions see it.
type autoFacts struct {
	t             Ticket
	tags          []string
	orgPlan, lang string
	lastCust      string
	csat          int
	hoursStatus   float64
	hoursCust     float64
	inside        bool
	slaState      string
}

func loadFacts(db DB, env *slaEnv, now time.Time, id int64) (*autoFacts, error) {
	t, err := scanTicket(db.QueryRow(ticketColumns+ticketFrom+`WHERE t.id=?`, id))
	if err != nil {
		return nil, err
	}
	list := []Ticket{t}
	if err = loadTags(db, list); err != nil {
		return nil, err
	}
	env.fill(&list[0], now)
	f := &autoFacts{t: list[0]}
	for _, g := range f.t.Tags {
		f.tags = append(f.tags, strconv.FormatInt(g.ID, 10))
	}
	var since, lastCust string
	err = db.QueryRow(`SELECT o.plan,cu.language,t.status_since,t.last_customer_message_at,COALESCE(t.csat,0)
	  FROM tickets t JOIN customers cu ON cu.id=t.customer_id JOIN organisations o ON o.id=cu.org_id WHERE t.id=?`, id).
		Scan(&f.orgPlan, &f.lang, &since, &lastCust, &f.csat)
	if err != nil {
		return nil, err
	}
	err = db.QueryRow(`SELECT body FROM messages WHERE ticket_id=? AND author_kind='customer' ORDER BY id DESC LIMIT 1`, id).Scan(&f.lastCust)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	f.hoursStatus = hoursBetween(since, now)
	f.hoursCust = hoursBetween(lastCust, now)
	f.slaState = f.t.Sla.State
	f.inside = true
	if p := env.planByID(f.t.st.planID); p != nil {
		if cal := env.cals[p.CalendarID]; cal != nil {
			f.inside = cal.minutesBetween(now, now.Add(time.Minute)) > 0
		}
	}
	return f, nil
}

func hoursBetween(stored string, now time.Time) float64 {
	if stored == "" {
		return 0
	}
	return now.Sub(parseStamp(stored)).Hours()
}

// actual is the value or values a field has on the ticket.
func (f *autoFacts) actual(field string) []string {
	text := func(v string) []string { return []string{v} }
	switch field {
	case "status":
		return text(f.t.Status)
	case "priority":
		return text(f.t.Priority)
	case "type":
		return text(f.t.Type)
	case "queue":
		return text(strconv.FormatInt(f.t.QueueID, 10))
	case "topic":
		if f.t.TopicID == nil {
			return nil
		}
		return text(strconv.FormatInt(*f.t.TopicID, 10))
	case "channel":
		return text(f.t.Channel)
	case "assignee":
		return text(idText(f.t.AssigneeID))
	case "tag":
		return f.tags
	case "orgPlan":
		return text(f.orgPlan)
	case "customerLanguage":
		return text(f.lang)
	case "slaState":
		return text(f.slaState)
	case "subject":
		return text(f.t.Subject)
	case "lastCustomerMessage":
		return text(f.lastCust)
	case "csatScore":
		if f.csat == 0 {
			return nil
		}
		return text(strconv.Itoa(f.csat))
	case "hoursInStatus":
		return text(strconv.FormatFloat(f.hoursStatus, 'f', 4, 64))
	case "hoursSinceCustomerReply":
		return text(strconv.FormatFloat(f.hoursCust, 'f', 4, 64))
	case "businessHours":
		if f.inside {
			return text("inside")
		}
		return text("outside")
	}
	return nil
}

// check says whether one condition holds. The table test TestConditionOperators covers
// every operator.
func (f *autoFacts) check(c autoCondition) (bool, error) {
	if !contains(autoFields, c.Field) {
		return false, fmt.Errorf("unknown field %q", c.Field)
	}
	if !contains(autoOps, c.Op) {
		return false, fmt.Errorf("unknown operator %q", c.Op)
	}
	have := f.actual(c.Field)
	numeric := contains(autoNumeric, c.Field)
	anyOf := func(match func(have, want string) bool) bool {
		for _, h := range have {
			for _, w := range c.Values {
				if match(h, w) {
					return true
				}
			}
		}
		return false
	}
	equal := func(h, w string) bool {
		if numeric {
			a, e1 := strconv.ParseFloat(h, 64)
			b, e2 := strconv.ParseFloat(w, 64)
			return e1 == nil && e2 == nil && a == b
		}
		return h == w
	}
	has := func(h, w string) bool { return strings.Contains(strings.ToLower(h), strings.ToLower(w)) }
	num := func(less bool) bool {
		if len(have) == 0 || len(c.Values) == 0 {
			return false
		}
		a, e1 := strconv.ParseFloat(have[0], 64)
		b, e2 := strconv.ParseFloat(c.Values[0], 64)
		if e1 != nil || e2 != nil {
			return false
		}
		if less {
			return a < b
		}
		return a > b
	}
	switch c.Op {
	case "is", "isAnyOf":
		return anyOf(equal), nil
	case "isNot", "isNoneOf":
		return !anyOf(equal), nil
	case "contains":
		return anyOf(has), nil
	case "notContains":
		return !anyOf(has), nil
	case "lessThan":
		return num(true), nil
	case "greaterThan":
		return num(false), nil
	case "isEmpty":
		return len(have) == 0 || (len(have) == 1 && have[0] == ""), nil
	}
	return !(len(have) == 0 || (len(have) == 1 && have[0] == "")), nil
}

func (f *autoFacts) matches(combinator string, conds []autoCondition) (bool, error) {
	for _, c := range conds {
		ok, err := f.check(c)
		if err != nil {
			return false, err
		}
		if combinator == "any" && ok {
			return true, nil
		}
		if combinator != "any" && !ok {
			return false, nil
		}
	}
	return combinator != "any" || len(conds) == 0, nil
}

// autoRule is a stored automation with its actions.
type autoRule struct {
	ID          int64
	Name        string
	Kind        string
	Event       string
	Combinator  string
	Conditions  []autoCondition
	Actions     []autoAction
	Active      bool
	Description string
	RuleJSON    string
	Position    int
	RunCount    int
	LastRunAt   string
	Version     int
}

type autoAction struct {
	Kind  string `json:"kind"`
	Value string `json:"value"`
}

func loadRules(db DB, where string, args ...any) ([]autoRule, error) {
	rows, err := db.Query(`SELECT id,name,description,kind,event,combinator,conditions,rule_json,position,active,run_count,last_run_at,version FROM automations `+where+` ORDER BY position,id`, args...)
	if err != nil {
		return nil, err
	}
	var out []autoRule
	for rows.Next() {
		var r autoRule
		var cond string
		if err = rows.Scan(&r.ID, &r.Name, &r.Description, &r.Kind, &r.Event, &r.Combinator, &cond, &r.RuleJSON, &r.Position, &r.Active, &r.RunCount, &r.LastRunAt, &r.Version); err != nil {
			rows.Close()
			return nil, err
		}
		if err = json.Unmarshal([]byte(cond), &r.Conditions); err != nil {
			rows.Close()
			return nil, fmt.Errorf("automation %d: %w", r.ID, err)
		}
		out = append(out, r)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for i := range out {
		arows, err := db.Query(`SELECT kind,value FROM automation_actions WHERE automation_id=? ORDER BY position`, out[i].ID)
		if err != nil {
			return nil, err
		}
		for arows.Next() {
			var a autoAction
			if err = arows.Scan(&a.Kind, &a.Value); err != nil {
				arows.Close()
				return nil, err
			}
			out[i].Actions = append(out[i].Actions, a)
		}
		arows.Close()
	}
	return out, nil
}

type autoChange struct {
	Field string `json:"field"`
	From  string `json:"from"`
	To    string `json:"to"`
}

// runTriggers runs every active trigger rule of an event on one ticket. cause is the id of
// the row that caused the event (a ticket event or a message), and with the rule it makes
// the run unique: one causing row fires a rule once.
func runTriggers(db DB, now time.Time, event string, ticket, cause int64) error {
	rules, err := loadRules(db, `WHERE kind='trigger' AND active=1 AND event=?`, event)
	if err != nil || len(rules) == 0 {
		return err
	}
	env, err := loadSlaEnv(db)
	if err != nil {
		return err
	}
	key := event + ":" + strconv.FormatInt(cause, 10)
	for _, r := range rules {
		if err = runRule(db, env, now, r, ticket, key); err != nil {
			return err
		}
	}
	return nil
}

// lastEventID is the newest history row of a ticket: the cause of ticket.updated and the
// SLA events.
func lastEventID(db DB, ticket int64) int64 {
	var id int64
	_ = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM ticket_events WHERE ticket_id=?`, ticket).Scan(&id)
	return id
}

func lastMessageID(db DB, ticket int64) int64 {
	var id int64
	_ = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM messages WHERE ticket_id=?`, ticket).Scan(&id)
	return id
}

// runRule evaluates one rule on one ticket and, when it matches and has not run for this
// period key, applies its actions in a savepoint and logs the run.
func runRule(db DB, env *slaEnv, now time.Time, r autoRule, ticket int64, key string) error {
	if exists(db, `SELECT COUNT(*) FROM automation_runs WHERE automation_id=? AND ticket_id=? AND period_key=?`, r.ID, ticket, key) {
		return nil
	}
	f, err := loadFacts(db, env, now, ticket)
	if err != nil {
		return err
	}
	ok, err := f.matches(r.Combinator, r.Conditions)
	if err != nil || !ok {
		return err
	}
	save := "auto_" + strconv.FormatInt(r.ID, 10)
	if _, err = db.Exec(`SAVEPOINT ` + save); err != nil {
		return err
	}
	var changes []autoChange
	outcome, detail := "applied", ""
	for _, a := range r.Actions {
		ch, skip, aerr := applyAutoAction(db, env, now, r, f, a)
		if aerr != nil {
			changes, outcome, detail = nil, "failed", aerr.Error()
			if _, err = db.Exec(`ROLLBACK TO ` + save); err != nil {
				return err
			}
			break
		}
		changes = append(changes, ch...)
		if skip != "" {
			detail = skip
		}
	}
	if _, err = db.Exec(`RELEASE ` + save); err != nil {
		return err
	}
	if outcome == "applied" && len(changes) == 0 && detail != "" {
		outcome = "skipped"
	}
	if len(changes) > 0 {
		if _, err = db.Exec(`UPDATE tickets SET updated_at=?,version=version+1 WHERE id=?`, stamp(now), ticket); err != nil {
			return err
		}
	}
	raw, _ := json.Marshal(append([]autoChange{}, changes...))
	if _, err = db.Exec(`INSERT INTO automation_runs(automation_id,ticket_id,at,outcome,detail,changes,period_key) VALUES(?,?,?,?,?,?,?)`,
		r.ID, ticket, stamp(now), outcome, detail, string(raw), key); err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE automations SET run_count=run_count+1,last_run_at=? WHERE id=?`, stamp(now), r.ID)
	return err
}

// candidateWhere is what SQL can say, over the alias t, of the tickets that conditions may hold
// for now; the evaluator decides the rest. The time rules and the previews of the wizard share
// it. Closed tickets are left out unless a condition asks for that status.
func candidateWhere(combinator string, conds []autoCondition, now time.Time) (string, []any) {
	where, args := `t.status<>'closed'`, []any{}
	hours := -1.0
	for _, c := range conds {
		if c.Field == "status" && (c.Op == "is" || c.Op == "isAnyOf") {
			for _, s := range c.Values {
				args = append(args, s)
			}
		}
		if c.Field == "hoursInStatus" && c.Op == "greaterThan" && len(c.Values) > 0 && combinator != "any" {
			if h, err := strconv.ParseFloat(c.Values[0], 64); err == nil {
				hours = h
			}
		}
	}
	if len(args) > 0 {
		named := `t.status IN (` + placeholders(len(args)) + `)`
		if combinator == "any" {
			where = `(` + where + ` OR ` + named + `)`
		} else {
			where = named
		}
	}
	if hours >= 0 {
		where += ` AND t.status_since<=?`
		args = append(args, stamp(now.Add(-time.Duration(hours*float64(time.Hour)))))
	}
	return where, args
}

// runTimeRules is the hourly pass: for every active time rule, the tickets that match it
// now and have not had a run for their current status period.
func runTimeRules(db DB, now time.Time) error {
	rules, err := loadRules(db, `WHERE kind='time' AND active=1`)
	if err != nil || len(rules) == 0 {
		return err
	}
	env, err := loadSlaEnv(db)
	if err != nil {
		return err
	}
	for _, r := range rules {
		where, args := candidateWhere(r.Combinator, r.Conditions, now)
		rows, err := db.Query(`SELECT t.id,t.status||':'||t.status_since FROM tickets t WHERE `+where+` ORDER BY t.id`, args...)
		if err != nil {
			return err
		}
		type cand struct {
			id  int64
			key string
		}
		var found []cand
		for rows.Next() {
			var c cand
			if err = rows.Scan(&c.id, &c.key); err != nil {
				rows.Close()
				return err
			}
			found = append(found, c)
		}
		rows.Close()
		for _, c := range found {
			if err = runRule(db, env, now, r, c.id, c.key); err != nil {
				return err
			}
		}
	}
	return nil
}

// timeRulesDue says whether the clock hour changed since the last time pass, and records it.
func timeRulesDue(db DB, now time.Time) (bool, error) {
	hour := now.UTC().Format("2006-01-02T15")
	var last string
	err := db.QueryRow(`SELECT hour FROM automation_pass WHERE id=1`).Scan(&last)
	if err != nil && err != sql.ErrNoRows {
		return false, err
	}
	if last == hour {
		return false, nil
	}
	_, err = db.Exec(`INSERT INTO automation_pass(id,hour) VALUES(1,?) ON CONFLICT(id) DO UPDATE SET hour=excluded.hour`, hour)
	return err == nil, err
}
