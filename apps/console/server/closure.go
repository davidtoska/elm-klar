package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// A closed organisation (cancelled or pendingDeletion, section 3): its members reach the closed
// page, three downloads and Restore; every other tenant route is 409 tenantClosed (auth.go).

func requireClosed(c *Ctx) error {
	if !c.User.closedTenant() {
		return c.Fail(409, "notClosed", "This organisation is not closed.", "Organisasjonen er ikke stengt.")
	}
	return nil
}

func closureMembers(c *Ctx) (any, error) {
	if err := requireClosed(c); err != nil {
		return nil, err
	}
	return exportMembers(c)
}

func closureInvoices(c *Ctx) (any, error) {
	if err := requireClosed(c); err != nil {
		return nil, err
	}
	return exportInvoices(c)
}

func closureAudit(c *Ctx) (any, error) {
	if err := requireClosed(c); err != nil {
		return nil, err
	}
	return exportTenantAudit(c)
}

// restoreTenant: POST T/restore (billing.cancel). The organisation is active again and a new
// period starts today.
func restoreTenant(c *Ctx) (any, error) {
	if err := requireClosed(c); err != nil {
		return nil, c.Fail(409, "cannotRestore", "Only a closed organisation can be restored.", "Bare en stengt organisasjon kan gjenopprettes.")
	}
	var name, status string
	if err := c.DB.QueryRow(`SELECT name,status FROM tenants WHERE id=?`, c.Tenant()).Scan(&name, &status); err != nil {
		return nil, err
	}
	now := c.Now()
	day := today(now)
	var interval string
	if err := c.DB.QueryRow(`SELECT interval FROM subscriptions WHERE tenant_id=?`, c.Tenant()).Scan(&interval); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	step := 1
	if interval == "year" {
		step = 12
	}
	if _, err := c.DB.Exec(`UPDATE tenants SET status='active',suspended_at=NULL,suspended_cause=NULL,suspended_reason='',suspended_by_name='',closed_at=NULL,delete_after=NULL,version=version+1 WHERE id=?`, c.Tenant()); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`UPDATE subscriptions SET status='active',period_start=?,period_end=?,cancel_at_period_end=0,pending_plan_id=NULL,pending_seats=NULL,pending_interval=NULL,pending_from=NULL,version=version+1 WHERE tenant_id=?`,
		dayOf(day), dayOf(addMonthsClamped(day, step)), c.Tenant()); err != nil {
		return nil, err
	}
	if err := applySubscription(c.DB, c.Tenant(), now); err != nil {
		return nil, err
	}
	if err := c.auditIn(c.Tenant(), "tenant.restore", "tenant", c.Tenant(), c.User.Name+": restore "+name, changes(change{Field: "status", From: status, To: "active"})); err != nil {
		return nil, err
	}
	return map[string]any{"id": c.Tenant(), "status": "active"}, nil
}

// extendOne gives one trial more days. It answers a result code for the bulk form: "" is done.
func extendOne(c *Ctx, id int64, days int, reason string) (string, error) {
	var status string
	var ends sql.NullString
	var used int
	err := c.DB.QueryRow(`SELECT status,trial_ends_at,trial_extensions FROM tenants WHERE id=?`, id).Scan(&status, &ends, &used)
	if err == sql.ErrNoRows {
		return "notFound", nil
	}
	if err != nil {
		return "", err
	}
	if status != "trial" {
		return "notInTrial", nil
	}
	if used >= 2 {
		return "trialLimit", nil
	}
	end := c.Now()
	if t, e := time.Parse(time.RFC3339, ends.String); e == nil && t.After(end) {
		end = t
	}
	end = end.AddDate(0, 0, days)
	if _, err := c.DB.Exec(`UPDATE tenants SET trial_ends_at=?,trial_extensions=trial_extensions+1,version=version+1 WHERE id=?`, stamp(end), id); err != nil {
		return "", err
	}
	if _, err := c.DB.Exec(`UPDATE subscriptions SET period_end=?,version=version+1 WHERE tenant_id=? AND status='trialing'`, dayOf(end.UTC()), id); err != nil {
		return "", err
	}
	return "", c.auditIn(id, "subscription.extendTrial", "tenant", id, c.User.Name+" extended the trial by "+strconv.Itoa(days)+" days ("+reason+")",
		map[string]any{"days": days, "reason": reason, "extension": used + 1})
}

func (c *Ctx) trialInput(days int, reason string) (string, error) {
	v := c.Fields()
	if days < 1 || days > 30 {
		v.Add("days", "Give 1 to 30 days.", "Oppgi 1 til 30 dager.")
	}
	reason = strings.TrimSpace(reason)
	if utf8.RuneCountInString(reason) < 10 {
		v.Add("reason", "Give a reason of at least 10 characters.", "Oppgi en begrunnelse på minst 10 tegn.")
	}
	return reason, v.Err()
}

// extendTrial: POST /api/tenants/{id}/subscription/extend-trial (subscription.manage).
func extendTrial(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Days   int    `json:"days"`
		Reason string `json:"reason"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	reason, err := c.trialInput(in.Days, in.Reason)
	if err != nil {
		return nil, err
	}
	code, err := extendOne(c, id, in.Days, reason)
	if err != nil {
		return nil, err
	}
	switch code {
	case "notFound":
		return nil, c.NotFound()
	case "notInTrial":
		return nil, c.Fail(409, "invalidTransition", "Only an organisation in trial can have its trial extended.", "Bare en organisasjon i prøveperiode kan få forlenget prøven.")
	case "trialLimit":
		return nil, c.Fail(409, "trialLimit", "A trial can be extended twice at most.", "En prøveperiode kan forlenges høyst to ganger.")
	}
	var ends sql.NullString
	var used int
	if err := c.DB.QueryRow(`SELECT trial_ends_at,trial_extensions FROM tenants WHERE id=?`, id).Scan(&ends, &used); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "trialEndsAt": moment(ends.String), "trialExtensions": used}, nil
}

// extendTrials: POST /api/tenants/extend-trials (subscription.manage). A tenants-list target,
// days and a reason; the tenants not in trial or at the limit are skipped and reported.
func extendTrials(c *Ctx) (any, error) {
	var in struct {
		bulkBody
		Days   int    `json:"days"`
		Reason string `json:"reason"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	reason, err := c.trialInput(in.Days, in.Reason)
	if err != nil {
		return nil, err
	}
	ids, err := bulkTarget(c, in.bulkBody, tenantList, 500)
	if err != nil {
		return nil, err
	}
	results := []map[string]any{}
	done := 0
	for _, id := range ids {
		code, err := extendOne(c, id, in.Days, reason)
		if err != nil {
			return nil, err
		}
		if code == "" {
			done++
			results = append(results, map[string]any{"id": id, "ok": true})
		} else {
			results = append(results, map[string]any{"id": id, "ok": false, "code": code})
		}
	}
	return map[string]any{"results": results, "extended": done, "skipped": len(ids) - done, "total": len(ids)}, nil
}
