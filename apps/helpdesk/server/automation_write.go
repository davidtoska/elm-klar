package main

import (
	"encoding/json"
	"net/http"
	"slices"
	"sort"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Writing rules (slice S29): full validation, update, delete, order, and the two previews
// the wizard shows: how many tickets a rule matches now, and what it would change on the
// first ten of them (a dry run inside a savepoint that is rolled back).

const matchCap = 5000

// validateRule checks everything but the actions. strict adds what a saved time rule needs.
func validateRule(c *Ctx, in Automation, strict bool) error {
	if in.Kind != "trigger" && in.Kind != "time" {
		return c.Invalid("kind", "Choose trigger or time.", "Velg trigger eller time.")
	}
	if (in.Kind == "trigger") != contains(autoEvents, in.Event) {
		return c.Invalid("event", "A trigger rule needs one of the events, a time rule none.", "En trigger-regel trenger en hendelse, en tidsregel ingen.")
	}
	if in.Combinator != "all" && in.Combinator != "any" {
		return c.Invalid("combinator", "Choose all or any.", "Velg all eller any.")
	}
	hasHours := false
	for i, cd := range in.Conditions {
		if !contains(autoFields, cd.Field) || !contains(autoOps, cd.Op) {
			return c.Invalid("conditions."+strconv.Itoa(i)+".field", "Unknown field or operator.", "Ukjent felt eller operator.")
		}
		hasHours = hasHours || cd.Field == "hoursInStatus" || cd.Field == "hoursSinceCustomerReply"
	}
	if strict && in.Kind == "time" && !hasHours {
		return c.Invalid("conditions", "A time rule needs hours in status or hours since the customer wrote.", "En tidsregel trenger timer i status eller timer siden kunden skrev.")
	}
	return nil
}

// validateAutomation checks a rule that is saved; had are the actions it has now, none for a new rule.
func validateAutomation(c *Ctx, in Automation, had []autoAction) error {
	if length(in.Name) < 2 {
		return c.Invalid("name", "Give the rule a name.", "Gi regelen et navn.")
	}
	if err := validateRule(c, in, true); err != nil {
		return err
	}
	if err := validateActions(c, in.Actions); err != nil {
		return err
	}
	// A queue or a macro that is hidden from the author stays in a rule that has it, but cannot be
	// put in one: the lists do not offer it, and the answer would tell that it exists.
	for i, a := range in.Actions {
		if slices.Contains(had, a) {
			continue
		}
		field := "actions." + strconv.Itoa(i) + ".value"
		id, _ := strconv.ParseInt(strings.TrimSpace(a.Value), 10, 64)
		if (a.Kind == "setQueue" || a.Kind == "assignRoundRobin") && !c.queueVisible(id) {
			return c.Invalid(field, "Choose a queue.", "Velg en kø.")
		}
		if a.Kind == "sendReply" && c.hiddenMacro(id) {
			return c.Invalid(field, "Choose the macro to send.", "Velg makroen som skal sendes.")
		}
	}
	return nil
}

func (c *Ctx) hiddenMacro(id int64) bool {
	return exists(c.DB, `SELECT COUNT(*) FROM macros m WHERE m.id=? AND NOT `+c.visibleMacros(), id)
}

func validateActions(c *Ctx, actions []autoAction) error {
	if len(actions) < 1 || len(actions) > 10 {
		return c.Invalid("actions", "A rule has one to ten actions.", "En regel har én til ti handlinger.")
	}
	for i, a := range actions {
		field := "actions." + strconv.Itoa(i)
		if !contains(autoActionKinds, a.Kind) {
			return c.Invalid(field+".kind", "Unknown action.", "Ukjent handling.")
		}
		bad := func(en, nb string) error { return c.Invalid(field+".value", en, nb) }
		id, idErr := strconv.ParseInt(strings.TrimSpace(a.Value), 10, 64)
		known := func(table string) bool {
			return idErr == nil && exists(c.DB, `SELECT COUNT(*) FROM `+table+` WHERE id=?`, id)
		}
		switch a.Kind {
		case "setStatus":
			if !contains(allStatuses, a.Value) || a.Value == "new" {
				return bad("Choose a status a rule may set.", "Velg en status en regel kan sette.")
			}
		case "setPriority":
			if !contains(allPriorities, a.Value) {
				return bad("Choose a priority.", "Velg en prioritet.")
			}
		case "setType":
			if !contains([]string{"question", "incident", "problem", "task"}, a.Value) {
				return bad("Choose a type.", "Velg en type.")
			}
		case "setWaitingOn":
			if !contains([]string{"customer", "vendor"}, a.Value) {
				return bad("Choose customer or vendor.", "Velg kunde eller leverandør.")
			}
		case "setQueue":
			if !known("queues") {
				return bad("Choose a queue.", "Velg en kø.")
			}
		case "setTopic":
			if idErr != nil || !exists(c.DB, `SELECT COUNT(*) FROM topics WHERE id=? AND parent_id IS NOT NULL`, id) {
				return bad("Choose a contact reason.", "Velg en kontaktårsak.")
			}
		case "addTag", "removeTag":
			if !known("tags") {
				return bad("Choose a tag.", "Velg en etikett.")
			}
		case "assignTo", "addFollower":
			if idErr != nil || !exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, id) {
				return bad("Choose an active person.", "Velg en aktiv person.")
			}
		case "assignRoundRobin":
			if strings.TrimSpace(a.Value) != "" && !known("queues") {
				return bad("Leave empty or choose a queue.", "La stå tom eller velg en kø.")
			}
		case "addNote":
			if strings.TrimSpace(a.Value) == "" {
				return c.Invalid(field+".note", "Write the note.", "Skriv notatet.")
			}
		case "sendReply":
			if !known("macros") {
				return bad("Choose the macro to send.", "Velg makroen som skal sendes.")
			}
		case "notify":
			user := strings.TrimPrefix(a.Value, "user:")
			n, err := strconv.ParseInt(user, 10, 64)
			if a.Value != "assignee" && a.Value != "leads" && (!strings.HasPrefix(a.Value, "user:") || err != nil || !exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, n)) {
				return bad("Notify the assignee, the leads or one person.", "Varsle saksbehandleren, lederne eller én person.")
			}
		}
	}
	return nil
}

