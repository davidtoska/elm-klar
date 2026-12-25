package main

import (
	"database/sql"
	"encoding/json"
	"time"
)

// The flags area of the seed (section 3, S13). Anchor: flags. One anchor flag, twelve customer flags
// (entitlements whose first rule is a plan rule; plans.features lists them), and internal flags
// with the usual mix: rollouts, rules, nine that went to everyone and were never cleaned up.

type customerFlag struct{ key, name, minPlan string }

var customerFlags = []customerFlag{
	{"advanced-search", "Advanced search", "starter"},
	{"webhook-retries-extended", "Extended webhook retries", "growth"},
	{"sso-saml", "Single sign-on", "scale"},
	{"custom-roles", "Custom roles", "growth"},
	{"audit-log-export", "Audit log export", "growth"},
	{"ip-allowlist", "IP allow-list", "growth"},
	{"priority-queue", "Priority event queue", "scale"},
	{"sandbox-environments", "Sandbox environments", "starter"},
	{"usage-alerts", "Usage alerts", "starter"},
	{"dedicated-region", "Dedicated region", "enterprise"},
	{"custom-retention", "Custom data retention", "scale"},
	{"white-label-portal", "White-label portal", "enterprise"},
}

var flagPrefixes = []string{"fast", "new", "async", "beta", "v2", "lazy", "smart", "bulk", "live", "safe"}
var flagAreas = []string{"search-index", "billing-run", "webhook-fanout", "audit-view", "usage-rollup", "invoice-pdf", "tenant-merge", "session-sweep", "key-rotation", "dashboard-tiles"}

var planOrder = []string{"free", "starter", "growth", "scale", "enterprise"}

func onOffVariations() []flagVariation {
	return []flagVariation{{"on", "On", true}, {"off", "Off", false}}
}

func rolloutOf(percent int) flagServe {
	return flagServe{Rollout: []flagWeight{{"on", percent}, {"off", 100 - percent}}}
}

// ruleJSON is a rule in the form Rule.encode writes: all (or any) of the conditions.
func ruleJSON(combinator string, conds ...map[string]any) json.RawMessage {
	children := make([]any, len(conds))
	for i, c := range conds {
		c["type"] = "condition"
		children[i] = c
	}
	raw, _ := json.Marshal(map[string]any{"type": "group", "combinator": combinator, "not": false, "children": children})
	return raw
}

func cond(field, operator string, values ...string) map[string]any {
	return map[string]any{"field": field, "operator": operator, "values": values}
}

func plansFrom(min string) []string {
	for i, p := range planOrder {
		if p == min {
			return planOrder[i:]
		}
	}
	return nil
}

type seededFlag struct {
	key, name, desc, audience string
	tags                      []string
	prod, stage               flagEnv
	prodAge, stageAge         time.Duration
	archived                  bool
}

