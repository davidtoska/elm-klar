package main

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Approval policies as rules (signature C, slice H14): the kind `policies` holds a rule over the
// facts of a document (`policyFacts`), a role and a quorum. At "request review" every enabled policy of
// the target is evaluated in order with `evalRule`; each match adds a step whose seats are the
// active members of the role whose approval limit allows the total, minus the preparer. The editor is H32.

// ruleOperators are the operators a stored rule may use; any other is refused when the policy is saved.
var ruleOperators = []string{"is", "isNot", "lt", "lte", "gt", "gte", "between", "notBetween", "anyOf", "noneOf", "empty", "notEmpty", "true", "false", "contains"}

// policyField is one fact a rule may talk about: the same list is `Rule.Field` in the editor.
type policyField struct {
	ID, Kind, Unit string
	Targets        []string
}

// policyFacts is the table of plan section 5 C: every field with its rule kind and unit.
var policyFacts = []policyField{
	{"total", "number", "NOK", []string{"quotation", "purchase", "credit", "price change"}},
	{"discount", "number", "percent", []string{"quotation"}},
	{"margin", "number", "percent", []string{"quotation", "price change"}},
	{"underFloor", "bool", "", []string{"quotation"}},
	{"segment", "choice", "", []string{"quotation"}},
	{"customerOnHold", "bool", "", []string{"quotation"}},
	{"lines", "number", "count", []string{"quotation"}},
	{"supplier", "choice", "", []string{"purchase"}},
	{"late", "bool", "", []string{"purchase"}},
	{"decrease", "number", "percent", []string{"price change"}},
}

// evalRule says whether a rule (the JSON of Rule.encode over Rule.settled) holds for the facts.
// A group with no children holds; a fact that is missing satisfies only the empty and the negative operators.
func evalRule(rule Object, facts map[string]any, today time.Time) (bool, error) {
	switch str(rule, "type") {
	case "", "group":
		children := objects(rule, "children")
		all := str(rule, "combinator") != "any"
		hold := all
		for _, c := range children {
			ok, e := evalRule(c, facts, today)
			if e != nil {
				return false, e
			}
			if all && !ok {
				hold = false
			}
			if !all && ok {
				hold = true
			}
		}
		if len(children) == 0 {
			hold = true
		}
		if b, _ := rule["not"].(bool); b {
			hold = !hold
		}
		return hold, nil
	case "condition":
		return evalCondition(rule, facts)
	}
	return false, fmt.Errorf("unknown rule node %q", str(rule, "type"))
}

func evalCondition(c Object, facts map[string]any) (bool, error) {
	op := str(c, "operator")
	if !contains(ruleOperators, op) {
		return false, invalid("rule", say("The operator ", "Operatoren ")+op+say(" is not supported.", " støttes ikke."))
	}
	values := stringsIn(c, "values")
	fact, present := facts[str(c, "field")]
	if !present || fact == nil {
		return contains([]string{"empty", "isNot", "noneOf", "notBetween"}, op), nil
	}
	switch v := fact.(type) {
	case bool:
		switch op {
		case "true":
			return v, nil
		case "false":
			return !v, nil
		case "empty":
			return false, nil
		case "notEmpty":
			return true, nil
		}
		return false, invalid("rule", say("The operator ", "Operatoren ")+op+say(" does not apply to a yes/no fact.", " kan ikke brukes på et ja/nei-felt."))
	case float64:
		return evalNumber(op, v, values)
	case string:
		return evalText(op, v, values), nil
	}
	return false, fmt.Errorf("unsupported fact type %T", fact)
}

func evalNumber(op string, v float64, values []string) (bool, error) {
	switch op {
	case "empty":
		return false, nil
	case "notEmpty":
		return true, nil
	}
	nums := make([]float64, 0, len(values))
	for _, s := range values {
		n, e := strconv.ParseFloat(strings.TrimSpace(s), 64)
		if e != nil {
			return false, invalid("rule", say("The operand ", "Verdien ")+s+say(" is not a number.", " er ikke et tall."))
		}
		nums = append(nums, n)
	}
	need := map[string]int{"is": 1, "isNot": 1, "lt": 1, "lte": 1, "gt": 1, "gte": 1, "between": 2, "notBetween": 2}
	if n, ok := need[op]; ok && len(nums) < n {
		return false, invalid("rule", say("The operator ", "Operatoren ")+op+say(" needs ", " trenger ")+strconv.Itoa(n)+say(" operand(s).", " verdi(er)."))
	}
	switch op {
	case "is":
		return v == nums[0], nil
	case "isNot":
		return v != nums[0], nil
	case "lt":
		return v < nums[0], nil
	case "lte":
		return v <= nums[0], nil
	case "gt":
		return v > nums[0], nil
	case "gte":
		return v >= nums[0], nil
	case "between":
		return v >= nums[0] && v <= nums[1], nil
	case "notBetween":
		return v < nums[0] || v > nums[1], nil
	case "anyOf":
		for _, n := range nums {
			if v == n {
				return true, nil
			}
		}
		return false, nil
	case "noneOf":
		for _, n := range nums {
			if v == n {
				return false, nil
			}
		}
		return true, nil
	}
	return false, invalid("rule", say("The operator ", "Operatoren ")+op+say(" does not apply to a number.", " kan ikke brukes på et tall."))
}

