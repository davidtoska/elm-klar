package main

import (
	"time"
)

type homeAttention struct {
	Kind    string `json:"kind"`
	Subject string `json:"subject"`
	Ref     string `json:"ref"`
	N       int    `json:"n"`
}

type checklistItem struct {
	Key  string `json:"key"`
	Done bool   `json:"done"`
	Can  bool   `json:"can"`
}

// getHome: GET T/home (org.read). What a member's first page needs in one answer: the meters
// of this month, the next invoice, the rows the caller may act on, the setup checklist. A part
// the caller's role cannot read is left out, not answered with an error.
func getHome(c *Ctx) (any, error) {
	now := c.Now()
	summary, err := getUsageSummary(c)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"usage": summary}
	var upcoming any
	if c.User.Can("billing.read") {
		if u, err := getUpcoming(c); err == nil {
			upcoming = u
		}
	}
	out["upcoming"] = upcoming
	rows := []homeAttention{}
	scan := func(query string, kind string, args ...any) error {
		r, err := c.DB.Query(query, args...)
		if err != nil {
			return err
		}
		defer r.Close()
		for r.Next() {
			h := homeAttention{Kind: kind}
			if err := r.Scan(&h.Subject, &h.Ref, &h.N); err != nil {
				return err
			}
			if h.N < 0 {
				h.N = 0
			}
			rows = append(rows, h)
		}
		return r.Err()
	}
	if c.User.Can("billing.invoices") {
		if err := scan(`SELECT number,number,dunning_step FROM invoices WHERE tenant_id=? AND kind='invoice' AND status IN ('open','uncollectible') AND due_on<? ORDER BY due_on LIMIT 5`,
			"invoiceOverdue", c.Tenant(), dayOf(today(now))); err != nil {
			return nil, err
		}
	}
	if c.User.Can("apikey.rotate") {
		if err := scan(`SELECT name,CAST(id AS TEXT),CAST(julianday(date(expires_at))-julianday(date(?)) AS INTEGER) FROM api_keys WHERE tenant_id=? AND status IN ('active','rotating') AND expires_at IS NOT NULL AND expires_at>? AND expires_at<=? ORDER BY expires_at LIMIT 5`,
			"keyExpiring", stamp(now), c.Tenant(), stamp(now), stamp(now.Add(14*24*time.Hour))); err != nil {
			return nil, err
		}
	}
	if c.User.Can("webhook.manage") {
		if err := scan(`SELECT url,CAST(id AS TEXT),0 FROM webhook_endpoints WHERE tenant_id=? AND status='disabled' ORDER BY id LIMIT 5`, "endpointDisabled", c.Tenant()); err != nil {
			return nil, err
		}
	}
	if c.User.Can("member.invite") {
		if err := scan(`SELECT email,CAST(id AS TEXT),CAST(julianday(date(?))-julianday(date(created_at)) AS INTEGER) FROM invitations WHERE tenant_id=? AND status='pending' AND expires_at>? AND created_at<=? ORDER BY created_at LIMIT 5`,
			"invitationPending", stamp(now), c.Tenant(), stamp(now), stamp(now.Add(-3*24*time.Hour))); err != nil {
			return nil, err
		}
	}
	out["attention"] = rows
	var members, invitations, keys, endpoints int
	if err := c.DB.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1),
(SELECT COUNT(*) FROM invitations WHERE tenant_id=?),(SELECT COUNT(*) FROM api_keys WHERE tenant_id=?),(SELECT COUNT(*) FROM webhook_endpoints WHERE tenant_id=?)`,
		c.Tenant(), c.Tenant(), c.Tenant(), c.Tenant()).Scan(&members, &invitations, &keys, &endpoints); err != nil {
		return nil, err
	}
	// The owner's own invitation (from the wizard) is not "inviting a colleague".
	list := []checklistItem{
		{"inviteColleague", members >= 2 || invitations >= 2, c.User.Can("member.invite")},
		{"createKey", keys > 0, c.User.Can("apikey.create")},
		{"addEndpoint", endpoints > 0, c.User.Can("webhook.manage")},
	}
	done := 0
	for _, it := range list {
		if it.Done {
			done++
		}
	}
	out["checklist"] = map[string]any{"items": list, "done": done}
	return out, nil
}
