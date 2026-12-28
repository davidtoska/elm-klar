package main

import (
	"database/sql"
	"encoding/json"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Plan editing (E5). A price is never rewritten: a change is a new version of the prices and
// tiers with an effective date. A subscription keeps the version it was priced on (its
// price_version) until the version is moved, which takes effect with the next period's invoice.

var planKeyPattern = regexp.MustCompile(`^[a-z][a-z0-9-]{1,23}$`)

var priceCurrencies = []string{"NOK", "EUR", "USD", "SEK", "DKK", "GBP"}

type planPriceIn struct {
	Currency     string `json:"currency"`
	MonthlyMinor int64  `json:"monthlyMinor"`
	AnnualMinor  int64  `json:"annualMinor"`
	SeatMinor    int64  `json:"seatMinor"`
}

type limitIn struct {
	Metric   string `json:"metric"`
	Included int64  `json:"included"`
	HardCap  bool   `json:"hardCap"`
}

func (c *Ctx) loadPlanRow() (*planItem, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	p, err := scanPlan(c.DB.QueryRow(`SELECT `+planColumns+` FROM plans p WHERE p.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return p, err
}

func (c *Ctx) planAnswer(id int64) (any, error) {
	p, err := scanPlan(c.DB.QueryRow(`SELECT `+planColumns+` FROM plans p WHERE p.id=?`, id))
	if err != nil {
		return nil, err
	}
	if err := c.fillPlan(p); err != nil {
		return nil, err
	}
	return p, nil
}

func (c *Ctx) conflictPlan(p *planItem) error {
	cur, err := c.planAnswer(p.ID)
	if err != nil {
		return err
	}
	return &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: cur,
		Message: c.Say("Someone else changed this plan. What you have written is kept.", "Noen andre endret denne planen. Det du har skrevet, er beholdt.")}
}

func (c *Ctx) checkNameText(v *klar.Fields, name, description string) {
	if n := utf8.RuneCountInString(strings.TrimSpace(name)); n < 2 || n > 60 {
		v.Add("name", "The name is 2 to 60 characters.", "Navnet er 2 til 60 tegn.")
	}
	if utf8.RuneCountInString(description) > 300 {
		v.Add("description", "The description is at most 300 characters.", "Beskrivelsen er høyst 300 tegn.")
	}
}

// createPlan: POST /api/plans (plan.manage): a plan with version 1 priced at zero in every
// currency from today; the editor then adds the real prices as a new version.
func createPlan(c *Ctx) (any, error) {
	var in struct {
		Key         string `json:"key"`
		Name        string `json:"name"`
		Description string `json:"description"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Key, in.Name = strings.TrimSpace(in.Key), strings.TrimSpace(in.Name)
	v := c.Fields()
	if !planKeyPattern.MatchString(in.Key) {
		v.Add("key", "The key is 2 to 24 lower-case letters, digits or hyphens, starting with a letter.", "Nøkkelen er 2 til 24 små bokstaver, tall eller bindestreker, og begynner med en bokstav.")
	}
	c.checkNameText(v, in.Name, in.Description)
	if err := v.Err(); err != nil {
		return nil, err
	}
	var taken int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM plans WHERE key=?`, in.Key).Scan(&taken); err != nil {
		return nil, err
	}
	if taken > 0 {
		return nil, c.Invalid("key", "A plan with this key exists.", "Det finnes en plan med denne nøkkelen.")
	}
	res, err := c.DB.Exec(`INSERT INTO plans(key,name,rank,description,public,features) VALUES(?,?,(SELECT COALESCE(MAX(rank),0)+1 FROM plans),?,0,'[]')`, in.Key, in.Name, strings.TrimSpace(in.Description))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	day := dayOf(today(c.Now()))
	for _, cur := range priceCurrencies {
		if _, err := c.DB.Exec(`INSERT INTO plan_prices(plan_id,version,currency,monthly_minor,annual_minor,seat_minor,effective_from) VALUES(?,1,?,0,0,0,?)`, id, cur, day); err != nil {
			return nil, err
		}
	}
	for _, m := range usageMetrics {
		if _, err := c.DB.Exec(`INSERT INTO plan_limits(plan_id,metric,included,hard_cap) VALUES(?,?,0,0)`, id, m); err != nil {
			return nil, err
		}
	}
	if err := c.audit("plan.create", "plan", id, c.User.Name+" created the plan "+in.Name, map[string]any{"key": in.Key}); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.planAnswer(id)
}

// updatePlan: PUT /api/plans/{id} (plan.manage): name, description, limits and features, guarded by
// the version the page read.
func updatePlan(c *Ctx) (any, error) {
	p, err := c.loadPlanRow()
	if err != nil {
		return nil, err
	}
	var in struct {
		Version     int       `json:"version"`
		Name        string    `json:"name"`
		Description string    `json:"description"`
		Limits      []limitIn `json:"limits"`
		Features    []string  `json:"features"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != p.Version {
		return nil, c.conflictPlan(p)
	}
	v := c.Fields()
	c.checkNameText(v, in.Name, in.Description)
	seen := map[string]bool{}
	for _, l := range in.Limits {
		if !oneOf(l.Metric, usageMetrics) || seen[l.Metric] || l.Included < 0 || l.Included > 1_000_000_000_000 {
			v.Add("limits", "Each limit is a known metric once, from 0 to 1 000 000 000 000.", "Hver grense er en kjent måleenhet én gang, fra 0 til 1 000 000 000 000.")
			break
		}
		seen[l.Metric] = true
	}
	if in.Features == nil {
		in.Features = []string{}
	}
	for _, k := range in.Features {
		var n int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM flags WHERE key=?`, k).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			v.Add("features", "Every feature is a flag that exists.", "Hver funksjon er et flagg som finnes.")
			break
		}
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	raw, _ := json.Marshal(in.Features)
	res, err := c.DB.Exec(`UPDATE plans SET name=?,description=?,features=?,version=version+1 WHERE id=? AND version=?`, strings.TrimSpace(in.Name), strings.TrimSpace(in.Description), string(raw), p.ID, p.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.conflictPlan(p)
	}
	for _, l := range in.Limits {
		if _, err := c.DB.Exec(`UPDATE plan_limits SET included=?,hard_cap=? WHERE plan_id=? AND metric=?`, l.Included, boolInt(l.HardCap), p.ID, l.Metric); err != nil {
			return nil, err
		}
	}
	if err := c.audit("plan.update", "plan", p.ID, c.User.Name+" changed the plan "+strings.TrimSpace(in.Name), map[string]any{"key": p.Key}); err != nil {
		return nil, err
	}
	return c.planAnswer(p.ID)
}

// addPrices: POST /api/plans/{id}/prices (plan.manage): a new version of the prices and tiers.
// effectiveFrom defaults to the first day of next month; it is not in the past and later than the
// version before. A price in every currency; tiers ascending, the last of a list open-ended.
func addPrices(c *Ctx) (any, error) {
	p, err := c.loadPlanRow()
	if err != nil {
		return nil, err
	}
	var in struct {
		EffectiveFrom string        `json:"effectiveFrom"`
		Prices        []planPriceIn `json:"prices"`
		Tiers         []planTier    `json:"tiers"`
		Version       int           `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != p.Version {
		return nil, c.conflictPlan(p)
	}
	now := today(c.Now())
	if in.EffectiveFrom == "" {
		in.EffectiveFrom = dayOf(time.Date(now.Year(), now.Month()+1, 1, 0, 0, 0, 0, time.UTC))
	}
	v := c.Fields()
	var last string
	var latest int
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(version),0),COALESCE(MAX(effective_from),'') FROM plan_prices WHERE plan_id=?`, p.ID).Scan(&latest, &last); err != nil {
		return nil, err
	}
	if when, perr := time.Parse("2006-01-02", in.EffectiveFrom); perr != nil || when.Before(now) {
		v.Add("effectiveFrom", "Choose a date that is today or later.", "Velg en dato som er i dag eller senere.")
	} else if in.EffectiveFrom <= last {
		v.Add("effectiveFrom", "The date must be later than the date of the version before ("+last+").", "Datoen må være senere enn datoen til forrige versjon ("+mustDay(last).Format("02.01.2006")+").")
	}
	have := map[string]planPriceIn{}
	for _, x := range in.Prices {
		x.Currency = strings.ToUpper(strings.TrimSpace(x.Currency))
		if !oneOf(x.Currency, priceCurrencies) || x.MonthlyMinor < 0 || x.AnnualMinor < 0 || x.SeatMinor < 0 ||
			x.MonthlyMinor > 100_000_000 || x.AnnualMinor > 1_000_000_000 || x.SeatMinor > 100_000_000 {
			v.Add("prices", "Every price is an amount from 0 up to a limit, in a known currency.", "Hver pris er et beløp fra 0 opp til en grense, i en kjent valuta.")
			break
		}
		have[x.Currency] = x
	}
	if len(have) != len(priceCurrencies) || len(in.Prices) != len(priceCurrencies) {
		v.Add("prices", "Give a price in every currency: "+strings.Join(priceCurrencies, ", ")+".", "Oppgi en pris i hver valuta: "+strings.Join(priceCurrencies, ", ")+".")
	}
	groups, tierProblem := groupTiers(in.Tiers)
	if tierProblem {
		v.Add("tiers", "Tiers rise in order, each limit above the one before, and the last tier of a list has no limit.", "Trinnene stiger i rekkefølge, hver grense over den forrige, og det siste trinnet i en liste har ingen grense.")
	}
	// A list that the version before had must still exist.
	rows, err := c.DB.Query(`SELECT DISTINCT metric,currency FROM plan_tiers WHERE plan_id=? AND version=?`, p.ID, latest)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var m, cur string
		if err := rows.Scan(&m, &cur); err != nil {
			_ = rows.Close()
			return nil, err
		}
		if len(groups[m+"/"+cur]) == 0 && !tierProblem {
			v.Add("tiers", "Every list of usage tiers of the version before is needed again ("+m+", "+cur+").", "Hver liste med bruksnivåer fra forrige versjon trengs igjen ("+m+", "+cur+").")
			tierProblem = true
		}
	}
	_ = rows.Close()
	if err := v.Err(); err != nil {
		return nil, err
	}
	version := latest + 1
	for _, cur := range priceCurrencies {
		x := have[cur]
		if _, err := c.DB.Exec(`INSERT INTO plan_prices(plan_id,version,currency,monthly_minor,annual_minor,seat_minor,effective_from) VALUES(?,?,?,?,?,?,?)`,
			p.ID, version, cur, x.MonthlyMinor, x.AnnualMinor, x.SeatMinor, in.EffectiveFrom); err != nil {
			return nil, err
		}
	}
	for _, t := range in.Tiers {
		if _, err := c.DB.Exec(`INSERT INTO plan_tiers(plan_id,version,metric,currency,up_to,unit_price_micro) VALUES(?,?,?,?,?,?)`,
			p.ID, version, t.Metric, strings.ToUpper(t.Currency), t.UpTo, t.UnitMicro); err != nil {
			return nil, err
		}
	}
	if _, err := c.DB.Exec(`UPDATE plans SET version=version+1 WHERE id=?`, p.ID); err != nil {
		return nil, err
	}
	if err := c.audit("plan.price", "plan", p.ID, c.User.Name+" added price version "+itoa(int64(version))+" of "+p.Name+", from "+in.EffectiveFrom,
		map[string]any{"key": p.Key, "version": version, "effectiveFrom": in.EffectiveFrom}); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.planAnswer(p.ID)
}

// groupTiers sorts tiers into their lists (metric/currency) and reports whether any list breaks the
// rules: a known metric and currency, limits rising, a unit price of zero or more, and only the
// last tier of a list without a limit (which it must have).
func groupTiers(tiers []planTier) (map[string][]planTier, bool) {
	groups := map[string][]planTier{}
	bad := false
	for i := range tiers {
		t := &tiers[i]
		t.Currency = strings.ToUpper(t.Currency)
		if !oneOf(t.Metric, usageMetrics) || !oneOf(t.Currency, priceCurrencies) || t.UnitMicro < 0 || t.UnitMicro > 1_000_000_000 || (t.UpTo != nil && *t.UpTo <= 0) {
			bad = true
		}
		k := t.Metric + "/" + t.Currency
		groups[k] = append(groups[k], *t)
	}
	for _, list := range groups {
		for i, t := range list {
			last := i == len(list)-1
			if last != (t.UpTo == nil) {
				bad = true
			}
			if i > 0 && t.UpTo != nil && list[i-1].UpTo != nil && *t.UpTo <= *list[i-1].UpTo {
				bad = true
			}
		}
	}
	return groups, bad
}

// moveSubscriptions: POST /api/plans/{id}/move-subscriptions (plan.manage): the subscriptions on an
// older price version go to the version in effect at the end of their period, so that their next
// invoice is priced on it. The person types the plan's key to confirm.
func moveSubscriptions(c *Ctx) (any, error) {
	p, err := c.loadPlanRow()
	if err != nil {
		return nil, err
	}
	var in struct {
		Confirm string `json:"confirm"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if strings.TrimSpace(in.Confirm) != p.Key {
		return nil, c.Invalid("confirm", "Type the key of the plan ("+p.Key+") to confirm.", "Skriv nøkkelen til planen ("+p.Key+") for å bekrefte.")
	}
	bk, err := loadBooks(c.DB)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT id,currency,price_version,period_end FROM subscriptions WHERE plan_id=? AND status<>'cancelled'`, p.ID)
	if err != nil {
		return nil, err
	}
	type move struct {
		id      int64
		version int
	}
	var moves []move
	for rows.Next() {
		var id int64
		var cur, end string
		var version int
		if err := rows.Scan(&id, &cur, &version, &end); err != nil {
			_ = rows.Close()
			return nil, err
		}
		day := end
		if t := dayOf(today(c.Now())); day < t {
			day = t
		}
		if to := bk.versionAt(p.ID, cur, day); to > version {
			moves = append(moves, move{id, to})
		}
	}
	_ = rows.Close()
	for _, m := range moves {
		if _, err := c.DB.Exec(`UPDATE subscriptions SET price_version=?,version=version+1 WHERE id=?`, m.version, m.id); err != nil {
			return nil, err
		}
	}
	if len(moves) == 0 {
		c.NoAudit()
	} else if err := c.audit("plan.move", "plan", p.ID, c.User.Name+" moved "+itoa(int64(len(moves)))+" subscriptions of "+p.Name+" to the newest price version", map[string]any{"key": p.Key, "moved": len(moves)}); err != nil {
		return nil, err
	}
	return map[string]any{"moved": len(moves)}, nil
}

// archivePlan: POST /api/plans/{id}/archive (plan.manage): 409 planInUse while any organisation is
// on the plan or has it scheduled.
func archivePlan(c *Ctx) (any, error) {
	p, err := c.loadPlanRow()
	if err != nil {
		return nil, err
	}
	if p.ArchivedAt != nil {
		return c.planAnswer(p.ID)
	}
	var n int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM subscriptions WHERE (plan_id=? OR pending_plan_id=?) AND status<>'cancelled'`, p.ID, p.ID).Scan(&n); err != nil {
		return nil, err
	}
	if n > 0 {
		return nil, c.Fail(409, "planInUse", "Organisations are still on this plan. Move them to another plan first.", "Organisasjoner er fortsatt på denne planen. Flytt dem til en annen plan først.")
	}
	if _, err := c.DB.Exec(`UPDATE plans SET archived_at=?,public=0,version=version+1 WHERE id=?`, stamp(c.Now()), p.ID); err != nil {
		return nil, err
	}
	if err := c.audit("plan.archive", "plan", p.ID, c.User.Name+" archived the plan "+p.Name, map[string]any{"key": p.Key}); err != nil {
		return nil, err
	}
	return c.planAnswer(p.ID)
}
