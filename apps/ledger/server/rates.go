package main

import (
	"database/sql"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Exchange rates are synthetic (plan 3.1): the seed writes one rate per currency and day, and
// no outside service is asked. A rate is NOK per one unit of the currency, in millionths.

var rateCurrencies = []string{"EUR", "USD", "SEK", "GBP", "DKK"}

// syntheticRate is a slow wave around the base rate plus a little noise that depends only on
// the day and the currency, so the table is the same in every run.
func syntheticRate(currency string, day time.Time, index int) int64 {
	base := baseRates[currency]
	wave := float64((day.YearDay()%90)-45) / 45.0 * 0.03
	n := int64(day.Unix()/86400)*7919 + int64(index)*104729
	noise := n%20001 - 10000
	return base + int64(float64(base)*wave) + noise
}

// seedRates fills exchange_rates for the days from first to last, both included.
func seedRates(db DB, first, last time.Time) error {
	for d := first; !d.After(last); d = d.AddDate(0, 0, 1) {
		for i, cur := range rateCurrencies {
			if _, err := db.Exec(`INSERT OR IGNORE INTO exchange_rates(currency,rate_date,rate_ppm,source) VALUES(?,?,?,'seed')`,
				cur, d.Format("2006-01-02"), syntheticRate(cur, d, i)); err != nil {
				return err
			}
		}
	}
	return nil
}

// rateOnOrBefore is the latest rate of the currency dated on or before the date. NOK is 1.
func rateOnOrBefore(db DB, currency, date string) (rate int64, rateDate string, found bool, err error) {
	if currency == "NOK" {
		return ppm, date, true, nil
	}
	type dated struct {
		ppm  int64
		date string
	}
	r, err := remember(db, "rate "+currency+" "+date, func() (r dated, err error) {
		err = db.QueryRow(`SELECT rate_ppm,rate_date FROM exchange_rates WHERE currency=+? AND rate_date<=+? ORDER BY rate_date DESC LIMIT 1`,
			currency, date).Scan(&r.ppm, &r.date)
		if err == sql.ErrNoRows {
			return dated{}, nil
		}
		return r, err
	})
	return r.ppm, r.date, r.date != "", err
}

// RateRow is one rate of the table.
type RateRow struct {
	Currency string `json:"currency"`
	Date     string `json:"date"`
	RatePpm  int64  `json:"ratePpm"`
	Source   string `json:"source"`
}

// listRates answers GET /api/rates?currency=&from=&to=: the rates known today.
func listRates(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `currency,rate_date,rate_ppm,source`,
		From:    `exchange_rates`,
		Sorts:   map[string]string{"date": "rate_date", "currency": "currency", "rate": "rate_ppm"},
		Sort:    "date", Desc: true, Key: "currency",
	}
	if c.oneOf("currency", rateCurrencies...) {
		l.Where("currency = ?", c.str("currency"))
	}
	c.dateFilter(l, "rate_date")
	l.Where("rate_date <= ?", c.today) // the seed knows tomorrow
	return c.paged(l, func(r *sql.Rows) (any, error) {
		var x RateRow
		err := r.Scan(&x.Currency, &x.Date, &x.RatePpm, &x.Source)
		return x, err
	})
}

// getRateOn answers GET /api/rates/on?currency=&date=: the latest rate on or before the date.
func getRateOn(c *Ctx) (any, error) {
	v := fieldErrors{}
	cur := strings.ToUpper(c.str("currency"))
	if !validCurrency(cur) {
		v.add("currency", c.say("Choose a supported currency.", "Velg en støttet valuta."))
	}
	date := c.str("date")
	if date == "" {
		date = c.today
	} else if !validDate(date) {
		v.add("date", c.say("Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD."))
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	rate, on, found, err := rateOnOrBefore(c.db, cur, date)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, fail(404, "noRate", c.say("No exchange rate is known for that currency on or before the date.", "Ingen valutakurs er kjent for valutaen på eller før datoen."))
	}
	return map[string]any{"currency": cur, "date": date, "rateDate": on, "ratePpm": rate}, nil
}
