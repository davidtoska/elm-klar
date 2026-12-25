package main

import (
	"database/sql"
	"encoding/json"
	"sort"
	"strconv"
	"strings"
)

// Editing the approval policies (H32): the rules an administrator writes for the steps of
// policies.go, how many documents a rule would have caught, and the tolerances of the matching.

var policyTargets = []string{"quotation", "purchase", "credit", "price change"}

// approverRoles are the roles that hold the approve action of a target; a step for any other role
// could never be decided.
func approverRoles(target string) []string {
	switch target {
	case "quotation":
		return permissions["quotations.approve"]
	case "purchase":
		return permissions["purchases.approve"]
	}
	return []string{"commercial", "finance", "manager"}
}

func policyCreateAction() Action {
	return entry("create", text("New policy", "Ny regel"), text("Add an approval step for the documents a rule matches.", "Legg til et godkjenningssteg for dokumentene en regel treffer."), "admin", "", append([]Field{field("target", say("Applies to", "Gjelder"), say("quotation, purchase, credit or price change.", "quotation, purchase, credit eller price change.")).is("choice")}, policyFields()...)...)
}

func policyFields() []Field {
	return []Field{
		field("title", say("Name", "Navn"), say("Shown as the name of the step.", "Vises som navnet på trinnet.")).is("text"),
		field("role", say("Role", "Rolle"), say("The people of this role decide the step.", "Personer med denne rollen avgjør trinnet.")).is("choice"),
		field("quorum", say("Decided by", "Avgjøres av"), say("any: one of them; all: each of them.", "any: én av dem; all: alle sammen.")).is("choice"),
		field("rule", say("Rule (JSON)", "Regel (JSON)"), say("Rule.encode over Rule.settled.", "Rule.encode av Rule.settled.")).is("json"),
	}
}

func policyActions() []Action {
	return []Action{
		entry("edit", text("Edit policy", "Rediger regel"), text("New documents follow the changed rule; those in review keep their steps.", "Nye dokumenter følger den endrede regelen; de som er til godkjenning, beholder stegene sine."), "admin", "active|disabled", append(policyFields(), optional("reason", say("Reason", "Begrunnelse"), "").is("text"))...),
		entry("enable", text("Turn on", "Slå på"), text("The policy adds its step again.", "Regelen legger til steget sitt igjen."), "admin", "disabled"),
		entry("disable", text("Turn off", "Slå av"), text("The policy adds no step until it is turned on.", "Regelen legger ikke til noe steg før den slås på."), "admin", "active"),
		entry("reorder", text("Move policy", "Flytt regel"), text("Give the policy another place in the order of the steps.", "Gi regelen en annen plass i rekkefølgen av steg."), "admin", "active|disabled", field("position", say("Place", "Plass"), say("1 is the first step.", "1 er det første trinnet.")).is("integer")),
	}
}

// policyInput checks the fields of a new or an edited policy.
func policyInput(db DB, org, target string, f map[string]string) (string, Object, error) {
	title := strings.TrimSpace(f["title"])
	problems := map[string]string{}
	if title == "" || len(title) > 200 {
		problems["title"] = say("Give the policy a name of at most 200 characters.", "Gi regelen et navn på høyst 200 tegn.")
	}
	if !contains(policyTargets, target) {
		problems["target"] = say("Choose quotation, purchase, credit or price change.", "Velg quotation, purchase, credit eller price change.")
	}
	if !contains(approverRoles(target), f["role"]) {
		problems["role"] = say("Choose a role that may approve this: ", "Velg en rolle som kan godkjenne dette: ") + strings.Join(approverRoles(target), ", ") + "."
	}
	if f["quorum"] != "any" && f["quorum"] != "all" {
		problems["quorum"] = say("Choose any or all.", "Velg any eller all.")
	}
	rule, e := parseRule(f["rule"], target)
	if e != nil {
		problems["rule"] = e.(*Problem).Message
	}
	if len(problems) > 0 {
		message := say("Some fields need attention.", "Noen felter må rettes.")
		for _, m := range problems {
			if len(problems) == 1 {
				message = m
			}
		}
		return "", nil, &Problem{Status: 422, Code: "validation", Message: message, Fields: problems}
	}
	return storedPolicyName(title), Object{"target": target, "role": f["role"], "quorum": f["quorum"], "rule": rule}, nil
}