func evalText(op, v string, values []string) bool {
	v = strings.TrimSpace(v)
	first := ""
	if len(values) > 0 {
		first = strings.TrimSpace(values[0])
	}
	switch op {
	case "is":
		return strings.EqualFold(v, first)
	case "isNot":
		return !strings.EqualFold(v, first)
	case "contains":
		return strings.Contains(strings.ToLower(v), strings.ToLower(first))
	case "empty":
		return v == ""
	case "notEmpty":
		return v != ""
	case "anyOf", "noneOf":
		in := false
		for _, s := range values {
			if strings.EqualFold(v, strings.TrimSpace(s)) {
				in = true
			}
		}
		return in == (op == "anyOf")
	}
	return false
}

// validateRule walks a rule and reports the first operator the evaluator does not know, or a field that is no fact of the target.
func validateRule(rule Object, target string) error {
	switch str(rule, "type") {
	case "", "group":
		for _, c := range objects(rule, "children") {
			if e := validateRule(c, target); e != nil {
				return e
			}
		}
		return nil
	case "condition":
		if !contains(ruleOperators, str(rule, "operator")) {
			return invalid("rule", say("The operator ", "Operatoren ")+str(rule, "operator")+say(" is not supported.", " støttes ikke."))
		}
		for _, f := range policyFacts {
			if f.ID == str(rule, "field") && contains(f.Targets, target) {
				return nil
			}
		}
		return invalid("rule", say("The field ", "Feltet ")+str(rule, "field")+say(" is not a fact of ", " finnes ikke for ")+target+".")
	}
	return invalid("rule", say("A rule holds groups and conditions.", "En regel består av grupper og betingelser."))
}

// majorNOK is an amount in minor units of a currency as NOK major units.
func majorNOK(db DB, org, currency string, minor int64) float64 {
	return float64(toNOK(db, org, currency, clock().Format("2006-01"), minor)) / 100
}

// quotationFacts derives the facts of a quotation (plan section 5 C): total in NOK, the highest line
// discount in percent, the margin in percent of net, under-floor, segment, hold and the line count.
func quotationFacts(db DB, r Record) (map[string]any, error) {
	customer, e := recordByID(db, r.Org, r.Customer)
	if e != nil {
		return nil, e
	}
	var net, cost, high int64
	for _, l := range objects(r.Data, "lines") {
		n, ok := l["net"]
		line := num(l, "quantity")
		if ok {
			net += num(Object{"n": n}, "n")
		} else {
			net += lineNet(line, num(l, "price"), num(l, "discount"))
		}
		unit := num(l, "cost")
		if _, ok := l["cost"]; !ok {
			if p, e := recordByID(db, r.Org, str(l, "product")); e == nil {
				unit = num(p.Data, "cost")
			}
		}
		cost += unit * line
		if d := num(l, "discount"); d > high {
			high = d
		}
	}
	margin := 0.0
	if net > 0 {
		margin = float64(net-cost) * 100 / float64(net)
	}
	total := net
	if t := num(r.Data, "total"); t > 0 {
		total = t
	}
	under, _ := r.Data["underFloor"].(bool)
	return map[string]any{
		"total": majorNOK(db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), total), "discount": float64(high) / 100, "margin": margin,
		"underFloor": under, "segment": str(customer.Data, "segment"), "customerOnHold": customer.Status == "on hold",
		"lines": float64(len(objects(r.Data, "lines"))),
	}, nil
}

// activePolicies are the enabled policies of a target in their order.
func activePolicies(db DB, org, target string) ([]Record, error) {
	all, e := recordsWhere(db, `org=? AND kind='policies' AND status='active'`, org)
	if e != nil {
		return nil, e
	}
	out := []Record{}
	for _, p := range all {
		if str(p.Data, "target") == target {
			out = append(out, p)
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return num(out[i].Data, "position") < num(out[j].Data, "position") })
	return out, nil
}

