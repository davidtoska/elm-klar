package main

import (
	"database/sql"
	"encoding/json"
)

type planPrice struct {
	Currency     string `json:"currency"`
	MonthlyMinor int64  `json:"monthlyMinor"`
	AnnualMinor  int64  `json:"annualMinor"`
	SeatMinor    int64  `json:"seatMinor"`
	Version      int    `json:"version"`
}

type planLimit struct {
	Metric   string `json:"metric"`
	Included int64  `json:"included"`
	HardCap  bool   `json:"hardCap"`
}

type planItem struct {
	ID          int64           `json:"id"`
	Key         string          `json:"key"`
	Name        string          `json:"name"`
	Rank        int             `json:"rank"`
	Description string          `json:"description"`
	Public      bool            `json:"public"`
	ArchivedAt  *int64          `json:"archivedAt"`
	Features    json.RawMessage `json:"features"`
	Version     int             `json:"version"`
	Prices      []planPrice     `json:"prices"`
	Limits      []planLimit     `json:"limits"`
	Tiers       []planTier      `json:"tiers"`
	FeatureList []featureName   `json:"featureNames"`
	History     []planVersion   `json:"history"`
	Tenants     *int            `json:"tenants,omitempty"` // the supplier's own figure: staff only
}

const planColumns = `p.id,p.key,p.name,p.rank,p.description,p.public,p.archived_at,p.features,p.version`

func scanPlan(row interface{ Scan(...any) error }) (*planItem, error) {
	var p planItem
	var public int
	var archived sql.NullString
	var features string
	if err := row.Scan(&p.ID, &p.Key, &p.Name, &p.Rank, &p.Description, &public, &archived, &features, &p.Version); err != nil {
		return nil, err
	}
	p.Public, p.ArchivedAt, p.Features = public == 1, nullMoment(archived), json.RawMessage(features)
	p.Prices, p.Limits = []planPrice{}, []planLimit{}
	return &p, nil
}

// fillPlan adds the prices in effect today (the highest version whose effective_from has
// passed, per currency) and the limits.
func (c *Ctx) fillPlan(p *planItem) error {
	rows, err := c.DB.Query(`SELECT currency,monthly_minor,annual_minor,seat_minor,version FROM plan_prices pp
WHERE plan_id=? AND version=(SELECT MAX(version) FROM plan_prices WHERE plan_id=pp.plan_id AND currency=pp.currency AND effective_from<=?)
ORDER BY currency`, p.ID, c.Now().UTC().Format("2006-01-02"))
	if err != nil {
		return err
	}
	for rows.Next() {
		var x planPrice
		if err := rows.Scan(&x.Currency, &x.MonthlyMinor, &x.AnnualMinor, &x.SeatMinor, &x.Version); err != nil {
			_ = rows.Close()
			return err
		}
		p.Prices = append(p.Prices, x)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	_ = rows.Close()
	lim, err := c.DB.Query(`SELECT metric,included,hard_cap FROM plan_limits WHERE plan_id=? ORDER BY metric`, p.ID)
	if err != nil {
		return err
	}
	defer lim.Close()
	for lim.Next() {
		var x planLimit
		var cap int
		if err := lim.Scan(&x.Metric, &x.Included, &cap); err != nil {
			return err
		}
		x.HardCap = cap == 1
		p.Limits = append(p.Limits, x)
	}
	if err := lim.Err(); err != nil {
		return err
	}
	return c.fillPlanMore(p)
}

// listPlans: GET /api/plans (any signed-in person).
func listPlans(c *Ctx) (any, error) {
	l := newList(c, planColumns, `plans p`, `p.id`, map[string]string{"rank": `p.rank`, "name": `p.name COLLATE NOCASE`, "key": `p.key`}, "rank", "asc")
	l.Search(c.Param("q"), "p.name", "p.key")
	page, err := c.page(l, func(rows *sql.Rows) (any, error) { return scanPlan(rows) })
	if err != nil {
		return nil, err
	}
	for _, it := range page.Items.([]any) {
		if err := c.fillPlan(it.(*planItem)); err != nil {
			return nil, err
		}
	}
	return page, nil
}

// getPlan: GET /api/plans/{id}.
func getPlan(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	p, err := scanPlan(c.DB.QueryRow(`SELECT `+planColumns+` FROM plans p WHERE p.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := c.fillPlan(p); err != nil {
		return nil, err
	}
	return p, nil
}