// parseRule reads a rule and runs it once, so an operand that is no number is refused when the
// policy is saved and not when somebody asks for a review.
func parseRule(text, target string) (Object, error) {
	var rule Object
	if len(text) > 16*1024 || json.Unmarshal([]byte(text), &rule) != nil {
		return nil, invalid("rule", say("The rule is not readable.", "Regelen kan ikke leses."))
	}
	if e := validateRule(rule, target); e != nil {
		return nil, e
	}
	return rule, checkOperands(rule)
}

func checkOperands(rule Object) error {
	for _, c := range objects(rule, "children") {
		if e := checkOperands(c); e != nil {
			return e
		}
	}
	if str(rule, "type") != "condition" {
		return nil
	}
	sample := map[string]any{}
	for _, f := range policyFacts {
		if f.ID == str(rule, "field") {
			sample[f.ID] = map[string]any{"number": 0.0, "bool": false, "choice": ""}[f.Kind]
		}
	}
	_, e := evalCondition(rule, sample)
	return e
}

func policiesOf(db DB, org, target string) ([]Record, error) {
	all, e := recordsWhere(db, `org=? AND kind='policies' AND (?='' OR json_extract(data,'$.target')=?)`, org, target, target)
	sort.SliceStable(all, func(i, j int) bool {
		a, b := all[i], all[j]
		if x, y := str(a.Data, "target"), str(b.Data, "target"); x != y {
			return placeIn(policyTargets, x) < placeIn(policyTargets, y)
		}
		if x, y := num(a.Data, "position"), num(b.Data, "position"); x != y {
			return x < y
		}
		return a.ID < b.ID
	})
	return all, e
}

func placeIn(list []string, x string) int {
	for i, y := range list {
		if x == y {
			return i
		}
	}
	return len(list)
}

func (o Operation) createPolicy() (Record, error) {
	f := o.command.Fields
	title, data, e := policyInput(o.db, o.actor.Org, f["target"], f)
	if e != nil {
		return Record{}, e
	}
	others, e := policiesOf(o.db, o.actor.Org, f["target"])
	if e != nil {
		return Record{}, e
	}
	data["position"], data["enabled"] = len(others)+1, true
	return o.add("policies", title, "active", "", "", "", data)
}

func (o Operation) changePolicy(r Record) (Record, error) {
	f := o.command.Fields
	target := str(r.Data, "target")
	switch o.command.Action {
	case "edit":
		title, data, e := policyInput(o.db, r.Org, target, f)
		if e != nil {
			return r, e
		}
		r.Title = title
		for k, v := range data {
			r.Data[k] = v
		}
	case "enable":
		r.Status, r.Data["enabled"] = "active", true
	case "disable":
		r.Status, r.Data["enabled"] = "disabled", false
	case "reorder":
		return o.reorderPolicy(r)
	}
	if e := o.save(&r); e != nil {
		return r, e
	}
	return r, o.stepForAll(target)
}

// stepForAll refuses a change after which a quotation or a purchase could be left without any step:
// one enabled policy of the target must match every document.
func (o Operation) stepForAll(target string) error {
	if target != "quotation" && target != "purchase" {
		return nil
	}
	active, e := activePolicies(o.db, o.actor.Org, target)
	if e != nil {
		return e
	}
	for _, p := range active {
		if rule := objectOf(p.Data, "rule"); len(objects(rule, "children")) == 0 && str(rule, "type") != "condition" && !truthy(rule, "not") {
			return nil
		}
	}
	return invalid("rule", say("Keep one enabled policy without conditions for each ", "Behold én aktiv regel uten betingelser for hver ")+target+say(": a document without a step could not be approved by anyone.", ": et dokument uten noe trinn kunne ikke blitt godkjent av noen."))
}