// seatsOf are the active members of a role whose approval limit (NOK minor units; none means no limit)
// allows the total, minus the people who prepared the document.
func seatsOf(db DB, org, role string, totalNOKMinor int64, exclude []string) ([]Object, error) {
	rows, e := db.Query(`SELECT actor,name,approval_limit FROM memberships WHERE org=? AND role=? AND active=1 ORDER BY actor`, org, role)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	seats := []Object{}
	for rows.Next() {
		var id, name string
		var limit *int64
		if e := rows.Scan(&id, &name, &limit); e != nil {
			return nil, e
		}
		if contains(exclude, id) || (limit != nil && totalNOKMinor > *limit) {
			continue
		}
		seats = append(seats, Object{"actor": id, "name": name})
	}
	return seats, rows.Err()
}

// approvalSteps evaluates the policies of the quotation: one step per match, in order.
func approvalSteps(db DB, r Record, today time.Time) ([]Object, error) {
	target := "quotation"
	var facts map[string]any
	var e error
	amount := num(r.Data, "total")
	if r.Kind == "purchases" {
		target, facts = "purchase", purchaseFacts(db, r)
	} else if r.Kind == "credits" {
		amount = num(r.Data, "amount")
		target, facts = "credit", map[string]any{"total": majorNOK(db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), amount)}
	} else if r.Kind == "price-changes" || r.Kind == "imports" {
		target, facts = "price change", priceFacts(db, r)
	} else if facts, e = quotationFacts(db, r); e != nil {
		return nil, e
	}
	policies, e := activePolicies(db, r.Org, target)
	if e != nil {
		return nil, e
	}
	total := toNOK(db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), clock().Format("2006-01"), amount)
	exclude := []string{r.CreatedBy, str(r.Data, "submittedBy"), str(r.Data, "owner"), str(r.Data, "requestedBy")}
	steps := []Object{}
	for _, p := range policies {
		rule, _ := p.Data["rule"].(map[string]any)
		hit, e := evalRule(Object(rule), facts, today)
		if e != nil {
			return nil, e
		}
		if !hit {
			continue
		}
		seats, e := seatsOf(db, r.Org, str(p.Data, "role"), total, exclude)
		if e != nil {
			return nil, e
		}
		steps = append(steps, Object{"policy": p.ID, "title": p.Title, "role": str(p.Data, "role"), "quorum": firstNonEmpty(str(p.Data, "quorum"), "any"),
			"seats": seats, "decisions": []Object{}, "state": "pending"})
	}
	return steps, nil
}

// noSeat is the 422 of a step nobody can decide.
func noSeat(steps []Object) error {
	for _, s := range steps {
		if len(objects(s, "seats")) == 0 {
			return invalid("approval", sayf("Nobody can approve this: the step \"%s\" has no %s with a limit that covers the total, apart from the preparer.", "Ingen kan godkjenne dette: trinnet «%s» har ingen %s med en grense som dekker summen, utenom den som laget det.", policyName(str(s, "title")), codeName(str(s, "role"))))
		}
	}
	return nil
}

// currentStep is the position of the first step that is not approved, or -1.
func currentStep(steps []Object) int {
	for i, s := range steps {
		if str(s, "state") != "approved" {
			return i
		}
	}
	return -1
}

// decide records the actor's approval on the current step and, when every step is approved, approves the quotation.
func (o Operation) decide(r *Record, today time.Time) error {
	steps := objects(objectOf(r.Data, "approval"), "steps")
	if len(steps) == 0 {
		var e error
		if steps, e = approvalSteps(o.db, *r, today); e != nil {
			return e
		}
		if e = noSeat(steps); e != nil {
			return e
		}
	}
	i := currentStep(steps)
	if i < 0 {
		return fail(409, "transition", say("Every step is already approved.", "Alle trinn er alt godkjent."))
	}
	step := steps[i]
	seat := false
	for _, s := range objects(step, "seats") {
		seat = seat || str(s, "actor") == o.actor.ID
	}
	if !seat {
		return fail(403, "notASeat", sayf("You are not a seat of the step \"%s\": only the named people can decide it.", "Du er ikke med i trinnet «%s»: bare de navngitte personene kan avgjøre det.", policyName(str(step, "title"))))
	}
	decisions := append(objects(step, "decisions"), Object{"actor": o.actor.ID, "name": o.actor.Name, "at": now(), "reason": o.command.Fields["reason"]})
	step["decisions"] = decisions
	if step["quorum"] != "all" || len(decisions) >= len(objects(step, "seats")) {
		step["state"] = "approved"
	}
	r.Data["approval"] = Object{"steps": steps}
	if currentStep(steps) >= 0 {
		return nil
	}
	r.Status = "approved"
	r.Data["approvedBy"] = o.actor.ID
	r.Data["approvedRevision"] = r.Revision
	r.Data["approvedTotal"] = num(r.Data, "total")
	if r.Kind == "credits" {
		r.Data["approvedTotal"] = num(r.Data, "amount")
	}
	return nil
}

