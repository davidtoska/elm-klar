package main

import (
	"encoding/json"
	"math"
	"strings"
	"time"
	"unicode/utf8"
)

// The write side of one flag environment (S14): saving the targeting a person drafted, the master
// switch, and the exposure diff the save bar shows before anything is written (F1, F2).

const maxFlagRules = 20

type weightIn struct {
	Variation string  `json:"variation"`
	Weight    float64 `json:"weight"`
}

type serveIn struct {
	Variation string     `json:"variation"`
	Rollout   []weightIn `json:"rollout"`
}

type ruleIn struct {
	ID    int             `json:"id"`
	Name  string          `json:"name"`
	Rule  json.RawMessage `json:"rule"`
	Serve serveIn         `json:"serve"`
}

// envIn is a drafted environment: the body of the save (with version and comment) and of the
// exposure diff (without them).
type envIn struct {
	Version      int64    `json:"version"`
	Enabled      bool     `json:"enabled"`
	OffVariation string   `json:"offVariation"`
	Fallthrough  serveIn  `json:"fallthrough"`
	Rules        []ruleIn `json:"rules"`
	Comment      string   `json:"comment"`
}

type fieldSink interface{ Add(f, en, nb string) }

// serve checks one serve: a variation that exists, or a split whose weights are whole numbers
// from 0 to 100 that sum to 100, each variation at most once.
func (f *flagRow) serve(in serveIn, field string, v fieldSink) flagServe {
	known := map[string]bool{}
	for _, x := range f.Variations {
		known[x.Key] = true
	}
	switch {
	case in.Variation != "" && len(in.Rollout) > 0:
		v.Add(field, "Serve one variation or a split, not both.", "Server én variant eller en fordeling, ikke begge.")
	case in.Variation != "":
		if !known[in.Variation] {
			v.Add(field, "This variation does not exist.", "Denne varianten finnes ikke.")
		}
		return flagServe{Variation: in.Variation}
	case len(in.Rollout) == 0:
		v.Add(field, "Choose what to serve.", "Velg hva som skal serveres.")
	}
	out := flagServe{}
	seen, sum := map[string]bool{}, 0.0
	for _, w := range in.Rollout {
		switch {
		case !known[w.Variation]:
			v.Add(field+".rollout", "A split names a variation that does not exist.", "Fordelingen nevner en variant som ikke finnes.")
		case seen[w.Variation]:
			v.Add(field+".rollout", "Each variation appears once in a split.", "Hver variant står én gang i en fordeling.")
		case w.Weight != math.Trunc(w.Weight) || w.Weight < 0 || w.Weight > 100:
			v.Add(field+".rollout", "Weights are whole percentages from 0 to 100.", "Vektene er hele prosent fra 0 til 100.")
		}
		seen[w.Variation] = true
		sum += w.Weight
		out.Rollout = append(out.Rollout, flagWeight{w.Variation, int(w.Weight)})
	}
	if len(in.Rollout) > 0 && sum != 100 {
		v.Add(field+".rollout", "The weights must add up to 100 %.", "Vektene må bli 100 % til sammen.")
	}
	return out
}

// draftEnv checks a drafted environment field by field and gives it in the stored form. A rule that
// does not translate is refused on its own field (`rules.<n>.rule`); new rules get fresh ids.
func (c *Ctx) draftEnv(f *flagRow, in envIn, v fieldSink) flagEnv {
	out := flagEnv{Enabled: in.Enabled, OffVariation: in.OffVariation, Rules: []flagRuleRow{}}
	known := false
	for _, x := range f.Variations {
		known = known || x.Key == in.OffVariation
	}
	if !known {
		v.Add("offVariation", "Choose the variation served when the flag is off.", "Velg varianten som serveres når flagget er av.")
	}
	out.Fallthrough = f.serve(in.Fallthrough, "fallthrough", v)
	if len(in.Rules) > maxFlagRules {
		v.Add("rules", "At most 20 rules.", "Høyst 20 regler.")
	}
	next, used := 0, map[int]bool{}
	for _, r := range in.Rules {
		if r.ID > next {
			next = r.ID
		}
	}
	for i, r := range in.Rules {
		field := "rules." + itoa(int64(i)) + "."
		name := strings.TrimSpace(r.Name)
		if utf8.RuneCountInString(name) > 80 {
			v.Add(field+"name", "At most 80 characters.", "Høyst 80 tegn.")
		}
		if _, _, err := translateRule(r.Rule, c.Now()); err != nil {
			if re, ok := err.(*ruleError); ok {
				v.Add(field+"rule", re.en, re.nb)
			} else {
				v.Add(field+"rule", "This rule cannot be read.", "Denne regelen kan ikke leses.")
			}
		}
		id := r.ID
		if id <= 0 || used[id] {
			next++
			id = next
		}
		used[id] = true
		out.Rules = append(out.Rules, flagRuleRow{ID: id, Name: name, Rule: r.Rule, Serve: f.serve(r.Serve, field+"serve", v)})
	}
	return out
}

