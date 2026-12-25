package main

import (
	"fmt"
	"strings"
	"time"
)

// The pure money functions of F6 (S19): proration, VAT, month arithmetic and priceInvoice. The seed,
// the upcoming invoice, the estimate of the wizard and (S20, S21) the preview, the change and the
// bill run all call priceInvoice, so they agree to the øre.

// roundDiv divides half away from zero.
func roundDiv(num, den int64) int64 {
	if den < 0 {
		num, den = -num, -den
	}
	if num >= 0 {
		return (num + den/2) / den
	}
	return -((-num + den/2) / den)
}

// prorate answers the credit for the unused part of the old price and the charge for the same part
// of the new one: price x remaining / days, integer arithmetic, half away from zero. remaining
// counts the change day. The net is never negative.
func prorate(oldMinor, newMinor, remaining, days int64) (credit, charge, net int64) {
	if days <= 0 {
		return 0, 0, 0
	}
	credit, charge = roundDiv(oldMinor*remaining, days), roundDiv(newMinor*remaining, days)
	return credit, charge, max(0, charge-credit)
}

// addMonthsClamped moves a date by whole months and clamps to the last day of the month: 31 Jan
// plus one month is 28 Feb, never Go's AddDate overflow into March.
func addMonthsClamped(t time.Time, n int) time.Time {
	first := time.Date(t.Year(), t.Month()+time.Month(n), 1, 0, 0, 0, 0, time.UTC)
	last := first.AddDate(0, 1, -1).Day()
	return time.Date(first.Year(), first.Month(), min(t.Day(), last), 0, 0, 0, 0, time.UTC)
}

var euCountries = map[string]bool{"SE": true, "DK": true, "FI": true, "DE": true, "NL": true}

// vatFor answers the rate in basis points, the VAT of the net (once, half away from zero), the note
// and the language of an invoice to a tenant of this country. The seller is Norwegian.
func vatFor(country, vatID string, net int64) (rateBp, vat int64, note, language string) {
	if country == "NO" {
		return 2500, roundDiv(net*2500, 10000), "", "nb"
	}
	note = "Sale of services abroad, outside Norwegian VAT"
	if euCountries[country] && vatID != "" {
		note += ". Reverse charge: the buyer accounts for VAT, VAT id " + vatID
	}
	return 0, 0, note, "en"
}

// invLine is one line of an invoice.
type invLine struct {
	ID        int64  `json:"id"`
	Kind      string `json:"kind"`
	Metric    string `json:"metric"`
	Desc      string `json:"description"`
	Quantity  int64  `json:"quantity"`
	UnitMicro int64  `json:"unitPriceMicro"`
	Amount    int64  `json:"amountMinor"`
	From      string `json:"periodStart"`
	To        string `json:"periodEnd"`
}

// subTerms is what priceInvoice reads of a subscription.
type subTerms struct {
	PlanKey     string
	PlanID      int64
	Version     int
	Interval    string
	Currency    string
	Seats       int
	CustomMinor *int64
	Country     string
	VatID       string
	UsagePlans  []usagePlan // the plans of the usage month; empty is the plan above
}

// priceRow is one plan price of a version and currency.
type priceRow struct{ Monthly, Annual, Seat int64 }

// books holds the price lists: prices by plan, version and currency, tiers by plan, version,
// metric and currency, and the included quantity by plan and metric.
type books struct {
	prices   map[string]priceRow
	versions map[string][][2]string // plan/currency -> (effective_from, version) ascending
	tiers    map[string][]priceTier
	included map[string]int64
	names    map[int64]string // the plan names an invoice line shows
}

func bookKey(parts ...any) string {
	s := make([]string, len(parts))
	for i, p := range parts {
		s[i] = fmt.Sprint(p)
	}
	return strings.Join(s, "/")
}

func loadBooks(db DB) (*books, error) {
	b := &books{prices: map[string]priceRow{}, versions: map[string][][2]string{}, tiers: map[string][]priceTier{}, included: map[string]int64{}, names: map[int64]string{}}
	nrs, err := db.Query(`SELECT id,name FROM plans`)
	if err != nil {
		return nil, err
	}
	for nrs.Next() {
		var plan int64
		var name string
		if err := nrs.Scan(&plan, &name); err != nil {
			_ = nrs.Close()
			return nil, err
		}
		b.names[plan] = name
	}
	_ = nrs.Close()
	rows, err := db.Query(`SELECT plan_id,version,currency,monthly_minor,annual_minor,seat_minor,effective_from FROM plan_prices ORDER BY plan_id,currency,version`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var plan int64
		var version int
		var cur, from string
		var p priceRow
		if err := rows.Scan(&plan, &version, &cur, &p.Monthly, &p.Annual, &p.Seat, &from); err != nil {
			_ = rows.Close()
			return nil, err
		}
		b.prices[bookKey(plan, version, cur)] = p
		k := bookKey(plan, cur)
		b.versions[k] = append(b.versions[k], [2]string{from, fmt.Sprint(version)})
	}
	_ = rows.Close()
	trs, err := db.Query(`SELECT plan_id,version,metric,currency,up_to,unit_price_micro FROM plan_tiers ORDER BY plan_id,version,metric,currency,up_to IS NULL,up_to`)
	if err != nil {
		return nil, err
	}
	for trs.Next() {
		var plan int64
		var version int
		var metric, cur string
		var up *int64
		var t priceTier
		if err := trs.Scan(&plan, &version, &metric, &cur, &up, &t.UnitMicro); err != nil {
			_ = trs.Close()
			return nil, err
		}
		t.UpTo = up
		k := bookKey(plan, version, metric, cur)
		b.tiers[k] = append(b.tiers[k], t)
	}
	_ = trs.Close()
	lrs, err := db.Query(`SELECT plan_id,metric,included FROM plan_limits`)
	if err != nil {
		return nil, err
	}
	defer lrs.Close()
	for lrs.Next() {
		var plan, inc int64
		var metric string
		if err := lrs.Scan(&plan, &metric, &inc); err != nil {
			return nil, err
		}
		b.included[bookKey(plan, metric)] = inc
	}
	return b, lrs.Err()
}

