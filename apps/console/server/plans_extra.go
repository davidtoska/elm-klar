package main

import (
	"encoding/json"
	"strings"
)

// What S18 adds to a plan answer: the usage tiers in effect, the names of the included features,
// the price versions with their dates, and how many organisations are on the plan. Plan editing
// is E5; nothing here writes.

type planTier struct {
	Metric    string `json:"metric"`
	Currency  string `json:"currency"`
	UpTo      *int64 `json:"upTo"`
	UnitMicro int64  `json:"unitPriceMicro"`
}

type featureName struct {
	Key  string `json:"key"`
	Name string `json:"name"`
}

type planVersion struct {
	Version       int         `json:"version"`
	EffectiveFrom string      `json:"effectiveFrom"`
	Current       bool        `json:"current"`
	Subscriptions *int        `json:"subscriptions,omitempty"`
	Prices        []planPrice `json:"prices"`
	Tiers         []planTier  `json:"tiers"`
}

func (c *Ctx) fillPlanMore(p *planItem) error {
	today := c.Now().UTC().Format("2006-01-02")
	p.Tiers, p.FeatureList, p.History = []planTier{}, []featureName{}, []planVersion{}
	rows, err := c.DB.Query(`SELECT metric,currency,up_to,unit_price_micro FROM plan_tiers t WHERE plan_id=?
AND version=(SELECT MAX(version) FROM plan_prices pp WHERE pp.plan_id=t.plan_id AND pp.currency=t.currency AND pp.effective_from<=?)
ORDER BY metric,currency,up_to IS NULL,up_to`, p.ID, today)
	if err != nil {
		return err
	}
	for rows.Next() {
		var t planTier
		var up *int64
		if err := rows.Scan(&t.Metric, &t.Currency, &up, &t.UnitMicro); err != nil {
			_ = rows.Close()
			return err
		}
		t.UpTo = up
		p.Tiers = append(p.Tiers, t)
	}
	_ = rows.Close()

	var keys []string
	_ = json.Unmarshal(p.Features, &keys)
	for _, k := range keys {
		var name string
		if err := c.DB.QueryRow(`SELECT name FROM flags WHERE key=?`, k).Scan(&name); err == nil {
			p.FeatureList = append(p.FeatureList, featureName{Key: k, Name: name})
		}
	}

	hist, err := c.DB.Query(`SELECT version,effective_from,currency,monthly_minor,annual_minor,seat_minor FROM plan_prices WHERE plan_id=? ORDER BY version DESC,currency`, p.ID)
	if err != nil {
		return err
	}
	defer hist.Close()
	for hist.Next() {
		var v planVersion
		var x planPrice
		if err := hist.Scan(&v.Version, &v.EffectiveFrom, &x.Currency, &x.MonthlyMinor, &x.AnnualMinor, &x.SeatMinor); err != nil {
			return err
		}
		x.Version = v.Version
		if n := len(p.History); n > 0 && p.History[n-1].Version == v.Version {
			p.History[n-1].Prices = append(p.History[n-1].Prices, x)
		} else {
			v.Prices, v.Tiers = []planPrice{x}, []planTier{}
			p.History = append(p.History, v)
		}
	}
	if err := hist.Err(); err != nil {
		return err
	}
	if err := c.fillVersionTiers(p); err != nil {
		return err
	}
	for i := range p.History {
		if c.User.Kind != "staff" {
			break // see below
		}
		p.History[i].Subscriptions = new(int)
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM subscriptions WHERE plan_id=? AND price_version=? AND status<>'cancelled'`, p.ID, p.History[i].Version).Scan(p.History[i].Subscriptions); err != nil {
			return err
		}
	}
	// the version in effect is the first one (highest) whose date has passed
	for i := range p.History {
		if p.History[i].EffectiveFrom <= today {
			p.History[i].Current = true
			break
		}
	}
	if c.User.Kind != "staff" {
		return nil // how many customers a plan has is the supplier's own figure
	}
	p.Tenants = new(int)
	return c.DB.QueryRow(`SELECT COUNT(*) FROM tenants WHERE plan_key=? AND status IN ('trial','active','suspended')`, p.Key).Scan(p.Tenants)
}

// fillVersionTiers gives every version in the history its usage tiers, so that two versions can be compared.
func (c *Ctx) fillVersionTiers(p *planItem) error {
	rows, err := c.DB.Query(`SELECT version,metric,currency,up_to,unit_price_micro FROM plan_tiers WHERE plan_id=? ORDER BY version,metric,currency,up_to IS NULL,up_to`, p.ID)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var version int
		var t planTier
		if err := rows.Scan(&version, &t.Metric, &t.Currency, &t.UpTo, &t.UnitMicro); err != nil {
			return err
		}
		for i := range p.History {
			if p.History[i].Version == version {
				p.History[i].Tiers = append(p.History[i].Tiers, t)
			}
		}
	}
	return rows.Err()
}

type previewIn struct {
	Plan     string `json:"plan"`
	Metric   string `json:"metric"`
	Quantity int64  `json:"quantity"`
	Currency string `json:"currency"`
}

// previewPrice: POST /api/plans/price-preview (signed in; a query). What a month's quantity of a
// metric costs on a plan, line by line; the same arithmetic as Pricing.elm (priceUsage).
func previewPrice(c *Ctx) (any, error) {
	var in previewIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Plan, in.Currency = strings.TrimSpace(in.Plan), strings.ToUpper(strings.TrimSpace(in.Currency))
	var planID int64
	if err := c.DB.QueryRow(`SELECT id FROM plans WHERE key=?`, in.Plan).Scan(&planID); err != nil {
		return nil, c.Invalid("plan", "Choose a plan.", "Velg en plan.")
	}
	known := false
	for _, m := range usageMetrics {
		known = known || m == in.Metric
	}
	if !known {
		return nil, c.Invalid("metric", "Choose a metric.", "Velg en måleenhet.")
	}
	if _, ok := currencyFactor[in.Currency]; !ok {
		return nil, c.Invalid("currency", "Choose a currency.", "Velg en valuta.")
	}
	if in.Quantity < 0 || in.Quantity > 1_000_000_000_000 {
		return nil, c.Invalid("quantity", "Enter a quantity from 0 to 1 000 000 000 000.", "Skriv inn en mengde fra 0 til 1 000 000 000 000.")
	}
	var version int
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(version),1) FROM plan_prices WHERE plan_id=? AND currency=? AND effective_from<=?`, planID, in.Currency, c.Now().UTC().Format("2006-01-02")).Scan(&version); err != nil {
		return nil, err
	}
	var included int64
	var hard int
	if err := c.DB.QueryRow(`SELECT included,hard_cap FROM plan_limits WHERE plan_id=? AND metric=?`, planID, in.Metric).Scan(&included, &hard); err != nil {
		return nil, err
	}
	tiers, err := tiersOf(c.DB, planID, version, in.Metric, in.Currency)
	if err != nil {
		return nil, err
	}
	total, lines := priceUsage(included, in.Quantity, tiers)
	return map[string]any{
		"plan": in.Plan, "metric": in.Metric, "currency": in.Currency, "quantity": in.Quantity, "included": included,
		"billable": max(0, in.Quantity-included), "hardCap": hard == 1 && in.Metric == "api_calls", "version": version,
		"totalMinor": total, "lines": lines,
	}, nil
}
