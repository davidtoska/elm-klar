package main

import (
	"database/sql"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"
)

var slugPattern = regexp.MustCompile(`^[a-z0-9-]{3,40}$`)

var currencyCodes = []string{"NOK", "EUR", "USD", "SEK", "DKK", "GBP"}

// invitationDays is how long an owner invitation lives.
const invitationDays = 14

// createInput is the body of POST /api/tenants: the organisation as the edit form knows it,
// plus what only a new tenant has (slug, plan, seats, trial and the first owner).
type createInput struct {
	tenantInput
	Slug       string `json:"slug"`
	Industry   string `json:"industry"`
	PlanKey    string `json:"planKey"`
	Interval   string `json:"interval"`
	Currency   string `json:"currency"`
	Seats      int    `json:"seats"`
	TrialDays  int    `json:"trialDays"`
	OwnerName  string `json:"ownerName"`
	OwnerEmail string `json:"ownerEmail"`
}

// slugSuggestion turns a name into a slug that is free: letters and digits, dashes between
// words, a number added when the slug is taken.
func slugSuggestion(db DB, name string) (string, error) {
	var b strings.Builder
	dash := true
	for _, r := range strings.ToLower(name) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
			dash = false
		case r == 'æ' || r == 'ø' || r == 'å':
			b.WriteString(map[rune]string{'æ': "ae", 'ø': "o", 'å': "a"}[r])
			dash = false
		default:
			if !dash {
				b.WriteByte('-')
				dash = true
			}
		}
	}
	base := strings.Trim(b.String(), "-")
	if len(base) > 34 {
		base = strings.Trim(base[:34], "-")
	}
	for len(base) < 3 {
		base += "x"
	}
	slug := base
	for n := 2; n < 1000; n++ {
		var taken int
		if err := db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE slug=?`, slug).Scan(&taken); err != nil {
			return "", err
		}
		if taken == 0 {
			return slug, nil
		}
		slug = base + "-" + strconv.Itoa(n)
	}
	return slug, nil
}

// slugAvailable: GET /api/tenants/slug-available?slug=&name= (tenant.create).
func slugAvailable(c *Ctx) (any, error) {
	slug := strings.ToLower(c.Param("slug"))
	var taken int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants WHERE slug=?`, slug).Scan(&taken); err != nil {
		return nil, err
	}
	from := slug
	if from == "" {
		from = c.Param("name")
	}
	suggestion, err := slugSuggestion(c.DB, from)
	if err != nil {
		return nil, err
	}
	return map[string]any{"available": slugPattern.MatchString(slug) && taken == 0, "suggestion": suggestion}, nil
}

