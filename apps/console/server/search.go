package main

import (
	"database/sql"
	"fmt"
	"strings"
	"unicode/utf8"
)

// searchHit is one result of GET /api/search. kind is tenant or member; exact marks a hit of an
// exact resolver (slug, organisation number, email), which the palette puts first and opens with
// one Enter.
type searchHit struct {
	Kind        string `json:"kind"`
	ID          int64  `json:"id"`
	TenantID    int64  `json:"tenantId"`
	Label       string `json:"label"`
	Description string `json:"description"`
	Exact       bool   `json:"exact"`
}

const searchPerKind = 8

// likePrefix is the escaped LIKE pattern for "starts with text".
func likePrefix(text string) string {
	return strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(text) + "%"
}

func digitsOnly(text string) string {
	var b strings.Builder
	for _, r := range text {
		if r >= '0' && r <= '9' {
			b.WriteRune(r)
		} else if r != ' ' && r != '.' {
			return ""
		}
	}
	return b.String()
}

// searchScope says which tenants and members the caller may read: all (staff with tenant.read),
// one tenant (a member), or nothing.
func (c *Ctx) searchScope() (tenants bool, members bool, only int64) {
	if c.User.Kind == "staff" {
		ok := c.User.perms["tenant.read"]
		return ok, ok, 0
	}
	return c.User.perms["org.read"], c.User.perms["member.read"], c.User.TenantID
}

// search: GET /api/search?q=. Two characters at least (shorter answers an empty list). Exact
// resolvers first, then at most eight per kind by prefix; only what the caller may read.
func search(c *Ctx) (any, error) {
	q := c.Param("q")
	hits := []searchHit{}
	if utf8.RuneCountInString(q) < 2 {
		return map[string]any{"items": hits}, nil
	}
	seen := map[string]bool{}
	add := func(h searchHit) {
		key := fmt.Sprintf("%s/%d", h.Kind, h.ID)
		if !seen[key] {
			seen[key] = true
			hits = append(hits, h)
		}
	}
	tenants, members, only := c.searchScope()
	tenantCond, tenantArgs := "", []any{}
	if only != 0 {
		tenantCond, tenantArgs = " AND t.id=?", []any{only}
	}
	memberCond, memberArgs := "", []any{}
	if only != 0 {
		memberCond, memberArgs = " AND u.tenant_id=?", []any{only}
	}
	scanTenants := func(rows *sql.Rows, exact bool) error {
		defer rows.Close()
		for rows.Next() {
			var h searchHit
			var slug, org string
			h.Kind, h.Exact = "tenant", exact
			if err := rows.Scan(&h.ID, &h.Label, &slug, &org); err != nil {
				return err
			}
			h.TenantID = h.ID
			h.Description = slug
			if org != "" {
				h.Description += ", " + org
			}
			add(h)
		}
		return rows.Err()
	}
	scanMembers := func(rows *sql.Rows, exact bool) error {
		defer rows.Close()
		for rows.Next() {
			var h searchHit
			var email, tenant string
			h.Kind, h.Exact = "member", exact
			if err := rows.Scan(&h.ID, &h.TenantID, &h.Label, &email, &tenant); err != nil {
				return err
			}
			h.Description = email + ", " + tenant
			add(h)
		}
		return rows.Err()
	}
	const tenantCols = `SELECT t.id,t.name,t.slug,t.org_number FROM tenants t WHERE `
	const memberCols = `SELECT u.id,u.tenant_id,u.name,u.email,t.name FROM users u JOIN tenants t ON t.id=u.tenant_id WHERE u.kind='member' AND `
	if tenants {
		rows, err := c.DB.Query(tenantCols+`(lower(t.slug)=lower(?) OR (?<>'' AND t.org_number=?))`+tenantCond+` ORDER BY t.id LIMIT 3`,
			append([]any{q, digitsOnly(q), digitsOnly(q)}, tenantArgs...)...)
		if err != nil {
			return nil, err
		}
		if err := scanTenants(rows, true); err != nil {
			return nil, err
		}
	}
	if members {
		rows, err := c.DB.Query(memberCols+`lower(u.email)=lower(?)`+memberCond+` ORDER BY u.id LIMIT 3`, append([]any{q}, memberArgs...)...)
		if err != nil {
			return nil, err
		}
		if err := scanMembers(rows, true); err != nil {
			return nil, err
		}
	}
	pattern := likePrefix(q)
	if tenants {
		rows, err := c.DB.Query(tenantCols+`(t.name LIKE ? ESCAPE '\' OR t.slug LIKE ? ESCAPE '\')`+tenantCond+` ORDER BY t.name LIMIT ?`,
			append(append([]any{pattern, pattern}, tenantArgs...), searchPerKind)...)
		if err != nil {
			return nil, err
		}
		if err := scanTenants(rows, false); err != nil {
			return nil, err
		}
	}
	if members {
		rows, err := c.DB.Query(memberCols+`(u.name LIKE ? ESCAPE '\' OR u.email LIKE ? ESCAPE '\')`+memberCond+` ORDER BY u.name LIMIT ?`,
			append(append([]any{pattern, pattern}, memberArgs...), searchPerKind)...)
		if err != nil {
			return nil, err
		}
		if err := scanMembers(rows, false); err != nil {
			return nil, err
		}
	}
	// exact hits first, then tenants before members
	out := make([]searchHit, 0, len(hits))
	for _, pass := range []func(searchHit) bool{
		func(h searchHit) bool { return h.Exact },
		func(h searchHit) bool { return !h.Exact && h.Kind == "tenant" },
		func(h searchHit) bool { return !h.Exact && h.Kind == "member" },
	} {
		for _, h := range hits {
			if pass(h) {
				out = append(out, h)
			}
		}
	}
	return map[string]any{"items": out}, nil
}
