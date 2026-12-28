package main

import (
	"database/sql"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Per-tenant exceptions to a flag environment (S15): the overrides list, put, delete and the bulk
// put, plus the staff view that evaluates every flag for one tenant. An override beats the rules
// (reason `override`) but not the master switch.

type overrideItem struct {
	TenantID int64  `json:"tenantId"`
	Tenant   string `json:"tenant"`
	Slug     string `json:"slug"`
	Plan     string `json:"plan"`
	Variant  string `json:"variation"`
	Name     string `json:"variationName"`
	Note     string `json:"note"`
	By       string `json:"by"`
	At       *int64 `json:"at"`
}

func (f *flagRow) variationName(key string) string {
	for _, v := range f.Variations {
		if v.Key == key {
			return v.Name
		}
	}
	return key
}

func (c *Ctx) overrideRows(f *flagRow, env string, tenant int64) ([]overrideItem, error) {
	rows, err := c.DB.Query(`SELECT o.tenant_id,t.name,t.slug,t.plan_key,o.variation,o.note,o.by_name,o.at FROM flag_overrides o JOIN tenants t ON t.id=o.tenant_id
		WHERE o.flag_id=? AND o.env=? AND (?=0 OR o.tenant_id=?) ORDER BY t.name,t.id LIMIT 1000`, f.ID, env, tenant, tenant)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []overrideItem{}
	for rows.Next() {
		var it overrideItem
		var at string
		if err := rows.Scan(&it.TenantID, &it.Tenant, &it.Slug, &it.Plan, &it.Variant, &it.Note, &it.By, &at); err != nil {
			return nil, err
		}
		it.At, it.Name = moment(at), f.variationName(it.Variant)
		items = append(items, it)
	}
	return items, rows.Err()
}

// listOverrides: GET /api/flags/{key}/environments/{env}/overrides (flag.read).
func listOverrides(c *Ctx) (any, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, err
	}
	items, err := c.overrideRows(f, env, 0)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items}, nil
}

type overrideIn struct {
	Variation string `json:"variation"`
	Note      string `json:"note"`
	Comment   string `json:"comment"`
}

// check validates the variation and the note; the note comes back trimmed.
func (in overrideIn) check(f *flagRow, v fieldSink) string {
	known := false
	for _, x := range f.Variations {
		known = known || x.Key == in.Variation
	}
	if !known {
		v.Add("variation", "Choose a variation of this flag.", "Velg en variant av dette flagget.")
	}
	note := strings.TrimSpace(in.Note)
	if utf8.RuneCountInString(note) > 200 {
		v.Add("note", "At most 200 characters.", "Høyst 200 tegn.")
	}
	return note
}