// seated reports whether the actor has a seat in the step that is waiting now.
func (o Operation) seated(r Record, today time.Time) (bool, error) {
	view, e := approvalView(o.db, r, today)
	if e != nil {
		return false, e
	}
	return hasSeat(view, o.actor.ID), nil
}

// hasSeat reads an approval view: a seat in the current step, not yet used, for a person who did
// not prepare the document.
func hasSeat(view Object, actor string) bool {
	steps, current := view["steps"].([]Object), view["current"].(int)
	if current < 0 || stopped(view["state"]) || contains(view["preparers"].([]string), actor) {
		return false
	}
	seat := false
	for _, person := range objects(steps[current], "seats") {
		seat = seat || str(person, "actor") == actor
	}
	for _, d := range objects(steps[current], "decisions") {
		seat = seat && str(d, "actor") != actor // the others of an "all" step are still to decide
	}
	return seat
}

// stopped tells whether nobody is to decide any more, because one of them said no.
func stopped(state any) bool { return state == "returned" || state == "rejected" }

func objectOf(o Object, k string) Object {
	m, _ := o[k].(map[string]any)
	if o2, ok := o[k].(Object); ok {
		return o2
	}
	return Object(m)
}

// approvalView is the block of the quotation workspace: the stored steps while the document is in
// review, approved or sent back, a preview of the steps its present content would need while it is a
// draft, and nothing to decide ("decided") when its time for that is over.
func approvalView(db DB, r Record, today time.Time) (Object, error) {
	stored := objects(objectOf(r.Data, "approval"), "steps")
	state := "preview"
	steps := stored
	switch {
	case stoppedBy(stored) != "":
		state = stoppedBy(stored)
	case len(stored) > 0 && r.Status != "draft" && r.Status != "rejected":
		state = map[bool]string{true: "approved", false: "review"}[currentStep(stored) < 0]
	case r.Status == "in review" || r.Status == "awaiting approval" || r.Status == "approved":
		var e error
		if steps, e = approvalSteps(db, r, today); e != nil {
			return nil, e
		}
		state = map[bool]string{true: "approved", false: "review"}[r.Status == "approved"]
	case !contains(undecided, r.Status):
		state, steps = "decided", []Object{}
	default:
		var e error
		if steps, e = approvalSteps(db, r, today); e != nil {
			return nil, e
		}
	}
	problem := ""
	if e := noSeat(steps); e != nil && (state == "preview" || state == "review") {
		problem = e.(*Problem).Message
	}
	named := []Object{}
	for _, s := range steps {
		s = clone(s)
		s["title"] = policyName(str(s, "title"))
		named = append(named, s)
	}
	by := ""
	if id := str(r.Data, "approvedBy"); id != "" && state != "preview" && !stopped(state) {
		by = memberName(db, r.Org, id)
	}
	return Object{"state": state, "steps": named, "current": currentStep(steps), "problem": problem, "approvedBy": by,
		"preparers": []string{r.CreatedBy, str(r.Data, "submittedBy")}}, nil
}

// seedPolicies writes the seeded policies of the organisation (plan section 5 C). The quotation rule
// that matches everything reproduces the one commercial approval of before.
func (g *gen) seedPolicies() {
	anyOf := func(children ...Object) Object {
		return Object{"type": "group", "combinator": "any", "not": false, "children": children}
	}
	all := Object{"type": "group", "combinator": "all", "not": false, "children": []Object{}}
	cond := func(field, op string, values ...string) Object {
		return Object{"type": "condition", "field": field, "operator": op, "values": values}
	}
	put := func(local, target, title, role string, position int, rule Object) {
		g.put(local, "policies", title, "active", "", "", "", Object{"target": target, "rule": rule, "role": role, "quorum": "any", "position": position, "enabled": true})
	}
	put("policy-quotation-commercial", "quotation", "Every quotation: commercial review", "commercial", 1, all)
	put("policy-quotation-manager", "quotation", "Discount over 15 %, margin under 12 % or total over NOK 500 000: manager", "manager", 2,
		anyOf(cond("discount", "gt", "15"), cond("margin", "lt", "12"), cond("total", "gt", "500000")))
	put("policy-purchase-manager", "purchase", "Every purchase: manager", "manager", 1, all)
	put("policy-purchase-finance", "purchase", "Purchase total over NOK 250 000: finance", "finance", 2, anyOf(cond("total", "gt", "250000")))
	put("policy-credit-manager", "credit", "Credit over NOK 25 000: manager", "manager", 1, anyOf(cond("total", "gt", "25000")))
	put("policy-price-commercial", "price change", "Price down more than 10 % or margin under 7.5 %: commercial", "commercial", 1,
		anyOf(cond("decrease", "gt", "10"), cond("margin", "lt", "7.5")))
}