// createTenant: POST /api/tenants (tenant.create). The tenant and its owner invitation are
// written in the request's one transaction; any refusal leaves nothing behind.
func createTenant(c *Ctx) (any, error) {
	var in createInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Slug = strings.ToLower(strings.TrimSpace(in.Slug))
	in.OwnerName, in.OwnerEmail = strings.TrimSpace(in.OwnerName), strings.TrimSpace(in.OwnerEmail)
	in.Industry = strings.TrimSpace(in.Industry)
	if in.BillingEmail == "" {
		in.BillingEmail = in.OwnerEmail
	}
	if in.Timezone == "" {
		in.Timezone = "Europe/Oslo"
	}
	checked := in.tenantInput.check(c)
	v := c.Fields()
	if p, ok := checked.(*Problem); ok {
		for k, m := range p.Fields {
			v.Add(k, m, m)
		}
	}
	if !slugPattern.MatchString(in.Slug) {
		v.Add("slug", "Use 3 to 40 characters: a-z, 0-9 and dashes.", "Bruk 3 til 40 tegn: a-z, 0-9 og bindestrek.")
	} else {
		var taken int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants WHERE slug=?`, in.Slug).Scan(&taken); err != nil {
			return nil, err
		}
		if taken > 0 {
			v.Add("slug", "This short name is taken.", "Dette kortnavnet er opptatt.")
		}
	}
	if utf8.RuneCountInString(in.Industry) > 60 {
		v.Add("industry", "At most 60 characters.", "Høyst 60 tegn.")
	}
	if in.Country == "NO" && in.Currency != "NOK" {
		v.Add("currency", "A tenant in Norway is billed in NOK.", "En kunde i Norge faktureres i NOK.")
	} else if !oneOf(in.Currency, currencyCodes) {
		v.Add("currency", "Choose a currency from the list.", "Velg en valuta fra listen.")
	}
	if in.Interval != "month" && in.Interval != "year" {
		v.Add("interval", "Choose monthly or yearly billing.", "Velg månedlig eller årlig fakturering.")
	}
	if in.Seats < 1 || in.Seats > 100000 {
		v.Add("seats", "Seats must be 1 or more.", "Plasser må være 1 eller flere.")
	}
	if in.TrialDays < 0 || in.TrialDays > 60 {
		v.Add("trialDays", "Trial days are 0 to 60.", "Prøvedager er 0 til 60.")
	}
	var planID int64
	var archived sql.NullString
	err := c.DB.QueryRow(`SELECT id, archived_at FROM plans WHERE key=?`, in.PlanKey).Scan(&planID, &archived)
	switch {
	case err == sql.ErrNoRows || err == nil && archived.Valid:
		v.Add("planKey", "Choose a plan from the list.", "Velg en plan fra listen.")
	case err != nil:
		return nil, err
	case oneOf(in.Currency, currencyCodes):
		var n int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM plan_prices WHERE plan_id=? AND currency=?`, planID, in.Currency).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			v.Add("planKey", "This plan has no price in that currency.", "Denne planen har ingen pris i den valutaen.")
		}
	}
	if n := utf8.RuneCountInString(in.OwnerName); n < 1 || n > 120 {
		v.Add("ownerName", "Enter the owner's name.", "Skriv inn eierens navn.")
	}
	if a, err := mail.ParseAddress(in.OwnerEmail); err != nil || a.Address != in.OwnerEmail || len(in.OwnerEmail) > 200 {
		v.Add("ownerEmail", "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
	} else {
		var used int
		if err := c.DB.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE email=?) + (SELECT COUNT(*) FROM invitations WHERE email=? COLLATE NOCASE AND status='pending')`, in.OwnerEmail, in.OwnerEmail).Scan(&used); err != nil {
			return nil, err
		}
		if used > 0 {
			v.Add("ownerEmail", "This address already has an account.", "Denne adressen har allerede en konto.")
		}
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	now := c.Now()
	region := "eu"
	if in.Country == "US" {
		region = "us"
	}
	status, trialEnds := "active", any(nil)
	if in.TrialDays > 0 {
		status, trialEnds = "trial", stamp(now.AddDate(0, 0, in.TrialDays))
	}
	var themeArg any
	if in.Theme != nil {
		themeArg = *in.Theme
	}
	res, err := c.DB.Exec(`INSERT INTO tenants(slug,name,org_number,vat_id,country,address_line,postal_code,city,region,industry,status,plan_key,currency,seats,tags,billing_email,timezone,theme,created_at,last_activity_at,trial_ends_at)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		in.Slug, in.Name, in.OrgNumber, in.VatID, in.Country, in.AddressLine, in.PostalCode, in.City, region, in.Industry, status, in.PlanKey,
		in.Currency, in.Seats, storedTags(in.Tags), in.BillingEmail, in.Timezone, themeArg, stamp(now), stamp(now), trialEnds)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	subStart := today(now)
	firstEnd := periodAfter(subStart, in.Interval)
	subEnd := firstEnd
	if trialEnds != nil {
		subEnd = today(now.AddDate(0, 0, in.TrialDays))
	}
	subStatus, method := "active", "none"
	if in.TrialDays > 0 {
		subStatus = "trialing"
	}
	bk, err := loadBooks(c.DB)
	if err != nil {
		return nil, err
	}
	version := bk.versionAt(planID, in.Currency, dayOf(subStart))
	if _, err := c.DB.Exec(`INSERT INTO security_policies(tenant_id) VALUES(?)`, id); err != nil {
		return nil, err
	}
	sub, err := c.DB.Exec(`INSERT INTO subscriptions(tenant_id,plan_id,price_version,interval,currency,seats,status,period_start,period_end,payment_method) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		id, planID, version, in.Interval, in.Currency, in.Seats, subStatus, dayOf(subStart), dayOf(subEnd), method)
	if err != nil {
		return nil, err
	}
	subID, err := sub.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err := applySubscription(c.DB, id, now); err != nil {
		return nil, err
	}
	estimate := priceInvoice(bk, subTerms{PlanKey: in.PlanKey, PlanID: planID, Version: version, Interval: in.Interval, Currency: in.Currency, Seats: in.Seats, Country: in.Country, VatID: in.VatID},
		subStart, firstEnd, subStart.Format("2006-01"), nil, 0)
	// Plan and seats are billed in advance: without a trial the first period starts now, and its
	// invoice is the one the Review step showed.
	invoiceNumber := ""
	if in.TrialDays == 0 {
		if _, invoiceNumber, err = issuePeriodInvoice(c.DB, now, dueSub{ID: subID, Tenant: id, Currency: in.Currency, Method: method}, estimate, subStart, firstEnd); err != nil {
			return nil, err
		}
	}
	_, token, err := c.newInvitation(id, in.OwnerEmail, ownerRoleID, invitationDays)
	if err != nil {
		return nil, err
	}
	if err := c.auditIn(id, "tenant.create", "tenant", id, c.User.Name+" created "+in.Name,
		map[string]any{"slug": in.Slug, "planKey": in.PlanKey, "interval": in.Interval, "seats": in.Seats, "trialDays": in.TrialDays,
			"currency": in.Currency, "ownerEmail": in.OwnerEmail, "invoice": invoiceNumber}); err != nil {
		return nil, err
	}
	c.Status = 201
	c.NoReplay() // the owner's link is a secret, and only its hash is kept: a repeated request is a 409 alreadyDone
	return map[string]any{"id": id, "slug": in.Slug, "name": in.Name, "status": status, "ownerEmail": in.OwnerEmail,
		"acceptLink": "/invite/" + token, "invoiceNumber": invoiceNumber, "firstInvoice": invoiceBody(estimate, in.Currency, dayOf(subStart), dayOf(firstEnd), dayOf(subStart))}, nil
}
