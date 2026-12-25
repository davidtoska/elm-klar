package main

import (
	"time"
)

// Usage on a period invoice (F6). It is billed in arrears, so the month it comes from can have run on
// another plan than the period the invoice is for. A month is priced with the plans that applied in it:
// what a plan included in the month it was used is never charged because the plan was changed later.

// usagePlan is a plan, in a price version, that applied in a month.
type usagePlan struct {
	PlanID  int64
	Version int
}

// arrearsMonth is the usage a period invoice that starts on this day carries: the calendar month
// before it, by metric.
func arrearsMonth(db DB, tenant int64, start time.Time) (month string, usage map[string]int64, err error) {
	month = addMonths(monthStart(start), -1).Format("2006-01")
	usage = map[string]int64{}
	rows, err := db.Query(`SELECT metric,quantity FROM usage_monthly WHERE tenant_id=? AND month=?`, tenant, month)
	if err != nil {
		return "", nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var m string
		var q int64
		if err := rows.Scan(&m, &q); err != nil {
			return "", nil, err
		}
		usage[m] = q
	}
	return month, usage, rows.Err()
}

// plansIn answers the plans that applied to the subscription in the month, the latest first. The plan
// it has now is followed back through its plan changes to the first day of the month.
func plansIn(db DB, bk *books, s dueSub, month string) ([]usagePlan, error) {
	from := mustDay(month + "-01")
	until := addMonths(from, 1)
	rows, err := db.Query(`SELECT c.at,p.id FROM subscription_changes c JOIN plans p ON p.key=c.from_plan
WHERE c.subscription_id=? AND c.kind IN ('plan','applied') AND c.from_plan<>c.to_plan AND c.at>? ORDER BY c.at DESC,c.id DESC`, s.ID, stamp(from))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []usagePlan
	plan, since := usagePlan{s.PlanID, s.Version}, ""
	for rows.Next() {
		var earlier int64
		if err := rows.Scan(&since, &earlier); err != nil {
			return nil, err
		}
		if since < stamp(until) {
			out = append(out, plan)
		}
		plan = usagePlan{earlier, bk.versionAt(earlier, s.Currency, dayOf(until.AddDate(0, 0, -1)))}
	}
	return append(out, plan), rows.Err()
}

// usageTerms picks the plan a metric is priced with: of those that applied in the month, the one that
// included the most.
func (b *books) usageTerms(t subTerms, metric string) (included int64, tiers []priceTier) {
	plans := t.UsagePlans
	if len(plans) == 0 {
		plans = []usagePlan{{t.PlanID, t.Version}}
	}
	for i, p := range plans {
		if inc := b.included[bookKey(p.PlanID, metric)]; i == 0 || inc > included {
			included, tiers = inc, b.tiers[bookKey(p.PlanID, p.Version, metric, t.Currency)]
		}
	}
	return included, tiers
}

// periodDraft makes the draft of the invoice of a period: the bill run, a period that starts at once and
// the upcoming invoice are all this one. Without usage it holds the plan and the seats only.
func periodDraft(db DB, bk *books, s dueSub, terms subTerms, start, end time.Time, withUsage bool) (draft, error) {
	if !withUsage {
		return priceInvoice(bk, terms, start, end, "", nil, s.Balance), nil
	}
	month, usage, err := arrearsMonth(db, s.Tenant, start)
	if err != nil {
		return draft{}, err
	}
	if terms.UsagePlans, err = plansIn(db, bk, s, month); err != nil {
		return draft{}, err
	}
	return priceInvoice(bk, terms, start, end, month, usage, s.Balance), nil
}

// usageCost is what the usage of last month, or of this month so far when that is more, would cost on
// these terms, before VAT: the change dialog shows it for a plan that comes later.
func usageCost(db DB, bk *books, tenant int64, terms subTerms, day time.Time) (int64, error) {
	var most int64
	for _, start := range []time.Time{day, addMonths(day, 1)} {
		_, usage, err := arrearsMonth(db, tenant, start)
		if err != nil {
			return 0, err
		}
		var sum int64
		for _, metric := range usageMetrics {
			if included, tiers := bk.usageTerms(terms, metric); usage[metric] > included && len(tiers) > 0 {
				amount, _ := priceUsage(included, usage[metric], tiers)
				sum += amount
			}
		}
		most = max(most, sum)
	}
	return most, nil
}