// checkComment: production needs a comment of 5 characters or more; every comment is at most 500.
func checkComment(env, comment string, v fieldSink) string {
	comment = strings.TrimSpace(comment)
	n := utf8.RuneCountInString(comment)
	if env == "production" && n < 5 {
		v.Add("comment", "Production needs a comment of at least 5 characters: what changes and why.", "Produksjon krever en kommentar på minst 5 tegn: hva endres og hvorfor.")
	}
	if n > 500 {
		v.Add("comment", "At most 500 characters.", "Høyst 500 tegn.")
	}
	return comment
}

// envWrite opens a write on an environment: production needs flag.publish on top of the route's
// flag.write, an archived flag takes no change.
func (c *Ctx) envWrite() (*flagRow, string, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, "", err
	}
	if env == "production" {
		if err := c.Require("flag.publish"); err != nil {
			return nil, "", err
		}
	}
	if f.Archived != "" {
		return nil, "", c.Fail(409, "flagArchived", "This flag is archived. Restore it before changing its targeting.", "Dette flagget er arkivert. Gjenopprett det før du endrer målrettingen.")
	}
	return f, env, nil
}

// conflict is the 409 of a stale version, with the environment as it is now (and its last comment).
func (c *Ctx) envConflict(f *flagRow, env string) error {
	current, err := c.envAnswer(f, env)
	if err != nil {
		return err
	}
	return &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
		Message: c.Say("Someone else saved this environment while you edited it. Compare and choose.", "Noen andre lagret dette miljøet mens du redigerte. Sammenlign og velg.")}
}

// storeEnv writes the new state of an environment with the version that was read, a flag_versions
// row and the audit row. A version that moved meanwhile is the conflict.
func (c *Ctx) storeEnv(f *flagRow, env string, e flagEnv, version int64, comment, action, summary string) (any, error) {
	fall, _ := json.Marshal(e.Fallthrough)
	rules, _ := json.Marshal(e.Rules)
	snapshot, _ := json.Marshal(e)
	now := stamp(c.Now())
	res, err := c.DB.Exec(`UPDATE flag_envs SET enabled=?,off_variation=?,fallthrough=?,rules=?,snapshot_hash=?,updated_at=?,version=version+1 WHERE flag_id=? AND env=? AND version=?`,
		boolInt(e.Enabled), e.OffVariation, string(fall), string(rules), e.snapshotHash(), now, f.ID, env, version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.envConflict(f, env)
	}
	if _, err := c.DB.Exec(`INSERT INTO flag_versions(flag_id,env,n,at,user_id,user_name,comment,snapshot) VALUES(?,?,?,?,?,?,?,?)`,
		f.ID, env, version+1, now, c.User.ID, c.User.Name, comment, string(snapshot)); err != nil {
		return nil, err
	}
	if err := c.audit(action, "flag", f.ID, summary, map[string]any{"key": f.Key, "env": env, "version": version + 1, "comment": comment}); err != nil {
		return nil, err
	}
	return c.envAnswer(f, env)
}

