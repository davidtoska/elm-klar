package main

import (
	"database/sql"
	"time"
)

// attentionItem is one open thing for staff. The client turns `kind` into a sentence and a
// link; `ref` is the id or number of the thing to open and `n` the figure the sentence names.
type attentionItem struct {
	Kind       string `json:"kind"`
	TenantID   int64  `json:"tenantId"`
	TenantName string `json:"tenantName"`
	Subject    string `json:"subject"`
	Ref        string `json:"ref"`
	N          int    `json:"n"`
	Detail     string `json:"detail"`
}

const attentionPerKind = 12

// attentionKinds are in the order the rows are interleaved: the most urgent first.
var attentionKinds = []string{"endpointDisabled", "paymentFailed", "trialEnding", "quotaReached", "keyExpiring", "vatMissing"}

// attentionOf reads the open items of one kind by query, at most attentionPerKind of them. The days
// left are between dates: 0 is today, whatever the hour.
func attentionOf(c *Ctx, kind string) ([]attentionItem, int, error) {
	now := c.Now()
	var query string
	var args []any
	switch kind {
	case "endpointDisabled":
		query = `SELECT t.id,t.name,e.url,CAST(e.id AS TEXT),0,e.disabled_reason FROM webhook_endpoints e JOIN tenants t ON t.id=e.tenant_id
WHERE e.status='disabled' AND t.status IN ('active','trial','suspended') ORDER BY e.id DESC`
	case "paymentFailed":
		query = `SELECT t.id,t.name,i.number,i.number,i.dunning_step,i.due_on FROM invoices i JOIN tenants t ON t.id=i.tenant_id
WHERE i.kind='invoice' AND i.status IN ('open','uncollectible') AND i.dunning_step>=1 AND i.due_on<? ORDER BY i.dunning_step DESC,i.due_on`
		args = []any{dayOf(today(now))}
	case "trialEnding":
		query = `SELECT t.id,t.name,t.slug,CAST(t.id AS TEXT),CAST(julianday(date(t.trial_ends_at))-julianday(date(?)) AS INTEGER),t.trial_ends_at FROM tenants t
WHERE t.status='trial' AND t.trial_ends_at IS NOT NULL AND t.trial_ends_at<=? ORDER BY t.trial_ends_at`
		args = []any{stamp(now), stamp(now.Add(3 * 24 * time.Hour))}
	case "quotaReached":
		query = `SELECT t.id,t.name,a.metric,CAST(t.id AS TEXT),a.threshold,a.at FROM usage_alerts a JOIN tenants t ON t.id=a.tenant_id
WHERE a.month=? AND a.threshold=100 AND t.status IN ('active','trial') ORDER BY a.at DESC`
		args = []any{now.UTC().Format("2006-01")}
	case "keyExpiring":
		query = `SELECT t.id,t.name,k.name,CAST(k.id AS TEXT),CAST(julianday(date(k.expires_at))-julianday(date(?)) AS INTEGER),k.expires_at FROM api_keys k JOIN tenants t ON t.id=k.tenant_id
WHERE k.status IN ('active','rotating') AND k.expires_at IS NOT NULL AND k.expires_at>? AND k.expires_at<=? ORDER BY k.expires_at`
		args = []any{stamp(now), stamp(now), stamp(now.Add(7 * 24 * time.Hour))}
	case "vatMissing":
		query = `SELECT t.id,t.name,t.country,CAST(t.id AS TEXT),0,'' FROM tenants t WHERE t.status='active' AND t.country<>'NO' AND t.vat_id='' ORDER BY t.created_at DESC`
	}
	var total int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM (`+query+`)`, args...).Scan(&total); err != nil {
		return nil, 0, err
	}
	rows, err := c.DB.Query(query+` LIMIT ?`, append(args, attentionPerKind)...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	out := []attentionItem{}
	for rows.Next() {
		it := attentionItem{Kind: kind}
		var detail sql.NullString
		if err := rows.Scan(&it.TenantID, &it.TenantName, &it.Subject, &it.Ref, &it.N, &detail); err != nil {
			return nil, 0, err
		}
		it.Detail = detail.String
		if it.N < 0 {
			it.N = 0
		}
		out = append(out, it)
	}
	return out, total, rows.Err()
}

// getAttention: GET /api/attention (report.read). The open items of six kinds, at most 12 of
// each, interleaved so that the first rows show every kind there is; `counts` has the full
// number per kind.
func getAttention(c *Ctx) (any, error) {
	lists := [][]attentionItem{}
	counts := map[string]int{}
	for _, kind := range attentionKinds {
		items, total, err := attentionOf(c, kind)
		if err != nil {
			return nil, err
		}
		lists = append(lists, items)
		counts[kind] = total
	}
	items := []attentionItem{}
	for round := 0; round < attentionPerKind; round++ {
		for _, l := range lists {
			if round < len(l) {
				items = append(items, l[round])
			}
		}
	}
	return map[string]any{"items": items, "counts": counts}, nil
}
