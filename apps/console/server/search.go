package main

import (
	"database/sql"
	"fmt"
	"strings"
	"unicode"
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

// searchPerKind is how many hits of a kind the answer holds at most. Every query asks for one more, so
// the answer can say that there are more ("more").
const searchPerKind = 8

func searchCap(kind string) int {
	switch kind {
	case "apiKey", "delivery", "tenantDelivery":
		return 3
	case "webhookEndpoint":
		return 5
	}
	return searchPerKind
}

// likePrefix is the escaped LIKE pattern for "starts with text".
func likePrefix(text string) string {
	return strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(text) + "%"
}

// wordStarts is the condition that a word in the column starts with the text ("hansen" finds Ola Hansen), and its
// arguments. LIKE folds the case of A to Z only, so a word is also tried with a capital: "øst" finds Østlandet.
func wordStarts(column, text string) (string, []any) {
	patterns := []string{likePrefix(text)}
	r, size := utf8.DecodeRuneInString(text)
	if capital := string(unicode.ToUpper(r)) + strings.ToLower(text[size:]); size > 1 && capital != text {
		patterns = append(patterns, likePrefix(capital))
	}
	conds, args := []string{}, []any{}
	for _, p := range patterns {
		conds = append(conds, column+` LIKE ? ESCAPE '\'`, column+` LIKE ? ESCAPE '\'`)
		args = append(args, p, "% "+p)
	}
	return strings.Join(conds, " OR "), args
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
// resolvers first, then at most eight per kind where a word of the name, or the slug or
// email, starts with the text, names that start with it first; only what the caller may read. `more`
// lists the kinds with more hits than the ones in the answer.
func search(c *Ctx) (any, error) {
	q := c.Param("q")
	hits := []searchHit{}
	if utf8.RuneCountInString(q) < 2 {
		return map[string]any{"items": hits, "more": []string{}}, nil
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
	// An API key is found by its prefix (ck_live_a1b2c3d4), by whoever may read the keys of its organisation.
	if strings.HasPrefix(strings.ToLower(q), "ck_") && (c.User.Kind == "staff" && members || c.User.Kind == "member" && c.User.perms["apikey.read"]) {
		cond, args := "", []any{likePrefix(q), searchCap("apiKey") + 1}
		if only != 0 {
			cond, args = " AND k.tenant_id=?", []any{likePrefix(q), only, searchCap("apiKey") + 1}
		}
		rows, err := c.DB.Query(`SELECT k.id,k.tenant_id,k.name,k.prefix,t.name FROM api_keys k JOIN tenants t ON t.id=k.tenant_id WHERE k.prefix LIKE ? ESCAPE '\'`+cond+` ORDER BY k.prefix LIMIT ?`, args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var h searchHit
			var prefix, tenant string
			h.Kind, h.Exact = "apiKey", len(q) >= 16
			if err := rows.Scan(&h.ID, &h.TenantID, &h.Label, &prefix, &tenant); err != nil {
				_ = rows.Close()
				return nil, err
			}
			h.Description = prefix + ", " + tenant
			add(h)
		}
		_ = rows.Close()
	}
	if err := c.invoiceNumberHits(q, add); err != nil {
		return nil, err
	}
	// A request id (req_ and twelve characters) is an exact hit for whoever may read the keys of its organisation.
	if strings.HasPrefix(strings.ToLower(q), "req_") && len(q) == 16 && (c.User.Kind == "staff" && members || c.User.Kind == "member" && c.User.perms["apikey.read"]) {
		cond, args := "", []any{q}
		if only != 0 {
			cond, args = " AND r.tenant_id=?", []any{q, only}
		}
		var h searchHit
		var path, tenant string
		var status int
		err := c.DB.QueryRow(`SELECT r.id,r.tenant_id,r.public_id,r.path,r.status,t.name FROM api_requests r JOIN tenants t ON t.id=r.tenant_id WHERE r.public_id=?`+cond, args...).
			Scan(&h.ID, &h.TenantID, &h.Label, &path, &status, &tenant)
		if err != nil && err != sql.ErrNoRows {
			return nil, err
		}
		if err == nil {
			h.Kind, h.Exact, h.Description = "apiRequest", true, path+" "+itoa(int64(status))+", "+tenant
			add(h)
		}
	}
	// dlv_ and evt_ ids open a delivery (an event opens its first), and whsec_ with its last four
	// characters finds the endpoint whose signing secret ends so (S17).
	lq := strings.ToLower(q)
	if (c.User.Kind == "staff" && c.User.perms["delivery.read"] || c.User.Kind == "member" && c.User.perms["webhook.read"]) &&
		(strings.HasPrefix(lq, "dlv_") || strings.HasPrefix(lq, "evt_") || strings.HasPrefix(lq, "whsec_") && len(q) >= 10) {
		cond, extra := "", []any{}
		if only != 0 {
			cond, extra = " AND d.tenant_id=?", []any{only}
		}
		if strings.HasPrefix(lq, "dlv_") || strings.HasPrefix(lq, "evt_") {
			col := "d.public_id"
			if strings.HasPrefix(lq, "evt_") {
				col = "e.public_id"
			}
			rows, err := c.DB.Query(`SELECT d.id,d.tenant_id,d.public_id,d.event_type,d.status,t.name FROM deliveries d JOIN events e ON e.id=d.event_id JOIN tenants t ON t.id=d.tenant_id WHERE `+col+` LIKE ? ESCAPE '\'`+cond+` ORDER BY d.id LIMIT 4`,
				append([]any{likePrefix(q)}, extra...)...)
			if err != nil {
				return nil, err
			}
			for rows.Next() {
				var h searchHit
				var typ, status, tenant string
				h.Kind, h.Exact = "delivery", len(q) >= 20
				if only != 0 {
					h.Kind = "tenantDelivery" // a member opens it inside the organisation
				}
				if err := rows.Scan(&h.ID, &h.TenantID, &h.Label, &typ, &status, &tenant); err != nil {
					_ = rows.Close()
					return nil, err
				}
				h.Description = typ + " " + status + ", " + tenant
				add(h)
			}
			_ = rows.Close()
		} else {
			wcond, wargs := "", []any{q[len(q)-4:]}
			if only != 0 {
				wcond, wargs = " AND w.tenant_id=?", []any{q[len(q)-4:], only}
			}
			rows, err := c.DB.Query(`SELECT w.id,w.tenant_id,w.url,w.secret_last4,t.name FROM webhook_endpoints w JOIN tenants t ON t.id=w.tenant_id WHERE w.secret_last4=?`+wcond+` ORDER BY w.id LIMIT 6`, wargs...)
			if err != nil {
				return nil, err
			}
			for rows.Next() {
				var h searchHit
				var rawURL, last4, tenant string
				h.Kind, h.Exact = "webhookEndpoint", true
				if err := rows.Scan(&h.ID, &h.TenantID, &rawURL, &last4, &tenant); err != nil {
					_ = rows.Close()
					return nil, err
				}
				h.Label, h.Description = hostOf(rawURL), "whsec_…"+last4+", "+tenant
				add(h)
			}
			_ = rows.Close()
		}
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
		cond, args := wordStarts("t.name", q)
		rows, err := c.DB.Query(tenantCols+`(`+cond+` OR t.slug LIKE ? ESCAPE '\')`+tenantCond+` ORDER BY t.name LIKE ? ESCAPE '\' DESC,t.name LIMIT ?`,
			append(append(append(args, pattern), tenantArgs...), pattern, searchPerKind+1)...)
		if err != nil {
			return nil, err
		}
		if err := scanTenants(rows, false); err != nil {
			return nil, err
		}
	}
	if members {
		cond, args := wordStarts("u.name", q)
		rows, err := c.DB.Query(memberCols+`(`+cond+` OR u.email LIKE ? ESCAPE '\')`+memberCond+` ORDER BY u.name LIKE ? ESCAPE '\' DESC,u.name LIMIT ?`,
			append(append(append(args, pattern), memberArgs...), pattern, searchPerKind+1)...)
		if err != nil {
			return nil, err
		}
		if err := scanMembers(rows, false); err != nil {
			return nil, err
		}
	}
	// exact hits first, then tenants before members, then keys
	out, shown, more := make([]searchHit, 0, len(hits)), map[string]int{}, []string{}
	for _, pass := range []func(searchHit) bool{
		func(h searchHit) bool { return h.Exact },
		func(h searchHit) bool { return !h.Exact && h.Kind == "tenant" },
		func(h searchHit) bool { return !h.Exact && h.Kind == "member" },
		func(h searchHit) bool { return !h.Exact && h.Kind == "apiKey" },
		func(h searchHit) bool { return !h.Exact && (h.Kind == "delivery" || h.Kind == "tenantDelivery") },
	} {
		for _, h := range hits {
			if !pass(h) {
				continue
			}
			if shown[h.Kind]++; shown[h.Kind] <= searchCap(h.Kind) {
				out = append(out, h)
			} else if shown[h.Kind] == searchCap(h.Kind)+1 {
				more = append(more, h.Kind)
			}
		}
	}
	return map[string]any{"items": out, "more": more}, nil
}
