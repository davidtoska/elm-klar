package main

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"sort"
	"time"
)

// Evaluating a flag for a tenant (F1): off, override, the rules top to bottom, the fallthrough.

type flagVariation struct {
	Key   string `json:"key"`
	Name  string `json:"name"`
	Value any    `json:"value"`
}

type flagWeight struct {
	Variation string `json:"variation"`
	Weight    int    `json:"weight"`
}

// flagServe is what a rule or the fallthrough hands out: one variation, or a split in percent.
type flagServe struct {
	Variation string       `json:"variation,omitempty"`
	Rollout   []flagWeight `json:"rollout,omitempty"`
}

type flagRuleRow struct {
	ID    int             `json:"id"`
	Name  string          `json:"name"`
	Rule  json.RawMessage `json:"rule"`
	Serve flagServe       `json:"serve"`
}

type flagEnv struct {
	Enabled      bool          `json:"enabled"`
	OffVariation string        `json:"offVariation"`
	Fallthrough  flagServe     `json:"fallthrough"`
	Rules        []flagRuleRow `json:"rules"`
}

// bucketOf places a tenant on 0.000-99.999 for a flag: the first four bytes of
// SHA-256(salt + "." + slug) mod 100 000, divided by 1 000. It does not depend on the
// percentage, so raising a percentage only adds tenants.
func bucketOf(salt, slug string) float64 {
	sum := sha256.Sum256([]byte(salt + "." + slug))
	return float64(binary.BigEndian.Uint32(sum[:4])%100000) / 1000
}

// pick chooses the variation of a serve for a bucket, and the slot [from, to) it fell in.
func (s flagServe) pick(bucket float64) (variation string, from, to float64) {
	if s.Variation != "" || len(s.Rollout) == 0 {
		return s.Variation, 0, 100
	}
	cum := 0.0
	for _, w := range s.Rollout {
		next := cum + float64(w.Weight)
		if bucket < next {
			return w.Variation, cum, next
		}
		cum = next
	}
	last := s.Rollout[len(s.Rollout)-1]
	return last.Variation, cum - float64(last.Weight), cum
}

// servesNonOff says whether anyone could get a variation other than the off one.
func (s flagServe) servesNonOff(off string) bool {
	if s.Variation != "" {
		return s.Variation != off
	}
	for _, w := range s.Rollout {
		if w.Variation != off && w.Weight > 0 {
			return true
		}
	}
	return false
}

// snapshotHash is the hash of what an environment does; two environments with the same hash
// treat every tenant alike (rule ids and names are not part of it).
func (e flagEnv) snapshotHash() string {
	type r struct {
		Rule  any       `json:"rule"`
		Serve flagServe `json:"serve"`
	}
	rules := make([]r, len(e.Rules))
	for i, x := range e.Rules {
		// the rule as a value, so that key order and spacing of the stored text do not matter
		var rule any
		_ = json.Unmarshal(x.Rule, &rule)
		rules[i] = r{rule, x.Serve}
	}
	raw, _ := json.Marshal(struct {
		E bool      `json:"e"`
		O string    `json:"o"`
		F flagServe `json:"f"`
		R []r       `json:"r"`
	}{e.Enabled, e.OffVariation, e.Fallthrough, rules})
	sum := sha256.Sum256(raw)
	return hexOf(sum[:8])
}

func hexOf(b []byte) string {
	const digits = "0123456789abcdef"
	out := make([]byte, 0, len(b)*2)
	for _, x := range b {
		out = append(out, digits[x>>4], digits[x&15])
	}
	return string(out)
}

// evaluation is the answer of "why did this tenant get this variation".
type evaluation struct {
	Variation string       `json:"variation"`
	Name      string       `json:"name"`
	Value     any          `json:"value"`
	Reason    string       `json:"reason"` // off, override, rule, fallthrough
	RuleIndex *int         `json:"ruleIndex"`
	RuleName  string       `json:"ruleName"`
	Bucket    *float64     `json:"bucket"`
	Rollout   []flagWeight `json:"rollout"`
	SlotFrom  *float64     `json:"slotFrom"`
	SlotTo    *float64     `json:"slotTo"`
	Archived  bool         `json:"archived"`
	Note      string       `json:"note"`
}

// ruleMatcher answers whether rule i (0-based) holds for the tenant being evaluated.
type ruleMatcher func(i int) (bool, error)