func (o Operation) reorderPolicy(r Record) (Record, error) {
	list, e := policiesOf(o.db, r.Org, str(r.Data, "target"))
	if e != nil {
		return r, e
	}
	place, e := strconv.Atoi(o.command.Fields["position"])
	if e != nil || place < 1 || place > len(list) {
		return r, invalid("position", say("Choose a place from 1 to ", "Velg en plass fra 1 til ")+strconv.Itoa(len(list))+".")
	}
	order := []Record{}
	for _, p := range list {
		if p.ID != r.ID {
			order = append(order, p)
		}
	}
	order = append(order[:place-1], append([]Record{r}, order[place-1:]...)...)
	for i := range order {
		moved := order[i].ID == r.ID
		if num(order[i].Data, "position") != int64(i+1) || moved {
			order[i].Data["position"] = i + 1
			if e = o.save(&order[i]); e != nil {
				return r, e
			}
		}
		if moved {
			r = order[i]
		}
	}
	return r, nil
}

// policyRules answers GET P/policies/rules: the policies in their order, with what the editor
// offers. The managers and the auditor read it; only the administrator writes.
func (c *Ctx) policyRules() (any, error) {
	list, e := policiesOf(c.db, c.a.Org, "")
	if e != nil {
		return nil, e
	}
	items := []Object{}
	for _, p := range list {
		items = append(items, Object{"id": p.ID, "title": policyName(p.Title), "revision": p.Revision, "enabled": p.Status == "active", "target": str(p.Data, "target"), "role": str(p.Data, "role"), "quorum": firstNonEmpty(str(p.Data, "quorum"), "any"), "rule": p.Data["rule"]})
	}
	roles := Object{}
	for _, t := range policyTargets {
		roles[t] = approverRoles(t)
	}
	rows, e := c.db.Query(`SELECT id,title FROM records WHERE org=? AND kind='suppliers' ORDER BY title,id`, c.a.Org)
	if e != nil {
		return nil, e
	}
	suppliers, e := scanAll(rows, func(rows *sql.Rows) (any, error) {
		var id, title string
		e := rows.Scan(&id, &title)
		return Object{"id": id, "label": title}, e
	})
	return Object{"items": items, "roles": roles, "segments": customerSegments, "suppliers": suppliers, "snapshot": now()}, e
}

// policyCount answers GET P/policies/count?target=&rule=: how many documents of the last twelve
// months the rule holds for, of how many.
func (c *Ctx) policyCount() (any, error) {
	q := c.r.URL.Query()
	target := q.Get("target")
	if !contains(policyTargets, target) {
		return nil, invalid("target", say("Choose quotation, purchase, credit or price change.", "Velg quotation, purchase, credit eller price change."))
	}
	rule, e := parseRule(q.Get("rule"), target)
	if e != nil {
		return nil, e
	}
	matched, total := 0, 0
	if kind := map[string]string{"quotation": "quotations", "purchase": "purchases", "credit": "credits", "price change": "price-changes"}[target]; kind != "" {
		today := clock()
		documents, e := recordsWhere(c.db, `org=? AND kind=? AND created>=? AND status<>'cancelled'`, c.a.Org, kind, today.AddDate(-1, 0, 0).UTC().Format("2006-01-02"))
		if e != nil {
			return nil, e
		}
		for _, r := range documents {
			var facts map[string]any
			switch target {
			case "quotation":
				facts, e = quotationFacts(c.db, r)
			case "purchase":
				facts = purchaseFacts(c.db, r)
			case "price change":
				facts = priceFacts(c.db, r)
			default:
				facts = map[string]any{"total": majorNOK(c.db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), num(r.Data, "amount"))}
			}
			if e != nil {
				return nil, e
			}
			hit, e := evalRule(rule, facts, today)
			if e != nil {
				return nil, e
			}
			total++
			if hit {
				matched++
			}
		}
	}
	return Object{"matched": matched, "total": total}, nil
}