// setOverride pins one tenant. It answers false, and writes nothing, when the tenant is pinned so already.
func (c *Ctx) setOverride(f *flagRow, env string, tenant int64, variation, note string) (bool, error) {
	var same int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM flag_overrides WHERE flag_id=? AND env=? AND tenant_id=? AND variation=? AND note=?`, f.ID, env, tenant, variation, note).Scan(&same); err != nil || same > 0 {
		return false, err
	}
	_, err := c.DB.Exec(`INSERT INTO flag_overrides(flag_id,env,tenant_id,variation,note,by_name,at) VALUES(?,?,?,?,?,?,?)
		ON CONFLICT(flag_id,env,tenant_id) DO UPDATE SET variation=excluded.variation,note=excluded.note,by_name=excluded.by_name,at=excluded.at`,
		f.ID, env, tenant, variation, note, c.User.Name, stamp(c.Now()))
	return err == nil, err
}

func (c *Ctx) tenantNamed(id int64) (string, error) {
	var name string
	err := c.DB.QueryRow(`SELECT name FROM tenants WHERE id=?`, id).Scan(&name)
	if err == sql.ErrNoRows {
		return "", c.Invalid("tenant", "This tenant does not exist.", "Denne kunden finnes ikke.")
	}
	return name, err
}

func (c *Ctx) overrideTenant() (int64, error) {
	id, err := strconv.ParseInt(c.R.PathValue("tid"), 10, 64)
	if err != nil {
		return 0, c.NotFound()
	}
	return id, nil
}

// putOverride: PUT .../overrides/{tid} (as the environment): pins one tenant to a variation.
func putOverride(c *Ctx) (any, error) {
	f, env, err := c.envWrite()
	if err != nil {
		return nil, err
	}
	id, err := c.overrideTenant()
	if err != nil {
		return nil, err
	}
	var in overrideIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	note := in.check(f, v)
	if err := v.Err(); err != nil {
		return nil, err
	}
	name, err := c.tenantNamed(id)
	if err != nil {
		return nil, err
	}
	did, err := c.setOverride(f, env, id, in.Variation, note)
	if err != nil {
		return nil, err
	}
	if !did {
		c.NoAudit()
	} else if err := c.audit("flag.override", "flag", f.ID, c.User.Name+" pinned "+name+" to "+in.Variation+" on "+f.Key+" in "+env,
		map[string]any{"key": f.Key, "env": env, "tenant": id, "variation": in.Variation, "note": note}); err != nil {
		return nil, err
	}
	items, err := c.overrideRows(f, env, id)
	if err != nil || len(items) == 0 {
		return nil, err
	}
	return items[0], nil
}

// deleteOverride: DELETE .../overrides/{tid} (as the environment).
func deleteOverride(c *Ctx) (any, error) {
	f, env, err := c.envWrite()
	if err != nil {
		return nil, err
	}
	id, err := c.overrideTenant()
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`DELETE FROM flag_overrides WHERE flag_id=? AND env=? AND tenant_id=?`, f.ID, env, id)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return c.asItIs(map[string]any{"ok": true}, nil)
	}
	name, _ := c.tenantNamed(id)
	if err := c.audit("flag.override.remove", "flag", f.ID, c.User.Name+" removed the override of "+name+" on "+f.Key+" in "+env,
		map[string]any{"key": f.Key, "env": env, "tenant": id}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

// bulkOverrides: POST .../overrides/bulk (as the environment). The target is a list of tenants
// (ids, or the tenants list's query); production needs a comment. Answers one result per tenant.
func bulkOverrides(c *Ctx) (any, error) {
	f, env, err := c.envWrite()
	if err != nil {
		return nil, err
	}
	var in struct {
		bulkBody
		overrideIn
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	note := in.overrideIn.check(f, v)
	comment := checkComment(env, in.Comment, v)
	if err := v.Err(); err != nil {
		return nil, err
	}
	ids, err := bulkTarget(c, in.bulkBody, tenantList, 500)
	if err != nil {
		return nil, err
	}
	results := []map[string]any{}
	changed := 0
	for _, id := range ids {
		if _, err := c.tenantNamed(id); err != nil {
			results = append(results, map[string]any{"id": id, "ok": false, "code": "notFound"})
			continue
		}
		did, err := c.setOverride(f, env, id, in.Variation, note)
		if err != nil {
			return nil, err
		}
		if did {
			changed++
		}
		results = append(results, map[string]any{"id": id, "ok": true, "changed": did})
	}
	if changed == 0 {
		c.NoAudit()
	} else if err := c.audit("flag.override.bulk", "flag", f.ID, c.User.Name+" pinned "+strconv.Itoa(changed)+" tenants to "+in.Variation+" on "+f.Key+" in "+env,
		map[string]any{"key": f.Key, "env": env, "variation": in.Variation, "note": note, "comment": comment, "ids": ids, "changed": changed}); err != nil {
		return nil, err
	}
	return map[string]any{"results": results, "changed": changed}, nil
}

// evaluateAll: GET /api/flags/evaluate-all?tenant=&env= (flag.read): every flag that is not
// archived, evaluated for one tenant, with the reason (the staff Features view).
func evaluateAll(c *Ctx) (any, error) {
	env := c.Param("env")
	if env == "" {
		env = "production"
	}
	if !oneOf(env, flagEnvNames) {
		return nil, c.Invalid("env", "Choose production or staging.", "Velg produksjon eller staging.")
	}
	id, perr := strconv.ParseInt(c.Param("tenant"), 10, 64)
	if perr != nil {
		return nil, c.Invalid("tenant", "Choose a tenant.", "Velg en kunde.")
	}
	var name, slug, plan string
	if err := c.DB.QueryRow(`SELECT name,slug,plan_key FROM tenants WHERE id=?`, id).Scan(&name, &slug, &plan); err == sql.ErrNoRows {
		return nil, c.Invalid("tenant", "This tenant does not exist.", "Denne kunden finnes ikke.")
	} else if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT ` + flagColumns + ` FROM ` + flagFrom + ` WHERE f.archived_at IS NULL ORDER BY f.audience DESC, f.key`)
	if err != nil {
		return nil, err
	}
	var flags []*flagRow
	for rows.Next() {
		f, err := scanFlag(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		flags = append(flags, f)
	}
	rows.Close()
	items := []map[string]any{}
	for _, f := range flags {
		e, _, _, err := loadEnv(c.DB, f.ID, env)
		if err != nil {
			return nil, err
		}
		compiled, err := compileRules(e, c.Now())
		if err != nil {
			return nil, err
		}
		var override, note sql.NullString
		if err := c.DB.QueryRow(`SELECT variation,note FROM flag_overrides WHERE flag_id=? AND env=? AND tenant_id=?`, f.ID, env, id).Scan(&override, &note); err != nil && err != sql.ErrNoRows {
			return nil, err
		}
		ev, err := evaluate(f, e, slug, override.String, compiled.forTenant(c.DB, id))
		if err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"key": f.Key, "name": f.Name, "audience": f.Audience, "variations": f.Variations, "evaluation": ev,
			"hasOverride": override.Valid, "overrideNote": note.String})
	}
	return map[string]any{"tenant": map[string]any{"id": id, "name": name, "slug": slug, "plan": plan}, "env": env, "items": items}, nil
}