// versionAt is the price version in effect for a plan and currency on a day (YYYY-MM-DD); the
// first version when none has started.
func (b *books) versionAt(plan int64, cur, day string) int {
	list := b.versions[bookKey(plan, cur)]
	out := 1
	for _, v := range list {
		if v[0] <= day {
			fmt.Sscan(v[1], &out)
		}
	}
	return out
}

func (b *books) price(plan int64, version int, cur string) priceRow {
	return b.prices[bookKey(plan, version, cur)]
}

// draft is what priceInvoice answers: the lines, the totals and the balance used.
type draft struct {
	Lines          []invLine
	Net, VatBp     int64
	Vat, Total     int64
	BalanceApplied int64
	VatNote, Lang  string
}

// periodPrice is the full-period price of plan plus seats (or the custom price) in minor units.
func (b *books) periodPrice(t subTerms) (plan, seats int64) {
	p := b.price(t.PlanID, t.Version, t.Currency)
	months := int64(1)
	base, seat := p.Monthly, p.Seat
	if t.Interval == "year" {
		months, base = 10, p.Annual // a year costs ten months; the seat price likewise
	}
	if t.CustomMinor != nil {
		return *t.CustomMinor, 0
	}
	return base, seat * months * int64(t.Seats)
}

// priceInvoice makes the draft of a period invoice. usage holds last month's quantity per metric
// (nil when there is none to bill) for usageMonth; balance is the credit balance, used first.
func priceInvoice(b *books, t subTerms, start, end time.Time, usageMonth string, usage map[string]int64, balance int64) draft {
	ps, pe := start.Format("2006-01-02"), end.Format("2006-01-02")
	var d draft
	plan, seats := b.periodPrice(t)
	lang := invoiceLang(t.Country)
	d.Lines = append(d.Lines, invLine{Kind: "plan", Desc: lineText(lang, "plan", b.names[t.PlanID], lineText(lang, t.Interval)), Quantity: 1, UnitMicro: plan * 10000, Amount: plan, From: ps, To: pe})
	if t.CustomMinor == nil && t.Seats > 0 && seats > 0 {
		d.Lines = append(d.Lines, invLine{Kind: "seats", Desc: lineText(lang, "seats", t.Seats), Quantity: int64(t.Seats), UnitMicro: seats / int64(t.Seats) * 10000, Amount: seats, From: ps, To: pe})
	}
	for _, metric := range usageMetrics {
		q, ok := usage[metric]
		inc, tiers := b.usageTerms(t, metric)
		if !ok || len(tiers) == 0 || q <= inc {
			continue
		}
		amount, lines := priceUsage(inc, q, tiers)
		if amount == 0 || len(lines) == 0 {
			continue
		}
		d.Lines = append(d.Lines, invLine{Kind: "usage", Metric: metric, Desc: lineText(lang, "usage", lineText(lang, metric), usageMonth, inc),
			Quantity: q - inc, UnitMicro: lines[0].UnitMicro, Amount: amount, From: usageMonth + "-01", To: addMonthsClamped(mustDay(usageMonth+"-01"), 1).AddDate(0, 0, -1).Format("2006-01-02")})
	}
	for _, l := range d.Lines {
		d.Net += l.Amount
	}
	d.VatBp, d.Vat, d.VatNote, d.Lang = vatFor(t.Country, t.VatID, d.Net)
	d.Total = d.Net + d.Vat
	d.BalanceApplied = max(0, min(balance, d.Total))
	return d
}

func mustDay(s string) time.Time {
	t, _ := time.Parse("2006-01-02", s)
	return t
}

// paymentReference is the invoice's digits with a Luhn check digit.
func paymentReference(number string) string {
	digits := ""
	for _, r := range number {
		if r >= '0' && r <= '9' {
			digits += string(r)
		}
	}
	sum, double := 0, true
	for i := len(digits) - 1; i >= 0; i-- {
		n := int(digits[i] - '0')
		if double {
			n *= 2
			if n > 9 {
				n -= 9
			}
		}
		sum += n
		double = !double
	}
	return digits + fmt.Sprint((10-sum%10)%10)
}