// toleranceLimits are the highest values an administrator may set (SPEC: 10 %, NOK 10 000, NOK 50 000).
var toleranceLimits = matchTolerances{PricePercentBp: 1000, AmountMinor: 1_000_000, FreightMinor: 5_000_000}

type toleranceForm struct {
	matchTolerances
	Revision int `json:"revision"`
}

func toleranceAnswer(db DB, org string) toleranceForm {
	out := toleranceForm{matchTolerances: tolerances(db, org)}
	if r, e := getRecord(db, org, org+"-settings-matching"); e == nil {
		out.Revision = r.Revision
	}
	return out
}

func (c *Ctx) matchingSettings() (any, error) {
	if !can(c.a, "finance.read") && !can(c.a, "admin.policies") || external(c.a) {
		return nil, fail(403, "forbidden", say("The matching settings are for finance and the administrator.", "Toleransene er for økonomi og administratoren."))
	}
	return toleranceAnswer(c.db, c.a.Org), nil
}

// putMatchingSettings writes the tolerances as a record of its own, so they have revisions, a
// conflict check and an audit entry. Invoices matched before keep their state.
func (c *Ctx) putMatchingSettings() (any, error) {
	var input toleranceForm
	if e := c.decode(&input); e != nil {
		return nil, e
	}
	problems := map[string]string{}
	check := func(key string, value, limit int64, message string) {
		if value < 0 || value > limit {
			problems[key] = message
		}
	}
	check("pricePercentBp", input.PricePercentBp, toleranceLimits.PricePercentBp, say("Choose from 0 to 10 %.", "Velg fra 0 til 10 %."))
	check("amountMinor", input.AmountMinor, toleranceLimits.AmountMinor, say("Choose from 0 to NOK 10 000.", "Velg fra 0 til 10 000 kr."))
	check("freightMinor", input.FreightMinor, toleranceLimits.FreightMinor, say("Choose from 0 to NOK 50 000.", "Velg fra 0 til 50 000 kr."))
	if len(problems) > 0 {
		return nil, &Problem{Status: 422, Code: "validation", Message: say("Some limits are outside what is allowed.", "Noen grenser er utenfor det som er tillatt."), Fields: problems}
	}
	id := c.a.Org + "-settings-matching"
	data := Object{"pricePercentBp": input.PricePercentBp, "amountMinor": input.AmountMinor, "freightMinor": input.FreightMinor}
	o := Operation{db: c.db, actor: c.a, command: Command{ID: c.r.Header.Get("Idempotency-Key"), Action: "matching-settings"}, touched: map[pair]bool{}}
	r, e := getRecord(c.db, c.a.Org, id)
	if e != nil {
		if input.Revision != 0 {
			return nil, fail(409, "conflict", say("The settings changed. Review them before saving.", "Innstillingene er endret. Se over dem før du lagrer."))
		}
		created := Record{ID: id, Org: c.a.Org, Kind: "settings", Title: "Matching tolerances", Status: "active", CreatedBy: c.a.ID, Data: data}
		if e = insertRecord(c.db, &created); e == nil {
			e = appendAuditDetail(c.db, c.a, o.command.ID, o.command.Action, created, "Matching tolerances", changesOf(objectFrom(defaultTolerances), data))
		}
	} else if r.Revision != input.Revision {
		return nil, fail(409, "conflict", say("The settings changed. Review them before saving.", "Innstillingene er endret. Se over dem før du lagrer."))
	} else {
		r.Data = data
		e = o.save(&r)
	}
	if e != nil {
		return nil, e
	}
	return toleranceAnswer(c.db, c.a.Org), nil
}

func objectFrom(t matchTolerances) Object {
	return Object{"pricePercentBp": t.PricePercentBp, "amountMinor": t.AmountMinor, "freightMinor": t.FreightMinor}
}
