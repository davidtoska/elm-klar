package main

import (
	"net/url"
	"strings"
)

// bulkBody is the target every bulk route takes (section 6): either ids, or the list's query
// (`matching`, its parameters as in the address) with the unticked rows in `except`. That is
// what ServerList.target gives.
type bulkBody struct {
	Ids      []int64           `json:"ids"`
	Matching map[string]string `json:"matching"`
	Except   []int64           `json:"except"`
}

// bulkTarget turns a target into ids. list builds the route's list from a Ctx, so a matching
// target selects exactly the rows the list shows; limit is the route's cap.
func bulkTarget(c *Ctx, b bulkBody, list func(*Ctx) *listSpec, limit int) ([]int64, error) {
	tooMany := func() error {
		return fail(422, "validation", c.say("Too many rows for one bulk action.", "For mange rader for én massehandling.")).(*Problem).
			withField("target", c.say("Choose at most 500 rows.", "Velg høyst 500 rader."))
	}
	if b.Matching == nil {
		if len(b.Ids) == 0 {
			return nil, fail(422, "validation", c.say("Choose at least one row.", "Velg minst én rad.")).(*Problem).withField("target", c.say("Nothing chosen.", "Ingenting valgt."))
		}
		if len(b.Ids) > limit {
			return nil, tooMany()
		}
		return b.Ids, nil
	}
	if len(b.Except) > 500 {
		return nil, tooMany()
	}
	q := url.Values{}
	for k, v := range b.Matching {
		if k != "page" && k != "pageSize" && k != "sort" && k != "dir" {
			q.Set(k, v)
		}
	}
	r := c.r.Clone(c.r.Context())
	r.URL.RawQuery = q.Encode()
	cc := *c
	cc.r = r
	l := list(&cc)
	if err := l.errs.err(); err != nil {
		return nil, err
	}
	if len(b.Except) > 0 {
		marks := strings.TrimSuffix(strings.Repeat("?,", len(b.Except)), ",")
		args := make([]any, len(b.Except))
		for i, id := range b.Except {
			args[i] = id
		}
		l.and(l.pk+" NOT IN ("+marks+")", args...)
	}
	rows, err := c.db.Query("SELECT "+l.pk+" FROM "+l.from+l.clause()+" ORDER BY "+l.pk, l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	ids := []int64{}
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(ids) > limit {
		return nil, tooMany()
	}
	return ids, nil
}

// bulkTenants: POST /api/tenants/bulk (tenant.update). Adds or removes one tag on every
// target row; answers one result per id.
func bulkTenants(c *Ctx) (any, error) {
	var in struct {
		bulkBody
		Action string `json:"action"`
		Tag    string `json:"tag"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	if in.Action != "addTag" && in.Action != "removeTag" {
		v.add("action", c.say("Unknown action.", "Ukjent handling."))
	}
	if !tagPattern.MatchString(in.Tag) {
		v.add("tag", c.say("Tags use a-z, 0-9 and dashes.", "Merker bruker a-z, 0-9 og bindestrek."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	ids, err := bulkTarget(c, in.bulkBody, tenantList, 500)
	if err != nil {
		return nil, err
	}
	results := []map[string]any{}
	changed := 0
	for _, id := range ids {
		var tags string
		if err := c.db.QueryRow(`SELECT tags FROM tenants WHERE id=?`, id).Scan(&tags); err != nil {
			results = append(results, map[string]any{"id": id, "ok": false, "code": "notFound"})
			continue
		}
		list := tagList(tags)
		has := oneOf(in.Tag, list)
		next := list
		switch {
		case in.Action == "addTag" && !has && len(list) >= 12:
			results = append(results, map[string]any{"id": id, "ok": false, "code": "tooManyTags"})
			continue
		case in.Action == "addTag" && !has:
			next = append(list, in.Tag)
		case in.Action == "removeTag" && has:
			next = []string{}
			for _, t := range list {
				if t != in.Tag {
					next = append(next, t)
				}
			}
		default:
			results = append(results, map[string]any{"id": id, "ok": true, "changed": false})
			continue
		}
		if _, err := c.db.Exec(`UPDATE tenants SET tags=?, version=version+1 WHERE id=?`, storedTags(next), id); err != nil {
			return nil, err
		}
		changed++
		results = append(results, map[string]any{"id": id, "ok": true, "changed": true})
	}
	if err := c.audit("tenant.bulk."+in.Action, "tenant", 0, c.user.Name+": "+in.Action+" "+in.Tag,
		map[string]any{"tag": in.Tag, "ids": ids, "changed": changed}); err != nil {
		return nil, err
	}
	return map[string]any{"results": results, "changed": changed, "total": len(ids)}, nil
}
