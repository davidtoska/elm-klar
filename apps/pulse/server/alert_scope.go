package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// The two whitelists of an alert rule (plan 5.3) and the helpers that ask a scope which services it
// holds. Shared by the evaluator, the rule routes, the silences and the seed.

// conditionFields are the fields a rule's condition may name (plan 5.3). The two burn rates (X12) read the availability SLO of the service: error ratio over 1 or 6 hours divided by what the target allows.
var conditionFields = map[string]ruleField{
	"error_rate":   {kind: kindNumber},
	"latency_p50":  {kind: kindNumber},
	"latency_p95":  {kind: kindNumber},
	"requests":     {kind: kindNumber},
	"cpu":          {kind: kindNumber},
	"memory":       {kind: kindNumber},
	"saturation":   {kind: kindNumber},
	"burn_rate_1h": {kind: kindNumber},
	"burn_rate_6h": {kind: kindNumber},
}

// scopeFields are the fields a scope may name: the service whitelist without the status column.
var scopeFields = map[string]ruleField{
	"service": serviceFields["service"], "team": serviceFields["team"], "tier": serviceFields["tier"],
	"kind": serviceFields["kind"], "tag": serviceFields["tag"],
}

const scopeFrom = `services s JOIN teams t ON t.id=s.team_id`

// completeConditions counts the conditions of a rule that have their operands; a scope or a condition
// with none says nothing and is refused when saved.
func (n *ruleNode) completeConditions() int {
	if n.Type == "condition" {
		if n.complete() {
			return 1
		}
		return 0
	}
	total := 0
	for _, ch := range n.Children {
		if ch != nil {
			total += ch.completeConditions()
		}
	}
	return total
}

// referenced lists the condition fields a rule uses, once each, in the order they appear.
func (n *ruleNode) referenced(into *[]string) {
	if n.Type == "condition" {
		if n.complete() && !contains(*into, n.Field) {
			*into = append(*into, n.Field)
		}
		return
	}
	for _, ch := range n.Children {
		if ch != nil {
			ch.referenced(into)
		}
	}
}

// firstInScope is the key of the first live service by name that a scope holds, "" for none.
func firstInScope(db DB, scope string) (string, error) {
	n, err := parseRule(scope)
	if err != nil || n.completeConditions() == 0 {
		return "", nil
	}
	cond, args := n.toSQL(scopeFields, time.Time{})
	var key string
	err = db.QueryRow(`SELECT s.key FROM `+scopeFrom+` WHERE s.archived_at IS NULL AND (`+cond+`) ORDER BY s.name LIMIT 1`, args...).Scan(&key)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return key, err
}

// scopeServices returns the ids of the live services a scope holds, in id order. extra is an SQL
// condition of the caller's own (never request text), with its arguments.
func scopeServices(db DB, scope *ruleNode, extra string, args ...any) ([]int64, error) {
	if scope.completeConditions() == 0 {
		return nil, nil
	}
	cond, cargs := scope.toSQL(scopeFields, time.Time{})
	q := `SELECT s.id FROM ` + scopeFrom + ` WHERE s.archived_at IS NULL AND (` + cond + `)`
	if extra != "" {
		q += " AND " + extra
	}
	rows, err := db.Query(q+` ORDER BY s.id`, append(cargs, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// rulesHolding returns the ids of the rules whose scope holds the service; nil for an unknown service.
func (c *Ctx) rulesHolding(key string) ([]int64, error) {
	var sid int64
	if err := c.DB.QueryRow(`SELECT id FROM services WHERE key=?`, key).Scan(&sid); err != nil {
		return nil, nil
	}
	rows, err := c.DB.Query(`SELECT id,scope_json FROM alert_rules ORDER BY id`)
	if err != nil {
		return nil, err
	}
	type pair struct {
		id    int64
		scope string
	}
	var all []pair
	for rows.Next() {
		var p pair
		if err = rows.Scan(&p.id, &p.scope); err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, p)
	}
	rows.Close()
	out := []int64{}
	for _, p := range all {
		n, err := parseRule(p.scope)
		if err != nil {
			continue
		}
		ids, err := scopeServices(c.DB, n, "s.id=?", sid)
		if err != nil {
			return nil, err
		}
		if len(ids) > 0 {
			out = append(out, p.id)
		}
	}
	return out, nil
}

// scopeKeys finds the key a condition on a named field must have. Without it "is not Payments" (the name, not the
// key) excludes nothing and is saved as if it did.
var scopeKeys = map[string]struct{ query, en, nb string }{
	"service": {`SELECT 1 FROM services WHERE key=?`, "There is no service with the key \"%s\".", "Det finnes ingen tjeneste med nøkkelen \"%s\"."},
	"team":    {`SELECT 1 FROM teams WHERE key=?`, "There is no team with the key \"%s\".", "Det finnes ikke noe team med nøkkelen \"%s\"."},
	"tag":     {`SELECT 1 FROM service_tags WHERE tag=? LIMIT 1`, "No service has the tag \"%s\".", "Ingen tjeneste har etiketten \"%s\"."},
}

// unknownInScope is the first whole value of a scope that names nothing, as a sentence, or "".
func (c *Ctx) unknownInScope(n *ruleNode) string {
	for _, ch := range n.Children {
		if problem := c.unknownInScope(ch); problem != "" {
			return problem
		}
	}
	known, ok := scopeKeys[n.Field]
	if n.Type != "condition" || !ok || !contains([]string{"is", "isNot", "anyOf", "noneOf"}, n.Operator) {
		return ""
	}
	for _, v := range n.Values {
		v = strings.TrimSpace(v)
		var one int
		if err := c.DB.QueryRow(known.query, v).Scan(&one); errors.Is(err, sql.ErrNoRows) {
			return c.Say(fmt.Sprintf(known.en, v), fmt.Sprintf(known.nb, v))
		}
	}
	return ""
}

// scopeChoices is what a person chooses a scope from: the live services by name, and the tags they have.
func scopeChoices(db DB) ([]serviceRef, []string, error) {
	services, tags := []serviceRef{}, []string{}
	rows, err := db.Query(`SELECT key,name FROM services WHERE archived_at IS NULL ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var s serviceRef
		if err = rows.Scan(&s.Key, &s.Name); err != nil {
			return nil, nil, err
		}
		services = append(services, s)
	}
	if err = rows.Err(); err != nil {
		return nil, nil, err
	}
	worn, err := db.Query(`SELECT DISTINCT g.tag FROM service_tags g JOIN services s ON s.id=g.service_id WHERE s.archived_at IS NULL ORDER BY g.tag`)
	if err != nil {
		return nil, nil, err
	}
	defer worn.Close()
	for worn.Next() {
		var t string
		if err = worn.Scan(&t); err != nil {
			return nil, nil, err
		}
		tags = append(tags, t)
	}
	return services, tags, worn.Err()
}
