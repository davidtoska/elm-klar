package main

// route is one row of the route table. kind is read (GET), write (a change: key,
// transaction, audit) or query (a POST that only reads, or that makes its own session:
// accepting an invitation, the demo switch). scope is platform, tenant, signedIn or open
// (section 2). A tenant pattern contains {tenant}. closedOK lets a member reach a closed
// tenant; impOK allows the route in every impersonation mode (Stop).
type route struct {
	kind       string
	method     string
	pattern    string
	scope      string
	permission string
	closedOK   bool
	impOK      bool
	handler    handler
}

// routeTable lists every route of this slice. Later slices add rows at the end of their area.
func routeTable(demo bool) []route {
	rows := []route{
		{kind: "write", method: "PUT", pattern: "/api/preferences", scope: "signedIn", handler: putPreferences},
		{kind: "write", method: "PUT", pattern: "/api/profile", scope: "signedIn", handler: putProfile},
		{kind: "read", method: "GET", pattern: "/api/profile/sessions", scope: "signedIn", handler: listOwnSessions},
		{kind: "write", method: "DELETE", pattern: "/api/profile/sessions/{id}", scope: "signedIn", handler: revokeOwnSession},
		{kind: "read", method: "GET", pattern: "/api/dashboard/{tile}", scope: "platform", permission: "report.read", handler: getDashboardTile},
		{kind: "read", method: "GET", pattern: "/api/permissions", scope: "signedIn", handler: getPermissions},
		{kind: "read", method: "GET", pattern: "/api/plans", scope: "signedIn", handler: listPlans},
		{kind: "read", method: "GET", pattern: "/api/plans/{id}", scope: "signedIn", handler: getPlan},
		{kind: "read", method: "GET", pattern: "/api/tenants", scope: "platform", permission: "tenant.read", handler: listTenants},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}", scope: "tenant", permission: "org.read", closedOK: true, handler: getTenant},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}", scope: "tenant", permission: "org.update", handler: putTenant},
		{kind: "read", method: "GET", pattern: "/api/tenants/export.csv", scope: "platform", permission: "tenant.read", handler: exportTenants},
		{kind: "read", method: "GET", pattern: "/api/tenants/tags", scope: "platform", permission: "tenant.read", handler: tenantTags},
		{kind: "write", method: "POST", pattern: "/api/tenants/bulk", scope: "platform", permission: "tenant.update", handler: bulkTenants},
		{kind: "write", method: "POST", pattern: "/api/tenants/{id}/transition", scope: "platform", permission: "tenant.transition", handler: transitionTenant},
		{kind: "read", method: "GET", pattern: "/api/saved-views/{list}", scope: "signedIn", handler: getSavedViews},
		{kind: "write", method: "PUT", pattern: "/api/saved-views/{list}", scope: "signedIn", handler: putSavedViews},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/members", scope: "tenant", permission: "member.read", handler: listMembers},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/members/{id}", scope: "tenant", permission: "member.read", handler: getMember},
		{kind: "write", method: "POST", pattern: "/api/tenants", scope: "platform", permission: "tenant.create", handler: createTenant},
		{kind: "read", method: "GET", pattern: "/api/tenants/slug-available", scope: "platform", permission: "tenant.create", handler: slugAvailable},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/members/export.csv", scope: "tenant", permission: "member.read", handler: exportMembers},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/members/roles", scope: "tenant", permission: "member.read", handler: memberRoles},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}/members/{id}", scope: "tenant", permission: "member.update", handler: putMember},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/members/{id}/deactivate", scope: "tenant", permission: "member.deactivate", handler: deactivateMember},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/members/{id}/reactivate", scope: "tenant", permission: "member.update", handler: reactivateMember},
		{kind: "write", method: "DELETE", pattern: "/api/tenants/{tenant}/members/{id}/sessions", scope: "tenant", permission: "session.revoke", handler: revokeMemberSessions},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/members/bulk", scope: "tenant", permission: "member.read", handler: bulkMembers},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/invitations", scope: "tenant", permission: "member.read", handler: listInvitations},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/invitations/options", scope: "tenant", permission: "member.invite", handler: invitationOptions},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/invitations", scope: "tenant", permission: "member.invite", handler: createInvitations},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/invitations/{id}/resend", scope: "tenant", permission: "invitation.resend", handler: resendInvitation},
		{kind: "write", method: "DELETE", pattern: "/api/tenants/{tenant}/invitations/{id}", scope: "tenant", permission: "invitation.revoke", handler: revokeInvitation},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/invitations/{id}/restore", scope: "tenant", permission: "invitation.revoke", handler: restoreInvitation},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/members/options", scope: "tenant", permission: "member.read", handler: memberOptions},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/roles", scope: "tenant", permission: "role.read", handler: listRoles},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/roles/matrix", scope: "tenant", permission: "role.read", handler: getMatrix},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}/roles/matrix", scope: "tenant", permission: "role.manage", handler: putMatrix},
		{kind: "query", method: "POST", pattern: "/api/tenants/{tenant}/roles/matrix/impact", scope: "tenant", permission: "role.manage", handler: matrixImpact},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/roles/{id}", scope: "tenant", permission: "role.read", handler: getRole},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/roles", scope: "tenant", permission: "role.manage", handler: createRole},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}/roles/{id}", scope: "tenant", permission: "role.manage", handler: putRole},
		{kind: "write", method: "DELETE", pattern: "/api/tenants/{tenant}/roles/{id}", scope: "tenant", permission: "role.manage", handler: deleteRole},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/support-access", scope: "tenant", permission: "security.read", handler: getSupportAccess},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}/support-access", scope: "tenant", permission: "security.manage", handler: putSupportAccess},
		{kind: "write", method: "POST", pattern: "/api/impersonations", scope: "platform", permission: "impersonate.start", handler: startImpersonation},
		{kind: "write", method: "DELETE", pattern: "/api/impersonations/current", scope: "signedIn", impOK: true, handler: stopImpersonation},
		{kind: "read", method: "GET", pattern: "/api/impersonations", scope: "platform", permission: "audit.read", handler: listImpersonations},
		{kind: "read", method: "GET", pattern: "/api/impersonations/{id}", scope: "platform", permission: "audit.read", handler: getImpersonation},
		{kind: "write", method: "POST", pattern: "/api/impersonations/{id}/end", scope: "platform", permission: "impersonate.start", handler: endImpersonationByStaff},
		{kind: "read", method: "GET", pattern: "/api/audit", scope: "platform", permission: "audit.read", handler: listAudit},
		{kind: "read", method: "GET", pattern: "/api/audit/export.csv", scope: "platform", permission: "audit.export", handler: exportAudit},
		{kind: "read", method: "GET", pattern: "/api/audit/{id}", scope: "platform", permission: "audit.read", handler: getAudit},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/audit", scope: "tenant", permission: "org.audit", handler: listTenantAudit},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/audit/export.csv", scope: "tenant", permission: "org.audit", handler: exportTenantAudit},
		{kind: "read", method: "GET", pattern: "/api/changes", scope: "signedIn", handler: getChanges},
		{kind: "read", method: "GET", pattern: "/api/notifications", scope: "signedIn", handler: listNotifications},
		{kind: "write", method: "POST", pattern: "/api/notifications/read", scope: "signedIn", handler: readNotifications},
		{kind: "read", method: "GET", pattern: "/api/search", scope: "signedIn", handler: search},
		{kind: "read", method: "GET", pattern: "/api/invitations/accept/{token}", scope: "open", handler: acceptInfo},
		{kind: "query", method: "POST", pattern: "/api/invitations/accept/{token}", scope: "open", handler: acceptInvitation},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/api-keys", scope: "tenant", permission: "apikey.read", handler: listKeys},
		{kind: "query", method: "POST", pattern: "/api/tenants/{tenant}/api-keys/check", scope: "tenant", permission: "apikey.read", handler: checkKey},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/api-keys/{id}", scope: "tenant", permission: "apikey.read", handler: getKey},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/api-keys", scope: "tenant", permission: "apikey.create", handler: createKey},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}/api-keys/{id}", scope: "tenant", permission: "apikey.create", handler: putKey},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/api-keys/{id}/rotate", scope: "tenant", permission: "apikey.rotate", handler: rotateKey},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/api-keys/{id}/revoke", scope: "tenant", permission: "apikey.revoke", handler: revokeKey},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/api-requests", scope: "tenant", permission: "apikey.read", handler: listRequests},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/api-requests/{id}", scope: "tenant", permission: "apikey.read", handler: getRequest},
		{kind: "read", method: "GET", pattern: "/api/tenants/options", scope: "platform", permission: "tenant.read", handler: tenantOptions},
		{kind: "read", method: "GET", pattern: "/api/flags", scope: "platform", permission: "flag.read", handler: listFlags},
		{kind: "read", method: "GET", pattern: "/api/flags/key-available", scope: "platform", permission: "flag.read", handler: flagKeyAvailable},
		{kind: "query", method: "POST", pattern: "/api/flags/match-count", scope: "platform", permission: "flag.read", handler: flagMatchCount},
		{kind: "read", method: "GET", pattern: "/api/flags/{key}", scope: "platform", permission: "flag.read", handler: getFlag},
		{kind: "write", method: "POST", pattern: "/api/flags", scope: "platform", permission: "flag.write", handler: createFlag},
		{kind: "write", method: "PUT", pattern: "/api/flags/{key}", scope: "platform", permission: "flag.write", handler: putFlag},
		{kind: "write", method: "POST", pattern: "/api/flags/{key}/archive", scope: "platform", permission: "flag.write", handler: archiveFlag},
		{kind: "write", method: "POST", pattern: "/api/flags/{key}/restore", scope: "platform", permission: "flag.write", handler: restoreFlag},
		{kind: "read", method: "GET", pattern: "/api/flags/{key}/environments/{env}", scope: "platform", permission: "flag.read", handler: getFlagEnv},
		{kind: "read", method: "GET", pattern: "/api/flags/{key}/environments/{env}/evaluate", scope: "platform", permission: "flag.read", handler: flagEvaluate},
		{kind: "read", method: "GET", pattern: "/api/flags/{key}/environments/{env}/exposure", scope: "platform", permission: "flag.read", handler: flagExposure},
		{kind: "write", method: "PUT", pattern: "/api/flags/{key}/environments/{env}", scope: "platform", permission: "flag.write", handler: putFlagEnv},
		{kind: "write", method: "POST", pattern: "/api/flags/{key}/environments/{env}/toggle", scope: "platform", permission: "flag.write", handler: toggleFlagEnv},
		{kind: "query", method: "POST", pattern: "/api/flags/{key}/environments/{env}/exposure-diff", scope: "platform", permission: "flag.read", handler: flagExposureDiff},
		{kind: "read", method: "GET", pattern: "/api/flags/evaluate-all", scope: "platform", permission: "flag.read", handler: evaluateAll},
		{kind: "read", method: "GET", pattern: "/api/flags/{key}/environments/{env}/overrides", scope: "platform", permission: "flag.read", handler: listOverrides},
		{kind: "write", method: "PUT", pattern: "/api/flags/{key}/environments/{env}/overrides/{tid}", scope: "platform", permission: "flag.write", handler: putOverride},
		{kind: "write", method: "DELETE", pattern: "/api/flags/{key}/environments/{env}/overrides/{tid}", scope: "platform", permission: "flag.write", handler: deleteOverride},
		{kind: "write", method: "POST", pattern: "/api/flags/{key}/environments/{env}/overrides/bulk", scope: "platform", permission: "flag.write", handler: bulkOverrides},
		{kind: "read", method: "GET", pattern: "/api/flags/{key}/environments/{env}/versions", scope: "platform", permission: "flag.read", handler: listVersions},
		{kind: "write", method: "POST", pattern: "/api/flags/{key}/environments/{env}/versions/{n}/revert", scope: "platform", permission: "flag.write", handler: revertVersion},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/features", scope: "tenant", permission: "entitlement.read", handler: listFeatures},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/webhooks", scope: "tenant", permission: "webhook.read", handler: listEndpoints},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/webhooks/{id}", scope: "tenant", permission: "webhook.read", handler: getEndpoint},
		{kind: "read", method: "GET", pattern: "/api/tenants/{tenant}/webhooks/{id}/health", scope: "tenant", permission: "webhook.read", handler: endpointHealth},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/webhooks", scope: "tenant", permission: "webhook.manage", handler: createEndpoint},
		{kind: "write", method: "PUT", pattern: "/api/tenants/{tenant}/webhooks/{id}", scope: "tenant", permission: "webhook.manage", handler: putEndpoint},
		{kind: "write", method: "DELETE", pattern: "/api/tenants/{tenant}/webhooks/{id}", scope: "tenant", permission: "webhook.manage", handler: deleteEndpoint},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/webhooks/{id}/enable", scope: "tenant", permission: "webhook.manage", handler: enableEndpoint},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/webhooks/{id}/disable", scope: "tenant", permission: "webhook.manage", handler: disableEndpointRoute},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/webhooks/{id}/roll-secret", scope: "tenant", permission: "webhook.secret", handler: rollSecret},
		{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/webhooks/{id}/test", scope: "tenant", permission: "webhook.manage", handler: testEndpoint},
		{kind: "read", method: "GET", pattern: "/api/event-types", scope: "signedIn", handler: listEventTypes},
	}
	if demo {
		rows = append(rows, route{kind: "read", method: "GET", pattern: "/api/demo-users", scope: "open", handler: demoUsersList},
			route{kind: "query", method: "POST", pattern: "/api/session/switch", scope: "open", handler: switchDemo})
	}
	return rows
}
