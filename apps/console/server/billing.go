package main

import (
	"database/sql"
	"sort"
)

// Usage pricing (COMMON money rules, S18). One function, priceUsage, prices a month's quantity of
// one metric against the tiers of a plan; Pricing.elm is the same function with the same eight
// vectors (billing_test.go and tests/PricingTest.elm).
//
// Tiers are graduated and count the units above the plan's included amount: `UpTo` is the
// cumulative number of billable units a tier reaches (nil for the last tier). Prices are in
// millionths of the major unit, so 0.0004 NOK per call is 400. The amount is the sum of
// units x price in millionths, divided by 10 000 and rounded half away from zero once.

// priceTier is one step of a metric's price.
type priceTier struct {
	UpTo      *int64 `json:"upTo"`
	UnitMicro int64  `json:"unitPriceMicro"`
}

// tierLine is one priced step of an answer: the billable units it covers (from, to], the units in it
// and what they cost, rounded for display. The total is rounded once, from the unrounded sum.
type tierLine struct {
	From        int64  `json:"from"`
	UpTo        *int64 `json:"upTo"`
	Units       int64  `json:"units"`
	UnitMicro   int64  `json:"unitPriceMicro"`
	AmountMinor int64  `json:"amountMinor"`
}

// roundMicro turns millionths of a major unit into minor units (hundredths), half away from zero.
func roundMicro(micro int64) int64 {
	if micro >= 0 {
		return (micro + 5000) / 10000
	}
	return -((-micro + 5000) / 10000)
}

// quantityOf is a month's quantity from its daily rows: the sum, except for the stored volume
// (storage_gb), where it is the peak day.
func quantityOf(metric string, days []int64) int64 {
	var out int64
	for _, d := range days {
		if metric == "storage_gb" {
			out = max(out, d)
		} else {
			out += d
		}
	}
	return out
}

// priceUsage prices the quantity above `included` with the graduated tiers (ascending, the last
// one open). It answers the total in minor units and the priced lines.
func priceUsage(included, quantity int64, tiers []priceTier) (int64, []tierLine) {
	billable := max(0, quantity-included)
	lines := []tierLine{}
	var from, micro int64
	for _, t := range tiers {
		if billable <= from {
			break
		}
		top := billable
		if t.UpTo != nil {
			top = min(billable, *t.UpTo)
		}
		if top <= from {
			continue
		}
		units := top - from
		lines = append(lines, tierLine{From: from, UpTo: t.UpTo, Units: units, UnitMicro: t.UnitMicro, AmountMinor: roundMicro(units * t.UnitMicro)})
		micro += units * t.UnitMicro
		from = top
	}
	return roundMicro(micro), lines
}

// tiersOf reads the tiers of a plan's metric in a currency at a price version, ascending.
func tiersOf(db DB, plan int64, version int, metric, currency string) ([]priceTier, error) {
	rows, err := db.Query(`SELECT up_to,unit_price_micro FROM plan_tiers WHERE plan_id=? AND version=? AND metric=? AND currency=?
ORDER BY up_to IS NULL, up_to`, plan, version, metric, currency)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []priceTier{}
	for rows.Next() {
		var up sql.NullInt64
		var t priceTier
		if err := rows.Scan(&up, &t.UnitMicro); err != nil {
			return nil, err
		}
		if up.Valid {
			v := up.Int64
			t.UpTo = &v
		}
		out = append(out, t)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].UpTo == nil || out[j].UpTo == nil {
			return out[j].UpTo == nil && out[i].UpTo != nil
		}
		return *out[i].UpTo < *out[j].UpTo
	})
	return out, rows.Err()
}