// evaluate runs one environment for one tenant. override is the variation of the tenant's
// override, "" when it has none.
func evaluate(f *flagRow, env flagEnv, slug, override string, matches ruleMatcher) (evaluation, error) {
	out := evaluation{Archived: f.Archived != ""}
	set := func(variation string) {
		out.Variation = variation
		for _, v := range f.Variations {
			if v.Key == variation {
				out.Name, out.Value = v.Name, v.Value
			}
		}
	}
	if out.Archived || !env.Enabled {
		out.Reason = "off"
		set(env.OffVariation)
		return out, nil
	}
	if override != "" {
		out.Reason = "override"
		set(override)
		return out, nil
	}
	bucket := bucketOf(f.Salt, slug)
	for i, r := range env.Rules {
		ok, err := matches(i)
		if err != nil {
			return out, err
		}
		if ok {
			idx := i + 1
			out.Reason, out.RuleIndex, out.RuleName = "rule", &idx, r.Name
			finish(&out, set, r.Serve, bucket)
			return out, nil
		}
	}
	out.Reason = "fallthrough"
	finish(&out, set, env.Fallthrough, bucket)
	return out, nil
}

func finish(out *evaluation, set func(string), s flagServe, bucket float64) {
	v, from, to := s.pick(bucket)
	set(v)
	out.Bucket, out.Rollout = &bucket, s.Rollout
	if s.Variation == "" && len(s.Rollout) > 0 {
		out.SlotFrom, out.SlotTo = &from, &to
	}
}

// ruleMatchers compiles an environment's rules for matching tenants: one query per rule
// (`ids`) for a whole population, or one count for a single tenant (`for`).
type compiledRules struct {
	sql  []string
	args [][]any
}

func compileRules(env flagEnv, now time.Time) (compiledRules, error) {
	var c compiledRules
	for _, r := range env.Rules {
		s, a, err := translateRule(r.Rule, now)
		if err != nil {
			return c, err
		}
		c.sql, c.args = append(c.sql, s), append(c.args, a)
	}
	return c, nil
}

func (c compiledRules) forTenant(db DB, id int64) ruleMatcher {
	return func(i int) (bool, error) {
		var n int
		err := db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE (`+c.sql[i]+`) AND id=?`, append(append([]any{}, c.args[i]...), id)...).Scan(&n)
		return n > 0, err
	}
}

// idSets returns, per rule, the ids of the tenants it matches.
func (c compiledRules) idSets(db DB) ([]map[int64]bool, error) {
	out := make([]map[int64]bool, len(c.sql))
	for i := range c.sql {
		rows, err := db.Query(`SELECT id FROM tenants WHERE `+c.sql[i], c.args[i]...)
		if err != nil {
			return nil, err
		}
		set := map[int64]bool{}
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				_ = rows.Close()
				return nil, err
			}
			set[id] = true
		}
		_ = rows.Close()
		out[i] = set
	}
	return out, nil
}

type exposureRow struct {
	Variation string `json:"variation"`
	Name      string `json:"name"`
	Count     int    `json:"count"`
}

// exposure evaluates every tenant under an environment and counts per variation and reason.
func exposure(db DB, f *flagRow, env flagEnv, overrides map[int64]string, now time.Time) (rows []exposureRow, reasons map[string]int, total int, err error) {
	compiled, err := compileRules(env, now)
	if err != nil {
		return nil, nil, 0, err
	}
	sets, err := compiled.idSets(db)
	if err != nil {
		return nil, nil, 0, err
	}
	trs, err := db.Query(`SELECT id,slug FROM tenants ORDER BY id`)
	if err != nil {
		return nil, nil, 0, err
	}
	defer trs.Close()
	counts, reasons := map[string]int{}, map[string]int{"off": 0, "override": 0, "rule": 0, "fallthrough": 0}
	for trs.Next() {
		var id int64
		var slug string
		if err := trs.Scan(&id, &slug); err != nil {
			return nil, nil, 0, err
		}
		ev, err := evaluate(f, env, slug, overrides[id], func(i int) (bool, error) { return sets[i][id], nil })
		if err != nil {
			return nil, nil, 0, err
		}
		counts[ev.Variation]++
		reasons[ev.Reason]++
		total++
	}
	for _, v := range f.Variations {
		rows = append(rows, exposureRow{v.Key, v.Name, counts[v.Key]})
		delete(counts, v.Key)
	}
	var rest []string
	for k := range counts {
		rest = append(rest, k)
	}
	sort.Strings(rest)
	for _, k := range rest {
		rows = append(rows, exposureRow{k, k, counts[k]})
	}
	return rows, reasons, total, trs.Err()
}