func seedFlags(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "flags")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		rng := areaRand(13)
		var staff []struct {
			id   int64
			name string
		}
		rows, err := tx.Query(`SELECT id,name FROM users WHERE kind='staff' AND active=1 ORDER BY id`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var s struct {
				id   int64
				name string
			}
			if err := rows.Scan(&s.id, &s.name); err != nil {
				_ = rows.Close()
				return err
			}
			staff = append(staff, s)
		}
		_ = rows.Close()
		var tenantIDs []int64
		rows, err = tx.Query(`SELECT id FROM tenants ORDER BY id`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				_ = rows.Close()
				return err
			}
			tenantIDs = append(tenantIDs, id)
		}
		_ = rows.Close()
		if len(staff) == 0 || len(tenantIDs) == 0 {
			return nil
		}
		total, customers, stale := 60, 12, 9
		versionsPer, overrides := 12, 900
		if size.name == "small" {
			total, customers, stale, versionsPer, overrides = 10, 3, 2, 2, 20
		}
		var flags []seededFlag
		offServe := flagServe{Variation: "off"}
		// the anchor: production on at 10 %, staging has the plan-and-country rule and 25 %
		flags = append(flags, seededFlag{key: "new-export-pipeline", name: "New export pipeline", audience: "internal", tags: []string{"export", "beta"},
			desc: "Streams large exports through the new pipeline.",
			prod: flagEnv{Enabled: true, OffVariation: "off", Fallthrough: rolloutOf(10), Rules: []flagRuleRow{}}, prodAge: 6 * 24 * time.Hour,
			stage: flagEnv{Enabled: true, OffVariation: "off", Fallthrough: rolloutOf(25), Rules: []flagRuleRow{
				{ID: 1, Name: "Scale and Enterprise in Norway", Rule: ruleJSON("all", cond("plan", "anyOf", "enterprise", "scale"), cond("country", "is", "NO")), Serve: flagServe{Variation: "on"}}}},
			stageAge: 2 * 24 * time.Hour})
		for _, cf := range customerFlags[:customers] {
			rule := flagRuleRow{ID: 1, Name: "Plans that include it", Rule: ruleJSON("all", cond("plan", "anyOf", plansFrom(cf.minPlan)...)), Serve: flagServe{Variation: "on"}}
			env := flagEnv{Enabled: true, OffVariation: "off", Fallthrough: offServe, Rules: []flagRuleRow{rule}}
			flags = append(flags, seededFlag{key: cf.key, name: cf.name, desc: "Entitlement: " + cf.name + ".", audience: "customer", tags: []string{"entitlement"},
				prod: env, stage: env, prodAge: time.Duration(30+rng.IntN(300)) * 24 * time.Hour, stageAge: time.Duration(30+rng.IntN(300)) * 24 * time.Hour})
		}
		names := map[string]bool{"new-export-pipeline": true}
		for len(flags) < total {
			key := flagPrefixes[rng.IntN(len(flagPrefixes))] + "-" + flagAreas[rng.IntN(len(flagAreas))]
			if names[key] {
				continue
			}
			names[key] = true
			i := len(flags) - 1 - customers
			f := seededFlag{key: key, name: titleOf(key), desc: "Internal switch for " + titleOf(key) + ".", audience: "internal", tags: []string{flagAreas[rng.IntN(len(flagAreas))]}}
			off := flagEnv{OffVariation: "off", Fallthrough: offServe, Rules: []flagRuleRow{}}
			switch {
			case i < stale: // went to everyone and was never cleaned up
				f.prod = flagEnv{Enabled: true, OffVariation: "off", Fallthrough: flagServe{Variation: "on"}, Rules: []flagRuleRow{}}
				f.stage = f.prod
				f.prodAge, f.stageAge = time.Duration(61+rng.IntN(160))*24*time.Hour, time.Duration(61+rng.IntN(160))*24*time.Hour
			case i%3 == 0: // a rollout in progress
				pct := []int{5, 10, 25, 50}[rng.IntN(4)]
				f.prod = flagEnv{Enabled: true, OffVariation: "off", Fallthrough: rolloutOf(pct), Rules: []flagRuleRow{}}
				f.stage = flagEnv{Enabled: true, OffVariation: "off", Fallthrough: rolloutOf(min(100, pct*2)), Rules: []flagRuleRow{}}
				f.prodAge, f.stageAge = time.Duration(1+rng.IntN(40))*24*time.Hour, time.Duration(rng.IntN(10))*24*time.Hour
			case i%3 == 1: // targeted by a rule
				rules := [][]flagRuleRow{
					{{ID: 1, Name: "Beta tenants", Rule: ruleJSON("all", cond("tag", "is", "beta")), Serve: flagServe{Variation: "on"}}},
					{{ID: 1, Name: "Swedish and Danish tenants", Rule: ruleJSON("all", cond("country", "anyOf", "DK", "SE")), Serve: flagServe{Variation: "on"}}},
					{{ID: 1, Name: "Big accounts", Rule: ruleJSON("all", cond("seats", "gte", "50")), Serve: flagServe{Variation: "on"}}},
					{{ID: 1, Name: "Recent signups", Rule: ruleJSON("all", cond("createdOn", "inLastDays", "30")), Serve: flagServe{Variation: "on"}}},
				}
				rs := rules[rng.IntN(len(rules))]
				f.prod = flagEnv{Enabled: i%2 == 0, OffVariation: "off", Fallthrough: offServe, Rules: rs}
				f.stage = flagEnv{Enabled: true, OffVariation: "off", Fallthrough: rolloutOf(5), Rules: rs}
				f.prodAge, f.stageAge = time.Duration(1+rng.IntN(90))*24*time.Hour, time.Duration(rng.IntN(20))*24*time.Hour
			default:
				f.prod, f.stage = off, off
				f.prodAge, f.stageAge = time.Duration(1+rng.IntN(200))*24*time.Hour, time.Duration(1+rng.IntN(200))*24*time.Hour
			}
			f.archived = i%9 == 2 && !f.prod.Enabled && !f.stage.Enabled
			flags = append(flags, f)
		}
		ids := map[string]int64{}
		for fi, f := range flags {
			owner := staff[rng.IntN(len(staff))]
			vars, _ := json.Marshal(onOffVariations())
			var archived any
			if f.archived {
				archived = stamp(today.Add(-5 * 24 * time.Hour))
			}
			created := f.prodAge + time.Duration(30+rng.IntN(200))*24*time.Hour
			salt := "salt-" + f.key
			res, err := tx.Exec(`INSERT INTO flags(key,name,description,audience,kind,variations,tags,owner_id,salt,archived_at,created_at) VALUES(?,?,?,?,'boolean',?,?,?,?,?,?)`,
				f.key, f.name, f.desc, f.audience, string(vars), storedTags(f.tags), owner.id, salt, archived, stamp(today.Add(-created)))
			if err != nil {
				return err
			}
			id, _ := res.LastInsertId()
			ids[f.key] = id
			n := 1 + rng.IntN(versionsPer*2-1)
			if fi == 0 {
				n = 6
			}
			for _, e := range []struct {
				name string
				env  flagEnv
				age  time.Duration
			}{{"production", f.prod, f.prodAge}, {"staging", f.stage, f.stageAge}} {
				fall, _ := json.Marshal(e.env.Fallthrough)
				rules, _ := json.Marshal(e.env.Rules)
				last := today.Add(-e.age)
				if _, err := tx.Exec(`INSERT INTO flag_envs(flag_id,env,enabled,off_variation,fallthrough,rules,snapshot_hash,updated_at,version) VALUES(?,?,?,?,?,?,?,?,?)`,
					id, e.name, boolInt(e.env.Enabled), e.env.OffVariation, string(fall), string(rules), e.env.snapshotHash(), stamp(last), n); err != nil {
					return err
				}
				// the versions follow each other, some days apart, and end with the last change
				times := make([]time.Time, n+1)
				for k := 1; k <= n; k++ {
					days := time.Duration(1+rng.IntN(9)) * 24 * time.Hour
					for j := 1; j < k; j++ {
						times[j] = times[j].Add(-days)
					}
					times[k] = last
				}
				// the flag was made before its first version, and archived after its last
				if _, err := tx.Exec(`UPDATE flags SET created_at=MIN(created_at,?), archived_at=MAX(archived_at,?) WHERE id=?`, stamp(times[1]), stamp(last), id); err != nil {
					return err
				}
				for k := 1; k <= n; k++ {
					snap := e.env
					if k < n && snap.Fallthrough.Variation == "" {
						snap.Fallthrough = rolloutOf(max(1, e.env.servedPercent("on")*k/n))
					}
					if k == 1 && n > 1 {
						snap.Enabled = false
					}
					raw, _ := json.Marshal(snap)
					who := staff[(fi+k)%len(staff)]
					at := times[k]
					comment := []string{"Initial setup", "Raise the rollout", "Fix the rule", "Ship to more tenants", "Turn off while we investigate"}[(fi+k)%5]
					if _, err := tx.Exec(`INSERT INTO flag_versions(flag_id,env,n,at,user_id,user_name,comment,snapshot) VALUES(?,?,?,?,?,?,?,?)`,
						id, e.name, k, stamp(at), who.id, who.name, comment, string(raw)); err != nil {
						return err
					}
					action, verb := "flag.update", "changed targeting of"
					if k == 1 {
						action, verb = "flag.create", "created"
					}
					if err := insertAudit(tx, at, auditRow{UserID: who.id, UserName: who.name, Action: action, Entity: "flag", EntityID: id, ActorKind: "staff",
						Summary: who.name + " " + verb + " the flag " + f.key + " in " + e.name, Detail: `{"env":"` + e.name + `","version":` + itoa(int64(k)) + `}`}, "203.0.113.9", "seed", ""); err != nil {
						return err
					}
				}
			}
		}
		// plans.features: the customer flags each plan includes
		for _, p := range planOrder {
			var keys []string
			for _, cf := range customerFlags[:customers] {
				if oneOf(p, plansFrom(cf.minPlan)) {
					keys = append(keys, cf.key)
				}
			}
			raw, _ := json.Marshal(append([]string{}, keys...))
			if _, err := tx.Exec(`UPDATE plans SET features=? WHERE key=?`, string(raw), p); err != nil {
				return err
			}
		}
		// overrides: a few pilot tenants pinned to a variation
		seen := map[[2]int64]bool{}
		keys := make([]string, 0, len(ids))
		for _, f := range flags {
			keys = append(keys, f.key)
		}
		at, err := tx.Prepare(`UPDATE flag_overrides SET at=MAX(at,(SELECT created_at FROM flags WHERE id=flag_id),(SELECT created_at FROM tenants WHERE id=tenant_id)) WHERE flag_id=? AND tenant_id=?`)
		if err != nil {
			return err
		}
		defer at.Close()
		for i := 0; i < overrides*3 && len(seen) < overrides; i++ {
			fid, tid := ids[keys[1+rng.IntN(len(keys)-1)]], tenantIDs[rng.IntN(len(tenantIDs))]
			if seen[[2]int64{fid, tid}] {
				continue
			}
			seen[[2]int64{fid, tid}] = true
			who := staff[rng.IntN(len(staff))]
			if _, err := tx.Exec(`INSERT INTO flag_overrides(flag_id,env,tenant_id,variation,note,by_name,at) VALUES(?,?,?,?,?,?,?)`,
				fid, "production", tid, []string{"on", "off"}[rng.IntN(2)], []string{"Pilot customer", "Support request 4812", "Asked for early access", "Keeps hitting a bug"}[rng.IntN(4)],
				who.name, stamp(today.Add(-time.Duration(1+rng.IntN(120))*24*time.Hour))); err != nil {
				return err
			}
			// pinned after both the flag and the organisation were there
			if _, err := at.Exec(fid, tid); err != nil {
				return err
			}
		}
		return nil
	})
}

// titleOf turns a flag key into a name: "fast-billing-run" becomes "Fast billing run".
func titleOf(key string) string {
	out := []byte(key)
	for i, b := range out {
		if b == '-' {
			out[i] = ' '
		}
	}
	if len(out) > 0 && out[0] >= 'a' && out[0] <= 'z' {
		out[0] -= 32
	}
	return string(out)
}
