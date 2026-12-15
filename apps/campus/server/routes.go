package main

import "net/http"

// route is one row of the table that tests walk. kind is the wrapper that registers it:
// read, write, query, or auth (sign-in and the demo switch, which take no Idempotency-Key).
type route struct {
	kind, method, pattern, permission string
	handler                           handler
	demoOnly                          bool
}

func routeTable(s *Server) []route {
	t := []route{
		{kind: "read", method: "GET", pattern: "/api/health", permission: permPublic, handler: s.health},
		{kind: "auth", method: "POST", pattern: "/api/session", permission: permPublic, handler: s.signIn},
		{kind: "read", method: "GET", pattern: "/api/session", permission: permSession, handler: s.getSession},
		{kind: "write", method: "DELETE", pattern: "/api/session", permission: permSession, handler: s.signOut},
		{kind: "write", method: "PUT", pattern: "/api/preferences", permission: permSession, handler: s.putPreferences},
		{kind: "read", method: "GET", pattern: "/api/changes", permission: permSession, handler: s.changes},
		{kind: "read", method: "GET", pattern: "/api/dashboard/{tile}", permission: permSession, handler: s.dashboardTile},
		{kind: "read", method: "GET", pattern: "/api/students", permission: "student.read", handler: s.studentsList},
		{kind: "read", method: "GET", pattern: "/api/students/{id}", permission: "student.read", handler: s.studentGet},
		{kind: "write", method: "POST", pattern: "/api/students", permission: "student.write", handler: s.studentCreate},
		{kind: "write", method: "PUT", pattern: "/api/students/{id}", permission: "student.write", handler: s.studentUpdate},
		{kind: "stream", method: "GET", pattern: "/api/students/export.csv", permission: "student.read", handler: s.exportStudents},
		{kind: "query", method: "POST", pattern: "/api/students/bulk/count", permission: "student.write", handler: s.bulkCount},
		{kind: "write", method: "POST", pattern: "/api/students/bulk", permission: "student.write", handler: s.bulkApply},
		{kind: "read", method: "GET", pattern: "/api/saved-views/{list}", permission: permSession, handler: s.viewsGet},
		{kind: "write", method: "PUT", pattern: "/api/saved-views/{list}", permission: permSession, handler: s.viewsPut},
		{kind: "write", method: "POST", pattern: "/api/guardians", permission: "guardian.write", handler: s.guardianCreate},
		{kind: "write", method: "PUT", pattern: "/api/guardians/{id}", permission: "guardian.write", handler: s.guardianUpdate},
		{kind: "read", method: "GET", pattern: "/api/guardians", permission: "guardian.read", handler: s.guardiansList},
		{kind: "read", method: "GET", pattern: "/api/guardians/{id}", permission: "guardian.read", handler: s.guardianGet},
		{kind: "read", method: "GET", pattern: "/api/staff", permission: "staff.read", handler: s.staffList},
		{kind: "read", method: "GET", pattern: "/api/staff/{id}", permission: "staff.read", handler: s.staffGet},
		{kind: "read", method: "GET", pattern: "/api/courses", permission: "course.read", handler: s.coursesList},
		{kind: "read", method: "GET", pattern: "/api/courses/{id}", permission: "course.read", handler: s.courseGet},
		{kind: "read", method: "GET", pattern: "/api/sections", permission: "section.read", handler: s.sectionsList},
		{kind: "read", method: "GET", pattern: "/api/sections/{id}", permission: "section.read", handler: s.sectionGet},
		{kind: "write", method: "PUT", pattern: "/api/sections/{id}", permission: "section.write", handler: s.sectionUpdate},
		{kind: "read", method: "GET", pattern: "/api/sections/{id}/roster", permission: "section.read", handler: s.sectionRoster},
		{kind: "read", method: "GET", pattern: "/api/sections/{id}/eligible", permission: "section.read", handler: s.sectionEligible},
		{kind: "query", method: "POST", pattern: "/api/sections/{id}/roster/check", permission: "enrolment.write", handler: s.rosterCheck},
		{kind: "write", method: "PUT", pattern: "/api/sections/{id}/roster", permission: "enrolment.write", handler: s.rosterApply},
		{kind: "write", method: "PUT", pattern: "/api/sections/{id}/waitlist", permission: "enrolment.write", handler: s.waitlistOrder},
		{kind: "write", method: "POST", pattern: "/api/enrolments/{id}/drop", permission: "enrolment.write", handler: s.enrolmentDrop},
		{kind: "read", method: "GET", pattern: "/api/students/{id}/enrolments", permission: "section.read", handler: s.studentEnrolments},
		{kind: "write", method: "POST", pattern: "/api/staff", permission: "staff.write", handler: s.staffCreate},
		{kind: "write", method: "PUT", pattern: "/api/staff/{id}", permission: "staff.write", handler: s.staffUpdate},
		{kind: "write", method: "POST", pattern: "/api/courses", permission: "course.write", handler: s.courseCreate},
		{kind: "write", method: "PUT", pattern: "/api/courses/{id}", permission: "course.write", handler: s.courseUpdate},
		{kind: "write", method: "POST", pattern: "/api/rooms", permission: "course.write", handler: s.roomCreate},
		{kind: "write", method: "PUT", pattern: "/api/rooms/{id}", permission: "course.write", handler: s.roomUpdate},
		{kind: "read", method: "GET", pattern: "/api/search", permission: "student.read", handler: s.search},
		{kind: "read", method: "GET", pattern: "/api/rooms", permission: "course.read", handler: s.roomsList},
		{kind: "read", method: "GET", pattern: "/api/terms", permission: "section.read", handler: s.termsList},
		{kind: "read", method: "GET", pattern: "/api/groups", permission: "section.read", handler: s.groupsList},
		{kind: "read", method: "GET", pattern: "/api/departments", permission: "section.read", handler: s.departmentsList},
		{kind: "read", method: "GET", pattern: "/api/periods", permission: "section.read", handler: s.periodsList},
		{kind: "read", method: "GET", pattern: "/api/portal/children", permission: "portal.read", handler: s.portalChildren},
		{kind: "read", method: "GET", pattern: "/api/demo-users", permission: permPublic, handler: s.listDemoUsers, demoOnly: true},
		{kind: "auth", method: "POST", pattern: "/api/demo-session", permission: permSession, handler: s.demoSession, demoOnly: true},
	}
	out := t[:0]
	for _, r := range t {
		if r.demoOnly && !s.demo {
			continue
		}
		out = append(out, r)
	}
	return out
}

