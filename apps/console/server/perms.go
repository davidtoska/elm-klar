package main

import "strings"

// Platform permissions (staff only, 23) and the five fixed staff roles (section 2).
var platformPermissions = []string{
	"tenant.read", "tenant.create", "tenant.update", "tenant.transition",
	"staff.read", "staff.manage", "plan.read", "plan.manage",
	"flag.read", "flag.write", "flag.publish", "invoice.read", "invoice.manage",
	"subscription.manage", "billing.run", "report.read", "audit.read", "audit.export",
	"impersonate.start", "impersonate.write", "delivery.read", "delivery.resend", "platform.settings",
}

var staffRoles = []string{"admin", "support", "billing", "engineer", "viewer"}

var staffPlatform = map[string][]string{
	"admin": platformPermissions,
	"support": {"tenant.read", "tenant.update", "staff.read", "plan.read", "flag.read", "invoice.read",
		"report.read", "audit.read", "impersonate.start", "delivery.read", "delivery.resend"},
	"billing": {"tenant.read", "staff.read", "plan.read", "plan.manage", "flag.read", "invoice.read",
		"invoice.manage", "subscription.manage", "billing.run", "report.read", "audit.read", "delivery.read"},
	"engineer": {"tenant.read", "staff.read", "plan.read", "flag.read", "flag.write", "flag.publish",
		"invoice.read", "report.read", "audit.read", "delivery.read", "delivery.resend"},
	"viewer": {"tenant.read", "staff.read", "plan.read", "flag.read", "invoice.read", "report.read",
		"audit.read", "delivery.read"},
}

// permGroup is one group of the tenant permission catalogue (a block of the matrix).
type permGroup struct {
	Key         string   `json:"key"`
	Permissions []string `json:"permissions"`
}

// Tenant permissions (31), in the order the PermissionMatrix shows them.
var tenantGroups = []permGroup{
	{"organisation", []string{"org.read", "org.update", "org.audit"}},
	{"members", []string{"member.read", "member.invite", "member.update", "member.deactivate", "invitation.resend", "invitation.revoke"}},
	{"roles", []string{"role.read", "role.manage"}},
	{"security", []string{"security.read", "security.manage", "sso.manage", "domain.manage", "session.revoke"}},
	{"apiKeys", []string{"apikey.read", "apikey.create", "apikey.rotate", "apikey.revoke"}},
	{"webhooks", []string{"webhook.read", "webhook.manage", "webhook.secret", "webhook.resend"}},
	{"usage", []string{"usage.read", "usage.export"}},
	{"billing", []string{"billing.read", "billing.invoices", "billing.changePlan", "billing.cancel"}},
	{"features", []string{"entitlement.read"}},
}

func allTenantPermissions() []string {
	out := []string{}
	for _, g := range tenantGroups {
		out = append(out, g.Permissions...)
	}
	return out
}

func isTenantPermission(p string) bool {
	for _, q := range allTenantPermissions() {
		if q == p {
			return true
		}
	}
	return false
}

func isPlatformPermission(p string) bool {
	for _, q := range platformPermissions {
		if q == p {
			return true
		}
	}
	return false
}

func without(list []string, drop ...string) []string {
	out := []string{}
outer:
	for _, p := range list {
		for _, d := range drop {
			if p == d {
				continue outer
			}
		}
		out = append(out, p)
	}
	return out
}

func readsOf(list []string) []string {
	out := []string{}
	for _, p := range list {
		if strings.HasSuffix(p, ".read") {
			out = append(out, p)
		}
	}
	return out
}

func withPrefix(list []string, prefix string) []string {
	out := []string{}
	for _, p := range list {
		if strings.HasPrefix(p, prefix) {
			out = append(out, p)
		}
	}
	return out
}

// systemRole is one of the five roles every tenant shares; the ids are 1 to 5.
type systemRole struct {
	ID          int64
	Key, Name   string
	Description string
	Permissions []string
}

func systemRoles() []systemRole {
	all := allTenantPermissions()
	reads := readsOf(all)
	dev := append(append(append([]string{}, reads...), withPrefix(all, "apikey.")...), withPrefix(all, "webhook.")...)
	bill := append(append([]string{}, reads...), withPrefix(all, "billing.")...)
	return []systemRole{
		{1, "owner", "Owner", "Everything, including closing the organisation.", all},
		{2, "admin", "Admin", "Everything except cancelling the subscription and single sign-on.", without(all, "billing.cancel", "sso.manage")},
		{3, "developer", "Developer", "Read access, API keys and webhooks.", uniq(dev, all)},
		{4, "billing", "Billing", "Read access and the billing pages.", uniq(bill, all)},
		{5, "member", "Member", "Read-only access.", reads},
	}
}

// uniq keeps the catalogue order and drops duplicates.
func uniq(list, order []string) []string {
	have := map[string]bool{}
	for _, p := range list {
		have[p] = true
	}
	out := []string{}
	for _, p := range order {
		if have[p] {
			out = append(out, p)
		}
	}
	return out
}

// staffTenantPerms is the fixed map from staff role to tenant permissions (section 2).
func staffTenantPerms(role string) []string {
	all := allTenantPermissions()
	reads := readsOf(all)
	switch role {
	case "admin":
		return all
	case "support":
		return without(all, "apikey.create", "billing.changePlan", "billing.cancel", "security.manage")
	case "billing":
		return uniq(append(append([]string{}, reads...), withPrefix(all, "billing.")...), all)
	case "engineer":
		return uniq(append(append(append([]string{}, reads...), withPrefix(all, "webhook.")...), "apikey.read"), all)
	case "viewer":
		return reads
	}
	return nil
}

func setOf(list []string) map[string]bool {
	m := make(map[string]bool, len(list))
	for _, p := range list {
		m[p] = true
	}
	return m
}
