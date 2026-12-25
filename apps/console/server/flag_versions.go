package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
)

// The history of a flag environment (S15): every save wrote a flag_versions row whose n is the
// environment's version; a revert makes a new version equal to an old one. And the member's
// Features view: only customer flags, production, no reason and no bucket.

type versionItem struct {
	N        int64           `json:"n"`
	At       *int64          `json:"at"`
	By       string          `json:"by"`
	Comment  string          `json:"comment"`
	Snapshot json.RawMessage `json:"snapshot"`
	Current  bool            `json:"current"`
}

// listVersions: GET .../versions (flag.read), newest first.
func listVersions(c *Ctx) (any, error) {
	f, env, err := c.envFlag()
	if err != nil {
		return nil, err
	}
	_, current, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT n,at,user_name,comment,snapshot FROM flag_versions WHERE flag_id=? AND env=? ORDER BY n DESC LIMIT 200`, f.ID, env)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []versionItem{}
	for rows.Next() {
		var it versionItem
		var at, snap string
		if err := rows.Scan(&it.N, &at, &it.By, &it.Comment, &snap); err != nil {
			return nil, err
		}
		it.At, it.Snapshot, it.Current = moment(at), json.RawMessage(snap), it.N == current
		items = append(items, it)
	}
	return map[string]any{"items": items, "version": current}, rows.Err()
}

// revertVersion: POST .../versions/{n}/revert (as the environment): the body carries the version the
// editor saw and a comment; the new version holds the snapshot of n.
func revertVersion(c *Ctx) (any, error) {
	f, env, err := c.envWrite()
	if err != nil {
		return nil, err
	}
	n, perr := strconv.ParseInt(c.R.PathValue("n"), 10, 64)
	if perr != nil {
		return nil, c.NotFound()
	}
	var in struct {
		Version int64  `json:"version"`
		Comment string `json:"comment"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var snap string
	err = c.DB.QueryRow(`SELECT snapshot FROM flag_versions WHERE flag_id=? AND env=? AND n=?`, f.ID, env, n).Scan(&snap)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	var e flagEnv
	if err := json.Unmarshal([]byte(snap), &e); err != nil {
		return nil, err
	}
	if e.Rules == nil {
		e.Rules = []flagRuleRow{}
	}
	_, version, _, err := loadEnv(c.DB, f.ID, env)
	if err != nil {
		return nil, err
	}
	if in.Version != version {
		return nil, c.envConflict(f, env)
	}
	v := c.Fields()
	comment := checkComment(env, in.Comment, v)
	known := map[string]bool{}
	for _, x := range f.Variations {
		known[x.Key] = true
	}
	if !known[e.OffVariation] {
		v.Add("n", "This version names a variation that no longer exists.", "Denne versjonen nevner en variant som ikke finnes lenger.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if stored, _, _, err := loadEnv(c.DB, f.ID, env); err != nil {
		return nil, err
	} else if err := c.rolloutOwns(f.ID, env, stored.Fallthrough, e.Fallthrough); err != nil {
		return nil, err
	}
	if comment == "" {
		comment = "Reverted to version " + strconv.FormatInt(n, 10)
	}
	return c.storeEnv(f, env, e, version, comment, "flag.revert", c.User.Name+" reverted "+f.Key+" in "+env+" to version "+strconv.FormatInt(n, 10))
}

// listFeatures: GET /api/tenants/{tenant}/features (entitlement.read). Customer flags, production
// evaluation only: whether the plan includes it and, if not, the cheapest plan that does.
func listFeatures(c *Ctx) (any, error) {
	id := c.Tenant()
	var slug string
	if err := c.DB.QueryRow(`SELECT slug FROM tenants WHERE id=?`, id).Scan(&slug); err != nil {
		return nil, err
	}
	// the cheapest plan that lists each flag
	cheapest := map[string]string{}
	prows, err := c.DB.Query(`SELECT name,features FROM plans WHERE archived_at IS NULL ORDER BY rank`)
	if err != nil {
		return nil, err
	}
	for prows.Next() {
		var name, features string
		if err := prows.Scan(&name, &features); err != nil {
			prows.Close()
			return nil, err
		}
		var keys []string
		_ = json.Unmarshal([]byte(features), &keys)
		for _, k := range keys {
			if cheapest[k] == "" {
				cheapest[k] = name
			}
		}
	}
	prows.Close()
	rows, err := c.DB.Query(`SELECT ` + flagColumns + ` FROM ` + flagFrom + ` WHERE f.archived_at IS NULL AND f.audience='customer' ORDER BY f.name`)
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
		included, err := c.featureOn(f, slug)
		if err != nil {
			return nil, err
		}
		if !included && f.Key == ssoFeature {
			// a connection from before a change of plan keeps working, so the page may not say otherwise
			s, err := loadSso(c.DB, id)
			if err != nil {
				return nil, err
			}
			included = s.Status != "none"
		}
		it := map[string]any{"key": f.Key, "name": f.Name, "included": included}
		if !included {
			it["availableOn"] = cheapest[f.Key]
		}
		items = append(items, it)
	}
	return map[string]any{"items": items}, nil
}

// featureOn says whether a customer flag is on for the request's organisation in production: by its
// plan, a rule or an override.
func (c *Ctx) featureOn(f *flagRow, slug string) (bool, error) {
	e, _, _, err := loadEnv(c.DB, f.ID, "production")
	if err != nil {
		return false, err
	}
	compiled, err := compileRules(e, c.Now())
	if err != nil {
		return false, err
	}
	var override sql.NullString
	if err := c.DB.QueryRow(`SELECT variation FROM flag_overrides WHERE flag_id=? AND env='production' AND tenant_id=?`, f.ID, c.Tenant()).Scan(&override); err != nil && err != sql.ErrNoRows {
		return false, err
	}
	ev, err := evaluate(f, e, slug, override.String, compiled.forTenant(c.DB, c.Tenant()))
	if err != nil {
		return false, err
	}
	return ev.Variation != e.OffVariation, nil
}
