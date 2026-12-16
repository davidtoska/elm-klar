package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
)

// The read side of one flag environment: the environment itself, how many tenants a rule matches,
// the evaluation for one tenant (with its reason) and the exposure over all tenants.

// ruleProblem is a 422 on the field of a rejected rule.
func (c *Ctx) ruleProblem(field string, err error) error {
	if re, ok := err.(*ruleError); ok {
		return c.Invalid(field, re.en, re.nb)
	}
	return err
}

func (c *Ctx) envFlag() (*flagRow, string, error) {
	env := c.R.PathValue("env")
	if !oneOf(env, flagEnvNames) {
		return nil, "", c.NotFound()
	}
	f, err := c.loadFlag(c.R.PathValue("key"))
	return f, env, err
}

// getFlagEnv: GET /api/flags/{key}/environments/{env} (flag.read).
func getFlagEnv(c *Ctx) (any, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, err
	}
	return c.envAnswer(f, env)
}

// flagMatchCount: POST /api/flags/match-count (flag.read), a query: how many tenants a rule matches.
func flagMatchCount(c *Ctx) (any, error) {
	var in struct {
		Rule json.RawMessage `json:"rule"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	sqlText, args, err := translateRule(in.Rule, c.Now())
	if err != nil {
		return nil, c.ruleProblem("rule", err)
	}
	var out struct {
		Count int `json:"count"`
		Total int `json:"total"`
	}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants WHERE `+sqlText, args...).Scan(&out.Count); err != nil {
		return nil, err
	}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants`).Scan(&out.Total); err != nil {
		return nil, err
	}
	return out, nil
}

func (c *Ctx) overridesOf(flagID int64, env string) (map[int64]string, error) {
	rows, err := c.DB.Query(`SELECT tenant_id,variation FROM flag_overrides WHERE flag_id=? AND env=?`, flagID, env)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]string{}
	for rows.Next() {
		var id int64
		var v string
		if err := rows.Scan(&id, &v); err != nil {
			return nil, err
		}
		out[id] = v
	}
	return out, rows.Err()
}

// flagEvaluate: GET /api/flags/{key}/environments/{env}/evaluate?tenant= (flag.read): the variation
// one tenant gets, why, and where it fell in the bucket.
func flagEvaluate(c *Ctx) (any, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, err
	}
	id, perr := strconv.ParseInt(c.Param("tenant"), 10, 64)
	if perr != nil {
		return nil, c.Invalid("tenant", "Choose a tenant.", "Velg en kunde.")
	}
	var name, slug, plan, country string
	err = c.DB.QueryRow(`SELECT name,slug,plan_key,country FROM tenants WHERE id=?`, id).Scan(&name, &slug, &plan, &country)
	if err == sql.ErrNoRows {
		return nil, c.Invalid("tenant", "This tenant does not exist.", "Denne kunden finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	e, version, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	compiled, err := compileRules(e, c.Now())
	if err != nil {
		return nil, err
	}
	var override sql.NullString
	if err := c.DB.QueryRow(`SELECT variation FROM flag_overrides WHERE flag_id=? AND env=? AND tenant_id=?`, f.ID, env, id).Scan(&override); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	ev, err := evaluate(f, e, slug, override.String, compiled.forTenant(c.DB, id))
	if err != nil {
		return nil, err
	}
	return map[string]any{"flag": f.Key, "env": env, "version": version, "tenant": map[string]any{"id": id, "name": name, "slug": slug, "plan": plan, "country": country},
		"evaluation": ev}, nil
}

// flagExposure: GET /api/flags/{key}/environments/{env}/exposure (flag.read): how many tenants get
// each variation under the stored environment.
func flagExposure(c *Ctx) (any, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, err
	}
	e, _, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	overrides, err := c.overridesOf(f.ID, env)
	if err != nil {
		return nil, err
	}
	rows, reasons, total, err := exposure(c.DB, f, e, overrides, c.Now())
	if err != nil {
		return nil, err
	}
	return map[string]any{"total": total, "variations": rows, "reasons": reasons}, nil
}

// tenantOptions: GET /api/tenants/options?q= (tenant.read): at most 25 tenants for a picker.
func tenantOptions(c *Ctx) (any, error) {
	q := c.Param("q")
	rows, err := c.DB.Query(`SELECT id,name,slug,plan_key FROM tenants WHERE (?='' OR name LIKE ? ESCAPE '\' OR slug LIKE ? ESCAPE '\') ORDER BY name,id LIMIT 25`,
		q, likePrefix(q), likePrefix(q))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var name, slug, plan string
		if err := rows.Scan(&id, &name, &slug, &plan); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"id": id, "name": name, "slug": slug, "plan": plan})
	}
	return map[string]any{"items": items}, rows.Err()
}