// putFlagEnv: PUT /api/flags/{key}/environments/{env} (flag.write; production also flag.publish).
func putFlagEnv(c *Ctx) (any, error) {
	f, env, err := c.envWrite()
	if err != nil {
		return nil, err
	}
	var in envIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	stored, version, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	if in.Version != version {
		return nil, c.envConflict(f, env)
	}
	v := c.Fields()
	e := c.draftEnv(f, in, v)
	comment := checkComment(env, in.Comment, v)
	if err := v.Err(); err != nil {
		return nil, err
	}
	if err := c.rolloutOwns(f.ID, env, stored.Fallthrough, e.Fallthrough); err != nil {
		return nil, err
	}
	return c.storeEnv(f, env, e, version, comment, "flag.targeting", c.User.Name+" changed the targeting of "+f.Key+" in "+env)
}

// toggleFlagEnv: POST /api/flags/{key}/environments/{env}/toggle (as the PUT): the master switch.
func toggleFlagEnv(c *Ctx) (any, error) {
	f, env, err := c.envWrite()
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64  `json:"version"`
		Enabled bool   `json:"enabled"`
		Comment string `json:"comment"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	e, version, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	if in.Version != version {
		return nil, c.envConflict(f, env)
	}
	v := c.Fields()
	comment := checkComment(env, in.Comment, v)
	if err := v.Err(); err != nil {
		return nil, err
	}
	e.Enabled = in.Enabled
	word := "off"
	if in.Enabled {
		word = "on"
	}
	return c.storeEnv(f, env, e, version, comment, "flag.toggle", c.User.Name+" turned "+f.Key+" "+word+" in "+env)
}

// assignments evaluates every tenant under an environment: tenant id to variation.
func assignments(db DB, f *flagRow, env flagEnv, overrides map[int64]string, now time.Time) (map[int64]string, error) {
	compiled, err := compileRules(env, now)
	if err != nil {
		return nil, err
	}
	sets, err := compiled.idSets(db)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT id,slug FROM tenants ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]string{}
	for rows.Next() {
		var id int64
		var slug string
		if err := rows.Scan(&id, &slug); err != nil {
			return nil, err
		}
		ev, err := evaluate(f, env, slug, overrides[id], func(i int) (bool, error) { return sets[i][id], nil })
		if err != nil {
			return nil, err
		}
		out[id] = ev.Variation
	}
	return out, rows.Err()
}

type diffVariation struct {
	Variation string `json:"variation"`
	Name      string `json:"name"`
	Before    int    `json:"before"`
	After     int    `json:"after"`
}

// flagExposureDiff: POST /api/flags/{key}/environments/{env}/exposure-diff (flag.read), a query. A
// tenant is exposed when it gets a variation other than the environment's off variation; the answer
// says how many are exposed under the stored and the drafted environment, and how many each adds
// and removes. Overrides count in both.
func flagExposureDiff(c *Ctx) (any, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, err
	}
	var in envIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	draft := c.draftEnv(f, in, v)
	if err := v.Err(); err != nil {
		return nil, err
	}
	stored, _, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	overrides, err := c.overridesOf(f.ID, env)
	if err != nil {
		return nil, err
	}
	before, err := assignments(c.DB, f, stored, overrides, c.Now())
	if err != nil {
		return nil, err
	}
	after, err := assignments(c.DB, f, draft, overrides, c.Now())
	if err != nil {
		return nil, err
	}
	out := struct {
		Total      int             `json:"total"`
		Before     int             `json:"before"`
		After      int             `json:"after"`
		Added      int             `json:"added"`
		Removed    int             `json:"removed"`
		Changed    int             `json:"changed"`
		Variations []diffVariation `json:"variations"`
	}{Total: len(after), Variations: []diffVariation{}}
	counts := map[string]*diffVariation{}
	for _, x := range f.Variations {
		d := &diffVariation{Variation: x.Key, Name: x.Name}
		counts[x.Key] = d
	}
	for id, a := range after {
		b := before[id]
		wasIn, isIn := b != stored.OffVariation, a != draft.OffVariation
		if wasIn {
			out.Before++
		}
		if isIn {
			out.After++
		}
		if isIn && !wasIn {
			out.Added++
		}
		if wasIn && !isIn {
			out.Removed++
		}
		if a != b {
			out.Changed++
		}
		if d := counts[b]; d != nil {
			d.Before++
		}
		if d := counts[a]; d != nil {
			d.After++
		}
	}
	for _, x := range f.Variations {
		out.Variations = append(out.Variations, *counts[x.Key])
	}
	return out, nil
}
