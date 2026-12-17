package main

import (
	"time"
)

// The four chart series of the staff dashboard (S22). They are tiles of the same endpoint, so
// they share its cache (keyed by the newest audit id and the minute) and its permission.

// lastMonths lists the months ending with the one that holds `now`, oldest first.
func lastMonths(now time.Time, n int) []string {
	first := monthStart(today(now))
	out := make([]string, 0, n)
	for i := n - 1; i >= 0; i-- {
		out = append(out, first.AddDate(0, -i, 0).Format("2006-01"))
	}
	return out
}

func monthIndex(list []string) map[string]int {
	at := map[string]int{}
	for i, s := range list {
		at[s] = i
	}
	return at
}

// mrrByPlan: MRR in NOK minor units per month for 12 months, one series per plan. The closed
// months come from mrr_monthly converted with the month's rate; the running month is what the
// tenants carry now, so the last bar equals the MRR tile.
func mrrByPlan(c *Ctx) (any, error) {
	months := lastMonths(c.Now(), 12)
	at := monthIndex(months)
	plans := []string{}
	names := map[string]string{}
	pr, err := c.DB.Query(`SELECT key,name FROM plans ORDER BY rank,id`)
	if err != nil {
		return nil, err
	}
	for pr.Next() {
		var k, n string
		if err := pr.Scan(&k, &n); err != nil {
			_ = pr.Close()
			return nil, err
		}
		plans = append(plans, k)
		names[k] = n
	}
	_ = pr.Close()
	values := map[string][]int64{}
	add := func(plan string, month int, v int64) {
		if _, ok := values[plan]; !ok {
			values[plan] = make([]int64, len(months))
			if _, known := names[plan]; !known {
				plans = append(plans, plan)
				names[plan] = plan
			}
		}
		values[plan][month] += v
	}
	rows, err := c.DB.Query(`SELECT m.month,m.plan_key,COALESCE(SUM(CASE WHEN m.currency='NOK' THEN m.mrr_minor ELSE (m.mrr_minor*f.nok_num + f.nok_den/2)/f.nok_den END),0)
FROM mrr_monthly m LEFT JOIN fx_rates f ON f.month=m.month AND f.currency=m.currency WHERE m.month>=? AND m.month<? GROUP BY m.month,m.plan_key`, months[0], months[len(months)-1])
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var month, plan string
		var v int64
		if err := rows.Scan(&month, &plan, &v); err != nil {
			_ = rows.Close()
			return nil, err
		}
		if i, ok := at[month]; ok {
			add(plan, i, v)
		}
	}
	_ = rows.Close()
	live, err := c.DB.Query(`SELECT plan_key,COALESCE(SUM(mrr_nok_minor),0) FROM tenants WHERE status='active' GROUP BY plan_key`)
	if err != nil {
		return nil, err
	}
	for live.Next() {
		var plan string
		var v int64
		if err := live.Scan(&plan, &v); err != nil {
			_ = live.Close()
			return nil, err
		}
		add(plan, len(months)-1, v)
	}
	_ = live.Close()
	type series struct {
		Plan   string  `json:"plan"`
		Name   string  `json:"name"`
		Values []int64 `json:"values"`
	}
	out := []series{}
	for _, p := range plans {
		if v, ok := values[p]; ok {
			out = append(out, series{p, names[p], v})
		}
	}
	return map[string]any{"months": months, "series": out}, nil
}

// signupsSeries: new organisations and closed organisations per month for 12 months.
func signupsSeries(c *Ctx) (any, error) {
	months := lastMonths(c.Now(), 12)
	at := monthIndex(months)
	signups, churn := make([]int, len(months)), make([]int, len(months))
	fill := func(query string, into []int) error {
		rows, err := c.DB.Query(query, months[0]+"-01", stamp(monthStart(today(c.Now())).AddDate(0, 1, 0)))
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var m string
			var n int
			if err := rows.Scan(&m, &n); err != nil {
				return err
			}
			if i, ok := at[m]; ok {
				into[i] = n
			}
		}
		return rows.Err()
	}
	if err := fill(`SELECT substr(created_at,1,7),COUNT(*) FROM tenants WHERE created_at>=? AND created_at<? GROUP BY 1`, signups); err != nil {
		return nil, err
	}
	if err := fill(`SELECT substr(closed_at,1,7),COUNT(*) FROM tenants WHERE closed_at IS NOT NULL AND closed_at>=? AND closed_at<? GROUP BY 1`, churn); err != nil {
		return nil, err
	}
	return map[string]any{"months": months, "signups": signups, "churn": churn}, nil
}

// deliveriesSeries: deliveries per day for 14 days by outcome.
func deliveriesSeries(c *Ctx) (any, error) {
	d := today(c.Now())
	days := make([]string, 14)
	for i := range days {
		days[i] = d.AddDate(0, 0, i-13).Format("2006-01-02")
	}
	at := monthIndex(days)
	delivered, failed, waiting := make([]int, 14), make([]int, 14), make([]int, 14)
	rows, err := c.DB.Query(`SELECT substr(created_at,1,10),status,COUNT(*) FROM deliveries WHERE created_at>=? AND created_at<? GROUP BY 1,2`,
		days[0], stamp(d.AddDate(0, 0, 1)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var day, status string
		var n int
		if err := rows.Scan(&day, &status, &n); err != nil {
			return nil, err
		}
		i, ok := at[day]
		if !ok {
			continue
		}
		switch status {
		case "delivered":
			delivered[i] += n
		case "failed":
			failed[i] += n
		default:
			waiting[i] += n
		}
	}
	return map[string]any{"days": days, "delivered": delivered, "failed": failed, "waiting": waiting}, rows.Err()
}
