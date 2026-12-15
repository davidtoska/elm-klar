package main

import (
	"database/sql"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"time"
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
	slug := strings.ToLower(c.str("slug"))
	var taken int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE slug=?`, slug).Scan(&taken); err != nil {
		return nil, err
	}
	from := slug
	if from == "" {
		from = c.str("name")
	}
	suggestion, err := slugSuggestion(c.db, from)
	if err != nil {
		return nil, err
	}
	return map[string]any{"available": slugPattern.MatchString(slug) && taken == 0, "suggestion": suggestion}, nil
}

// createTenant: POST /api/tenants (tenant.create). The tenant and its owner invitation are
// written in the request's one transaction; any refusal leaves nothing behind.
func createTenant(c *Ctx) (any, error) {
	var in createInput
	if err := c.decode(&in); err != nil {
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
	v := fieldErrors{}
	if p, ok := checked.(*Problem); ok {
		for k, m := range p.Fields {
			v[k] = m
		}
	}
	if !slugPattern.MatchString(in.Slug) {
		v.add("slug", c.say("Use 3 to 40 characters: a-z, 0-9 and dashes.", "Bruk 3 til 40 tegn: a-z, 0-9 og bindestrek."))
	} else {
		var taken int
		if err := c.db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE slug=?`, in.Slug).Scan(&taken); err != nil {
			return nil, err
		}
		if taken > 0 {
			v.add("slug", c.say("This short name is taken.", "Dette kortnavnet er opptatt."))
		}
	}
	if utf8.RuneCountInString(in.Industry) > 60 {
		v.add("industry", c.say("At most 60 characters.", "Høyst 60 tegn."))
	}
	if in.Country == "NO" && in.Currency != "NOK" {
		v.add("currency", c.say("A tenant in Norway is billed in NOK.", "En kunde i Norge faktureres i NOK."))
	} else if !oneOf(in.Currency, currencyCodes) {
		v.add("currency", c.say("Choose a currency from the list.", "Velg en valuta fra listen."))
	}
	if in.Interval != "month" && in.Interval != "year" {
		v.add("interval", c.say("Choose monthly or yearly billing.", "Velg månedlig eller årlig fakturering."))
	}
	if in.Seats < 1 || in.Seats > 100000 {
		v.add("seats", c.say("Seats must be 1 or more.", "Plasser må være 1 eller flere."))
	}
	if in.TrialDays < 0 || in.TrialDays > 60 {
		v.add("trialDays", c.say("Trial days are 0 to 60.", "Prøvedager er 0 til 60."))
	}
	var planID int64
	var archived sql.NullString
	err := c.db.QueryRow(`SELECT id, archived_at FROM plans WHERE key=?`, in.PlanKey).Scan(&planID, &archived)
	switch {
	case err == sql.ErrNoRows || err == nil && archived.Valid:
		v.add("planKey", c.say("Choose a plan from the list.", "Velg en plan fra listen."))
	case err != nil:
		return nil, err
	case oneOf(in.Currency, currencyCodes):
		var n int
		if err := c.db.QueryRow(`SELECT COUNT(*) FROM plan_prices WHERE plan_id=? AND currency=?`, planID, in.Currency).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			v.add("planKey", c.say("This plan has no price in that currency.", "Denne planen har ingen pris i den valutaen."))
		}
	}
	if n := utf8.RuneCountInString(in.OwnerName); n < 1 || n > 120 {
		v.add("ownerName", c.say("Enter the owner's name.", "Skriv inn eierens navn."))
	}
	if a, err := mail.ParseAddress(in.OwnerEmail); err != nil || a.Address != in.OwnerEmail || len(in.OwnerEmail) > 200 {
		v.add("ownerEmail", c.say("Enter a valid email address.", "Skriv inn en gyldig e-postadresse."))
	} else {
		var used int
		if err := c.db.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE email=?) + (SELECT COUNT(*) FROM invitations WHERE email=? COLLATE NOCASE AND status='pending')`, in.OwnerEmail, in.OwnerEmail).Scan(&used); err != nil {
			return nil, err
		}
		if used > 0 {
			v.add("ownerEmail", c.say("This address already has an account.", "Denne adressen har allerede en konto."))
		}
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	now := c.now()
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
	res, err := c.db.Exec(`INSERT INTO tenants(slug,name,org_number,vat_id,country,address_line,postal_code,city,region,industry,status,plan_key,currency,seats,tags,billing_email,timezone,theme,created_at,last_activity_at,trial_ends_at)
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
	if err := applySubscription(c.db, id, now); err != nil {
		return nil, err
	}
	token := newToken()
	if _, err := c.db.Exec(`INSERT INTO invitations(tenant_id,email,role_id,status,token_hash,invited_by,invited_by_name,created_at,expires_at)
VALUES(?,?,1,'pending',?,?,?,?,?)`, id, in.OwnerEmail, tokenHash(token), c.user.ID, c.user.Name, stamp(now), stamp(now.Add(invitationDays*24*time.Hour))); err != nil {
		return nil, err
	}
	c.tenantID = id
	if err := c.audit("tenant.create", "tenant", id, c.user.Name+" created "+in.Name,
		map[string]any{"slug": in.Slug, "planKey": in.PlanKey, "interval": in.Interval, "seats": in.Seats, "trialDays": in.TrialDays,
			"currency": in.Currency, "ownerEmail": in.OwnerEmail}); err != nil {
		return nil, err
	}
	c.status = 201
	return map[string]any{"id": id, "slug": in.Slug, "name": in.Name, "status": status, "ownerEmail": in.OwnerEmail,
		"acceptLink": "/invite/" + token}, nil
}
