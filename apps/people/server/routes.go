package main

import (
	"database/sql"
	"io/fs"
	"os"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// clientFiles is the embedded client (public/embed.go), set by main when --public is empty.
var clientFiles fs.FS

// newServer opens the database (never reset), runs seed on it when given, brings the
// roll-forward and the leave ledger up to date and registers the routes. publicDir is
// the built client.
func newServer(database, publicDir string, now func() time.Time, demo bool, seed func(*sql.DB) error) (*Server, error) {
	files := clientFiles // the embedded client; nil in tests, which pass a directory or none
	if publicDir != "" {
		files = os.DirFS(publicDir)
	}
	s := &Server{now: now, demo: demo}
	app, err := klar.Open(klar.Config[*User]{
		Name:          "people",
		Database:      database,
		Migrations:    migrations,
		Files:         files,
		Now:           func() time.Time { return s.now() },
		LoadUser:      s.loadUser,
		Credentials:   s.credentials,
		Session:       s.sessionBody,
		SessionPolicy: s.sessionPolicy,
	})
	if err != nil {
		return nil, err
	}
	s.app, s.db = app, app.DB()
	if seed != nil {
		if err = seed(s.db); err != nil {
			app.Close()
			return nil, err
		}
	}
	s.ensureRolled()
	if err = s.ensureLedger(); err != nil {
		app.Close()
		return nil, err
	}
	s.routes()
	return s, nil
}

// routes registers the application's routes. klar adds health and the session routes.
func (s *Server) routes() {
	a, h := s.app, s.handle
	a.Route("GET /api/me", "directory.view", s.sessionBody)
	a.Route("PUT /api/preferences", "directory.view", h(s.savePreferences))
	a.Route("PUT /api/me/preferences", "directory.view", h(s.savePreferences))
	a.Route("PUT /api/me/password", "directory.view", h(s.changePassword))
	a.Route("GET /api/roles", "directory.view", h(s.listRoles))
	a.Route("PUT /api/roles/grants", "roles.manage", h(s.saveGrants))
	a.Route("GET /api/users", "users.manage", h(s.listUsers))
	a.Route("POST /api/users", "users.manage", h(s.createUser))
	a.Route("PUT /api/users/{id}", "users.manage", h(s.updateUser))
	a.Route("POST /api/users/{id}/password", "users.manage", h(s.resetPassword))

	a.Route("GET /api/employees", "directory.view", h(s.listEmployees))
	a.Route("GET /api/employees/export.csv", "export.csv", h(s.exportEmployees))
	a.Route("POST /api/employees/bulk/manager", "org.manage", h(s.bulkManager))
	a.Route("POST /api/employees/bulk/department", "org.manage", h(s.bulkDepartment))
	a.Route("GET /api/employee-options", "directory.view", h(s.employeeOptions))
	a.Route("POST /api/employees", "employee.create", h(s.hire))
	a.Route("GET /api/locations", "directory.view", h(s.listLocations))
	a.Route("GET /api/employees/{id}", "directory.view", h(s.getEmployee))
	a.Route("GET /api/employees/{id}/history", "directory.view", h(s.employeeHistory))
	a.Route("GET /api/employees/{id}/checklists", "checklists.work", h(s.employeeChecklists))
	a.Route("PUT /api/employees/{id}", "profile.editOwn", h(s.updateEmployee))
	a.Route("GET /api/employees/{id}/records", "directory.view", h(s.employeeRecords))
	a.Route("GET /api/employees/{id}/reports", "directory.view", h(s.employeeReports))
	a.Route("GET /api/employees/{id}/change-preview", "directory.view", h(s.changePreview))
	a.Route("GET /api/employees/{id}/trail", "directory.view", h(s.employeeTrail))
	a.Route("GET /api/employees/{id}/access-log", "directory.view", h(s.employeeAccessLog))
	a.Route("POST /api/employees/{id}/changes", "directory.view", h(s.createChange))
	a.Route("GET /api/employees/{id}/change-requests", "directory.view", h(s.pendingRequests))
	a.Route("POST /api/employees/{id}/change-requests", "employment.propose", h(s.proposeChange))
	a.Route("GET /api/change-requests/{id}", "directory.view", h(s.getChangeRequest))
	a.Route("POST /api/change-requests/{id}/decision", "directory.view", h(s.decideChangeRequest))
	a.Route("POST /api/change-requests/{id}/cancel", "directory.view", h(s.cancelChangeRequest))
	a.Route("DELETE /api/employees/{id}/changes/{recordId}", "directory.view", h(s.cancelScheduled))
	a.Route("POST /api/employees/{id}/termination", "employment.change", h(s.terminate))
	a.Route("DELETE /api/employees/{id}/termination", "employment.change", h(s.undoTermination))

	a.Route("GET /api/departments", "directory.view", h(s.listDepartments))
	a.Route("GET /api/departments/tree", "directory.view", h(s.departmentTree))
	a.Route("GET /api/org/planned", "directory.view", h(s.plannedMoves))
	a.Route("GET /api/departments/{id}", "directory.view", h(s.getDepartment))
	a.Route("GET /api/departments/{id}/members", "directory.view", h(s.departmentMembers))
	a.Route("POST /api/departments/{id}/move", "org.manage", h(s.moveDepartment))
	a.Route("POST /api/departments", "org.manage", h(s.createDepartment))
	a.Route("PUT /api/departments/{id}", "org.manage", h(s.updateDepartment))
	a.Route("DELETE /api/departments/{id}", "org.manage", h(s.deleteDepartment))

	a.Route("GET /api/leave/types", "directory.view", h(s.leaveTypes))
	a.Route("GET /api/leave/balances/me", "leave.request", h(s.myBalances))
	a.Route("GET /api/leave/ledger", "directory.view", h(s.leaveLedger))
	a.Route("GET /api/employees/{id}/leave-balances", "directory.view", h(s.employeeLeaveBalances))
	a.Route("GET /api/leave/preview", "leave.request", h(s.leavePreview))
	a.Route("GET /api/leave/requests", "directory.view", h(s.listLeave))
	a.Route("GET /api/leave/requests/export.csv", "export.csv", h(s.exportLeave))
	a.Route("GET /api/leave/requests/{id}", "directory.view", h(s.getLeave))
	a.Route("POST /api/leave/requests", "leave.request", h(s.createLeave))
	a.Route("PUT /api/leave/requests/{id}", "leave.request", h(s.updateLeave))
	a.Route("POST /api/leave/requests/{id}/cancel", "leave.request", h(s.cancelLeave))
	a.Route("POST /api/leave/requests/{id}/return", "leave.request", h(s.returnFromSick))
	a.Route("POST /api/leave/follow-ups/{id}/done", "leave.approve", h(s.completeFollowUp))
	a.Route("POST /api/leave/follow-ups/{id}/reopen", "leave.approve", h(s.reopenFollowUp))
	a.Route("POST /api/leave/requests/{id}/decision", "leave.approve", h(s.decisionRoute))
	a.Route("POST /api/leave/requests/{id}/decision/revoke", "leave.approve", h(s.revokeDecision))
	a.Route("POST /api/leave/requests/bulk/decision", "leave.approve", h(s.bulkDecision))
	a.Route("POST /api/leave/requests/{id}/comments", "directory.view", h(s.addComment))
	a.Route("GET /api/delegations", "directory.view", h(s.listDelegations))
	a.Route("POST /api/delegations", "directory.view", h(s.createDelegation))
	a.Route("DELETE /api/delegations/{id}", "directory.view", h(s.deleteDelegation))
	a.Route("GET /api/leave/calendar", "calendar.view", h(s.leaveCalendar))
	a.Route("GET /api/leave/balances", "leave.viewAll", h(s.leaveBalances))
	a.Route("POST /api/leave/adjustments", "leave.manage", h(s.leaveAdjustment))
	a.Route("GET /api/leave/year-end-preview", "leave.request", h(s.yearEndPreview))
	a.Route("GET /api/inbox", "directory.view", h(s.inbox))
	a.Route("GET /api/saved-views", "directory.view", h(s.listViews))
	a.Route("PUT /api/saved-views", "directory.view", h(s.saveViews))
	a.Route("GET /api/holidays", "calendar.view", h(s.holidayList))
	a.Route("GET /api/leave/policies", "leave.manage", h(s.listPolicies))
	a.Route("GET /api/leave/policies/{id}", "leave.manage", h(s.getPolicy))
	a.Route("PUT /api/leave/policies/{id}", "leave.manage", h(s.updatePolicy))
	a.Route("POST /api/holidays", "leave.manage", h(s.addHoliday))
	a.Route("DELETE /api/holidays/{country}/{day}", "leave.manage", h(s.deleteHoliday))
	a.Route("POST /api/leave/adjustments/bulk", "leave.manage", h(s.bulkAdjust))
	a.Route("GET /api/leave/balances/export.csv", "leave.viewAll", h(s.exportBalances))

	a.Route("GET /api/goals", "reviews.participate", h(s.listGoals))
	a.Route("POST /api/goals", "reviews.participate", h(s.createGoal))
	a.Route("PUT /api/goals/{id}", "reviews.participate", h(s.updateGoal))
	a.Route("POST /api/goals/{id}/updates", "reviews.participate", h(s.addGoalUpdate))
	a.Route("GET /api/reviews/mine", "reviews.participate", h(s.myReviews))
	a.Route("GET /api/employees/{id}/reviews", "reviews.participate", h(s.employeeReviews))
	a.Route("GET /api/review-cycles", "reviews.manage", h(s.listCycles))
	a.Route("POST /api/review-cycles", "reviews.manage", h(s.createCycle))
	a.Route("GET /api/review-cycles/audience", "reviews.manage", h(s.audienceSize))
	a.Route("GET /api/review-cycles/{id}", "reviews.manage", h(s.getCycle))
	a.Route("PUT /api/review-cycles/{id}", "reviews.manage", h(s.updateCycle))
	a.Route("GET /api/review-cycles/{id}/participants", "reviews.manage", h(s.cycleParticipants))
	a.Route("POST /api/review-cycles/{id}/advance", "reviews.manage", h(s.advanceCycle))
	a.Route("GET /api/review-cycles/{id}/calibration", "reviews.manage", h(s.getCalibration))
	a.Route("PUT /api/review-cycles/{id}/calibration", "reviews.manage", h(s.putCalibration))
	a.Route("GET /api/review-forms/{id}", "reviews.participate", h(s.getForm))
	a.Route("PUT /api/review-forms/{id}", "reviews.participate", h(s.updateForm))
	a.Route("POST /api/review-forms/{id}/submit", "reviews.participate", h(s.submitForm))
	a.Route("POST /api/review-results/{cycle}/{employee}/acknowledge", "reviews.participate", h(s.acknowledgeResult))

	a.Route("GET /api/checklist-templates", "checklists.work", h(s.checklistTemplates))
	a.Route("GET /api/checklist-templates/{id}", "checklists.work", h(s.checklistTemplate))
	a.Route("GET /api/checklists", "checklists.work", h(s.listChecklists))
	a.Route("GET /api/checklists/{id}", "checklists.work", h(s.getChecklist))
	a.Route("POST /api/checklist-tasks/{id}/done", "checklists.work", h(s.taskDone))
	a.Route("POST /api/checklist-tasks/{id}/skip", "checklists.work", h(s.taskSkip))
	a.Route("POST /api/checklist-tasks/{id}/acknowledge", "checklists.work", h(s.taskAcknowledge))
	a.Route("POST /api/checklists/{id}/decision", "checklists.work", h(s.checklistDecision))

	a.Route("GET /api/documents", "documents.manage", h(s.listDocuments))
	a.Route("GET /api/employees/{id}/documents", "directory.view", h(s.employeeDocuments))
	a.Upload("POST /api/employees/{id}/documents", "directory.view", documentBodyCap, h(s.uploadDocument))
	a.Route("GET /api/documents/{id}/content", "directory.view", h(s.documentContent))
	a.Route("DELETE /api/documents/{id}", "documents.manage", h(s.deleteDocument))

	a.Route("GET /api/pay/people", "compensation.viewAll", h(s.payPeople))
	a.Route("GET /api/pay/people/export.csv", "compensation.viewAll", h(s.exportPay))
	a.Route("GET /api/pay/bands", "compensation.viewAll", h(s.payBands))
	a.Route("PUT /api/pay/bands", "bands.manage", h(s.putBands))
	a.Route("GET /api/pay/rounds", "directory.view", h(s.listRounds))
	a.Route("POST /api/pay/rounds", "reports.compensation", h(s.createRound))
	a.Route("GET /api/pay/rounds/{id}", "directory.view", h(s.getRound))
	a.Route("PUT /api/pay/rounds/{id}/lines", "directory.view", h(s.putLines))
	a.Route("POST /api/pay/rounds/{id}/submit", "directory.view", h(s.submitRound))
	a.Route("POST /api/pay/rounds/{id}/decision", "directory.view", h(s.decideRound))
	a.Route("POST /api/pay/rounds/{id}/apply", "directory.view", h(s.applyRound))

	a.Route("GET /api/audit", "audit.view", h(s.listAudit))
	a.Route("GET /api/audit/export.csv", "audit.view", h(s.exportAudit))
	a.Route("GET /api/me/home/{part}", "directory.view", h(s.homePart))
	a.Route("GET /api/reports/workforce", "reports.view", h(s.workforceReport))
	a.Route("GET /api/reports/absence", "reports.view", h(s.absenceReport))
	a.Route("GET /api/reports/equality", "reports.compensation", h(s.equalityReport))
	a.Route("GET /api/reports/equality/export.csv", "reports.compensation", h(s.exportEquality))
	a.Route("GET /api/search", "directory.view", h(s.search))
	a.Route("GET /api/changes", "directory.view", h(s.changesFeed))
	a.Route("GET /api/notifications", "directory.view", h(s.listNotifications))
	a.Route("POST /api/notifications/read", "directory.view", h(s.readNotifications))
	a.Route("POST /api/notifications/{id}/dismiss", "directory.view", h(s.dismissNotification))
	if s.demo {
		a.Route("GET /api/demo-users", klar.Public, h(s.demoUsers))
		a.Query("POST /api/demo-session", "directory.view", h(s.demoSession))
	}
}