func automationConflict(c *Ctx, r autoRule) error {
	cur, err := c.automation(r)
	if err != nil {
		return err
	}
	return &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this automation. Review the current version.", "Noen andre har endret automatiseringen. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
}

// updateAutomationFull replaces the rule and its actions (the version was checked).
func updateAutomationFull(c *Ctx, old autoRule, in Automation) (any, error) {
	if err := validateAutomation(c, in, old.Actions); err != nil {
		return nil, err
	}
	cond, _ := json.Marshal(append([]autoCondition{}, in.Conditions...))
	_, err := c.DB.Exec(`UPDATE automations SET name=?,description=?,kind=?,event=?,combinator=?,conditions=?,rule_json=?,active=?,version=version+1 WHERE id=?`,
		in.Name, in.Description, in.Kind, in.Event, in.Combinator, string(cond), in.RuleJSON, boolInt(in.Active), old.ID)
	if err != nil {
		return nil, c.Invalid("name", "A rule with that name exists.", "Det finnes en regel med det navnet.")
	}
	if _, err = c.DB.Exec(`DELETE FROM automation_actions WHERE automation_id=?`, old.ID); err != nil {
		return nil, err
	}
	for i, x := range in.Actions {
		if _, err = c.DB.Exec(`INSERT INTO automation_actions(automation_id,position,kind,value) VALUES(?,?,?,?)`, old.ID, i, x.Kind, x.Value); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("automation.update", "automation", old.ID, "Edited: "+in.Name, []klar.Change{{Field: "rule", From: old.Name, To: in.Name}}); err != nil {
		return nil, err
	}
	rules, err := loadRules(c.DB, `WHERE id=?`, old.ID)
	if err != nil {
		return nil, err
	}
	return c.automation(rules[0])
}

// deleteAutomation is DELETE /automations/{id}; its runs go with it.
func deleteAutomation(c *Ctx) (any, error) {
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
	if _, err = c.DB.Exec(`DELETE FROM automations WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("automation.delete", "automation", id, "Deleted: "+rules[0].Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}

// orderAutomations is PUT /automations/order: the ids in their new execution order. The
// ids may be one tab's rules: they take each other's places and the rest stay where they are.
func orderAutomations(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) == 0 {
		return nil, c.Invalid("ids", "Send the rules in their new order.", "Send reglene i ny rekkefølge.")
	}
	rules, err := loadRules(c.DB, ``)
	if err != nil {
		return nil, err
	}
	at := map[int64]int{}
	for _, r := range rules {
		at[r.ID] = r.Position
	}
	seen := map[int64]bool{}
	var slots []int
	for _, id := range in.IDs {
		p, ok := at[id]
		if !ok || seen[id] {
			return nil, c.Invalid("ids", "Every id is a rule, once.", "Hver id er en regel, én gang.")
		}
		seen[id] = true
		slots = append(slots, p)
	}
	if sort.IntsAreSorted(slots) {
		return c.asItIs(listAutomations(c))
	}
	sort.Ints(slots)
	for i, id := range in.IDs {
		if _, err = c.DB.Exec(`UPDATE automations SET position=? WHERE id=?`, slots[i], id); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("automation.order", "automation", in.IDs[0], "Changed the order of the rules", nil); err != nil {
		return nil, err
	}
	return listAutomations(c)
}

// matchingTickets are the tickets a rule's conditions hold for, solved ones too but closed ones
// only when a condition asks for that status (Automations.closedNote says so), by id, of those
// the user may see: a rule works for the whole desk, but its author reads no more here than in the list,
// and whether the candidate list hit the cap. The SQL pre-selects by the statuses and the
// hours in status an "all" rule names; the evaluator of the engine decides the rest.
func matchingTickets(c *Ctx, in Automation) ([]int64, *slaEnv, bool, error) {
	now := c.Now()
	where, args := candidateWhere(in.Combinator, in.Conditions, now)
	rows, err := c.DB.Query(`SELECT t.id FROM tickets t WHERE `+where+` AND `+c.visibleTickets()+` ORDER BY t.id LIMIT ?`, append(args, matchCap)...)
	if err != nil {
		return nil, nil, false, err
	}
	var cands []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return nil, nil, false, err
		}
		cands = append(cands, id)
	}
	rows.Close()
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, nil, false, err
	}
	var out []int64
	for _, id := range cands {
		f, err := loadFacts(c.DB, env, now, id)
		if err != nil {
			return nil, nil, false, err
		}
		ok, err := f.matches(in.Combinator, in.Conditions)
		if err != nil {
			return nil, nil, false, err
		}
		if ok {
			out = append(out, id)
		}
	}
	return out, env, len(cands) >= matchCap, nil
}

// matchCount is POST /automations/match-count: how many tickets the conditions hold for now.
func matchCount(c *Ctx) (any, error) {
	var in Automation
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := validateRule(c, in, false); err != nil {
		return nil, err
	}
	ids, _, capped, err := matchingTickets(c, in)
	if err != nil {
		return nil, err
	}
	return map[string]any{"count": len(ids), "capped": capped}, nil
}

type dryRunItem struct {
	TicketID int64        `json:"ticketId"`
	Subject  string       `json:"subject"`
	Outcome  string       `json:"outcome"`
	Detail   string       `json:"detail"`
	Changes  []autoChange `json:"changes"`
}

// dryRun is POST /automations/dry-run: the same count as match-count, and for the first ten
// tickets what the actions would change. Each ticket's actions run in a savepoint that is
// rolled back, so nothing is written. It is a write route only because it needs the
// transaction for the savepoint.
func dryRun(c *Ctx) (any, error) {
	var in Automation
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := validateRule(c, in, false); err != nil {
		return nil, err
	}
	if err := validateActions(c, in.Actions); err != nil {
		return nil, err
	}
	c.NoAudit() // every change is rolled back below: nothing is written
	ids, env, capped, err := matchingTickets(c, in)
	if err != nil {
		return nil, err
	}
	now := c.Now()
	rule := autoRule{Name: in.Name, Kind: in.Kind, Event: in.Event, Combinator: in.Combinator, Conditions: in.Conditions, Actions: in.Actions}
	items := []dryRunItem{}
	for i, id := range ids {
		if i >= 10 {
			break
		}
		f, err := loadFacts(c.DB, env, now, id)
		if err != nil {
			return nil, err
		}
		it := dryRunItem{TicketID: id, Subject: f.t.Subject, Outcome: "applied", Changes: []autoChange{}}
		if _, err = c.DB.Exec(`SAVEPOINT dry_run`); err != nil {
			return nil, err
		}
		for _, a := range in.Actions {
			ch, skip, aerr := applyAutoAction(c.DB, env, now, rule, f, a)
			if aerr != nil {
				it.Outcome, it.Detail, it.Changes = "failed", aerr.Error(), []autoChange{}
				break
			}
			if id, _ := strconv.ParseInt(a.Value, 10, 64); a.Kind == "sendReply" && c.hiddenMacro(id) {
				for i := range ch {
					if ch[i].Field == "reply" {
						ch[i].To = c.Say("a macro that is not in your list", "en makro som ikke er i listen din")
					}
				}
			}
			it.Changes = append(it.Changes, ch...)
			if skip != "" {
				it.Detail = skip
			}
		}
		if it.Outcome == "applied" && len(it.Changes) == 0 && it.Detail != "" {
			it.Outcome = "skipped"
		}
		if _, err = c.DB.Exec(`ROLLBACK TO dry_run`); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`RELEASE dry_run`); err != nil {
			return nil, err
		}
		it.Detail = c.runWords(it.Changes, it.Detail)
		items = append(items, it)
	}
	return map[string]any{"total": len(ids), "capped": capped, "items": items}, nil
}