func (s *Server) wrap(r route) http.HandlerFunc {
	switch r.kind {
	case "read":
		return s.read(r.permission, r.handler)
	case "write":
		return s.write(r.permission, r.handler)
	case "query":
		return s.query(r.permission, r.handler)
	case "stream":
		return s.stream(r.permission, r.handler)
	}
	return s.auth(r.permission, r.method == "POST" && r.pattern == "/api/demo-session", r.handler)
}

// auth registers sign-in and the demo switch: JSON, no key. The switch runs in a transaction.
func (s *Server) auth(permission string, transactional bool, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, permission, true)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if !transactional {
			out, err := h(c)
			if err != nil {
				writeProblem(w, err)
				return
			}
			writeJSON(w, 200, out)
			return
		}
		tx, err := s.store.db.Begin()
		if err != nil {
			writeProblem(w, err)
			return
		}
		defer tx.Rollback()
		c.db = tx
		out, err := h(c)
		if err == nil {
			err = tx.Commit()
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		writeJSON(w, 200, out)
	}
}

// stream registers a GET whose handler writes the response itself (a CSV file); an error
// before the first byte is answered as JSON.
func (s *Server) stream(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, permission, false)
		if err == nil {
			_, err = h(c)
		}
		if err != nil {
			writeProblem(w, err)
		}
	}
}
