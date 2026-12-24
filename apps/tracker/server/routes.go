package main

import klar "github.com/davidtoska/elm-klar/klar-go"

var (
	sprintRule   = &listRule{filters: map[string][]string{"project": nil, "state": {"planned", "active", "closed"}}}
	auditRule    = &listRule{filters: map[string][]string{"entity": nil, "action": nil, "user": nil}}
	activityRule = &listRule{filters: map[string][]string{"project": nil, "actor": nil, "kind": nil}}
	plainRule    = &listRule{filters: map[string][]string{}}
)

// routes registers the application's routes; klar adds health and the session routes.
func (s *Server) routes() {
	a := s.app
	route := func(pattern, permission string, h klar.Handler[*Actor]) { a.Route(pattern, permission, missing(h)) }
	list := func(pattern, permission string, rule *listRule, h klar.Handler[*Actor]) {
		route(pattern, permission, func(c *Ctx) (any, error) {
			if err := validateList(c, rule); err != nil {
				return nil, err
			}
			return h(c)
		})
	}
	readIssues, reports := "issue.read", "report.read"

	if s.demo {
		route("GET /api/demo-users", klar.Public, s.demoUsers)
		a.Query("POST /api/demo-session", klar.SignedIn, missing(s.demoSession))
	}
	route("PUT /api/preferences", klar.SignedIn, s.putPreferences)
	route("PUT /api/session/project", readIssues, s.putSessionProject)
	route("GET /api/changes", readIssues, s.changes)
	route("GET /api/notifications", klar.SignedIn, s.listNotifications)
	route("POST /api/notifications/read", klar.SignedIn, s.readNotifications)
	route("POST /api/notifications/dismiss", klar.SignedIn, s.dismissNotifications)
	route("GET /api/notification-settings", klar.SignedIn, s.getNotificationSettings)
	route("PUT /api/notification-settings", klar.SignedIn, s.putNotificationSettings)
	route("GET /api/profile", klar.SignedIn, s.getProfile)
	route("PUT /api/profile", klar.SignedIn, s.putProfile)

	route("GET /api/users", readIssues, s.listUsers)
	list("GET /api/admin/users", "user.manage", userRule, s.adminUsers)
	route("POST /api/users", "user.manage", s.createUser)
	route("PUT /api/users/{id}", "user.manage", s.updateUser)
	route("GET /api/roles", "role.read", s.listRoles)
	route("GET /api/projects", readIssues, s.listProjects)
	route("GET /api/projects/{id}", readIssues, s.getProject)
	route("GET /api/projects/key-free", "project.create", s.keyFree)
	route("GET /api/workflow-templates", readIssues, s.workflowTemplates)
	route("GET /api/projects/{id}/workflow", readIssues, s.getWorkflow)
	route("GET /api/projects/{id}/backlog", readIssues, s.backlog)
	route("GET /api/projects/{id}/overview", readIssues, s.projectOverview)
	route("GET /api/projects/{id}/next-sprint", "sprint.manage", s.nextSprint)
	route("GET /api/releases", reports, s.listReleases)
	route("GET /api/releases/{id}", reports, s.getRelease)
	route("GET /api/print/release/{id}", reports, s.getRelease)
	route("GET /api/releases/{id}/notes-draft", reports, s.notesDraft)
	route("POST /api/releases", "release.manage", s.createRelease)
	route("PUT /api/releases/{id}", "release.manage", s.updateRelease)
	route("POST /api/releases/{id}/release", "release.manage", s.markReleased)
	route("GET /api/projects/{id}/roadmap", reports, s.projectRoadmap)
	route("GET /api/projects/{id}/schedule", reports, s.projectSchedule)
	route("GET /api/calendar", reports, s.calendar)
	list("GET /api/projects/{id}/activity", reports, activityRule, s.projectActivity)
	route("PATCH /api/labels/{id}", "project.manage", s.patchLabel)
	route("POST /api/projects", "project.create", s.createProject)
	route("PUT /api/projects/{id}", "project.manage", s.updateProject)
	route("PUT /api/projects/{id}/workflow", "workflow.manage", s.putWorkflow)
	route("PUT /api/projects/{id}/members", "project.manage", s.putMembers)
	route("POST /api/projects/{id}/labels", "project.manage", s.createLabel)
	route("DELETE /api/labels/{id}", "project.manage", s.deleteLabel)
	route("GET /api/labels", readIssues, s.listLabels)

	list("GET /api/issues", readIssues, issueRule, s.listIssues)
	list("GET /api/issues/summary", readIssues, issueRule, s.issueSummary)
	list("GET /api/issues/export.csv", "issue.export", issueRule, s.exportIssues)
	route("GET /api/issues/{id}", readIssues, s.getIssue)
	route("GET /api/issue-keys/{key}", readIssues, s.getIssueByKey)
	list("GET /api/issues/{id}/comments", readIssues, plainRule, s.listComments)
	list("GET /api/issues/{id}/activity", readIssues, plainRule, s.issueActivity)
	route("POST /api/issues", "issue.create", s.createIssue)
	a.Upload("POST /api/imports/preview", "issue.import", importBody, missing(s.previewImport))
	route("PUT /api/imports/{id}/mapping", "issue.import", s.remapImport)
	route("POST /api/imports", "issue.import", s.runImport)
	// PUT and PATCH take issue.edit or issue.editOwn: the handler asks (requireAny).
	route("PUT /api/issues/{id}", klar.SignedIn, s.updateIssue)
	route("PATCH /api/issues/{id}", klar.SignedIn, s.patchIssue)
	route("PUT /api/issues/{id}/watch", readIssues, s.watchIssue)
	route("DELETE /api/issues/{id}/watch", readIssues, s.unwatchIssue)
	route("DELETE /api/issues/{id}", "issue.delete", s.deleteIssue)
	route("POST /api/issues/bulk", "issue.bulk", s.bulkUpdate)
	a.Query("POST /api/issues/bulk/preview", "issue.bulk", missing(s.bulkPreview))
	route("POST /api/bulk/{id}/undo", "issue.bulk", s.undoBulk)
	route("POST /api/issues/{id}/restore", "issue.delete", s.restoreIssue)
	route("POST /api/issues/{id}/comments", "issue.comment", s.addComment)
	route("PUT /api/comments/{id}", "issue.comment", s.editComment)
	route("DELETE /api/comments/{id}", "issue.comment", s.deleteComment)
	route("GET /api/issues/{id}/attachments", readIssues, s.listAttachments)
	a.Upload("POST /api/issues/{id}/attachments", "issue.comment", attachmentBody, missing(s.addAttachment))
	route("GET /api/attachments/{id}", readIssues, s.downloadAttachment)
	// The author or a lead: the handler asks (mayDeleteAttachment).
	route("DELETE /api/attachments/{id}", readIssues, s.deleteAttachment)
	route("POST /api/issues/{id}/links", "issue.edit", s.addLink)
	route("DELETE /api/links/{id}", "issue.edit", s.deleteLink)
	route("POST /api/issues/{id}/triage", "issue.edit", s.triage)
	route("GET /api/triage", "issue.edit", s.triageQueue)
	route("GET /api/issues/{id}/duplicates", "issue.edit", s.duplicates)
	list("GET /api/activity", reports, activityRule, s.workspaceActivity)

	list("GET /api/sprints", readIssues, sprintRule, s.listSprints)
	route("GET /api/sprints/{id}", readIssues, s.getSprint)
	route("GET /api/sprints/{id}/report", readIssues, s.sprintReport)
	route("GET /api/print/sprint/{id}", readIssues, s.sprintReport)
	route("POST /api/sprints", "sprint.manage", s.createSprint)
	route("PUT /api/sprints/{id}", "sprint.manage", s.updateSprint)
	route("PUT /api/sprints/{id}/capacity", "sprint.manage", s.putCapacity)
	route("POST /api/sprints/{id}/start", "sprint.manage", s.startSprint)
	route("POST /api/sprints/{id}/close", "sprint.manage", s.closeSprint)

	route("GET /api/views", readIssues, s.listViews)
	route("POST /api/views", "view.save", s.createView)
	route("PUT /api/views/order", "view.save", s.reorderViews)
	route("PUT /api/views/{id}", "view.save", s.updateView)
	route("DELETE /api/views/{id}", "view.save", s.deleteView)

	route("GET /api/dashboard", reports, s.dashboard)
	route("GET /api/dashboard/{tile}", readIssues, s.dashboardTile)
	route("GET /api/reports/velocity", reports, s.velocityReport)
	route("GET /api/reports/velocity/export.csv", reports, s.velocityCSV)
	route("GET /api/reports/flow", reports, s.flowReport)
	route("GET /api/reports/cycle-time", reports, s.cycleReport)
	route("GET /api/reports/aging", reports, s.agingReport)
	list("GET /api/trash", "trash.restore", trashRule, s.listTrash)
	route("DELETE /api/trash/{id}", "user.manage", s.purgeIssue)
	route("GET /api/sprints/{id}/burndown", reports, s.burndown)
	route("GET /api/board", readIssues, s.board)
	route("POST /api/board/move", "board.move", s.moveCard)
	route("POST /api/issues/{id}/rank", "issue.rank", s.rankIssue)
	route("GET /api/search", readIssues, s.search)
	list("GET /api/audit", "audit.read", auditRule, s.listAudit)
	list("GET /api/audit/export.csv", "audit.read", auditRule, s.exportAudit)
}
