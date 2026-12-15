package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// routes registers the application's routes. klar adds health and the session routes.
func (s *Server) routes() {
	a := s.app
	a.Route("PUT /api/preferences", klar.SignedIn, handle(s.putPreferences))
	a.Route("GET /api/changes", klar.SignedIn, handle(s.changes))
	a.Route("GET /api/dashboard/{tile}", klar.SignedIn, handle(s.dashboardTile))
	a.Route("GET /api/students", "student.read", handle(s.studentsList))
	a.Route("GET /api/students/{id}", "student.read", handle(s.studentGet))
	a.Route("POST /api/students", "student.write", handle(s.studentCreate))
	a.Route("PUT /api/students/{id}", "student.write", handle(s.studentUpdate))
	a.Route("GET /api/guardians", "guardian.read", handle(s.guardiansList))
	a.Route("GET /api/guardians/{id}", "guardian.read", handle(s.guardianGet))
	a.Route("GET /api/staff", "staff.read", handle(s.staffList))
	a.Route("GET /api/staff/{id}", "staff.read", handle(s.staffGet))
	a.Route("GET /api/courses", "course.read", handle(s.coursesList))
	a.Route("GET /api/courses/{id}", "course.read", handle(s.courseGet))
	a.Route("GET /api/sections", "section.read", handle(s.sectionsList))
	a.Route("GET /api/sections/{id}", "section.read", handle(s.sectionGet))
	a.Route("GET /api/rooms", "course.read", handle(s.roomsList))
	a.Route("GET /api/terms", "section.read", handle(s.termsList))
	a.Route("GET /api/groups", "section.read", handle(s.groupsList))
	a.Route("GET /api/departments", "section.read", handle(s.departmentsList))
	a.Route("GET /api/periods", "section.read", handle(s.periodsList))
	if s.demo {
		a.Route("GET /api/demo-users", klar.Public, handle(s.listDemoUsers))
		a.Query("POST /api/demo-session", klar.SignedIn, handle(s.demoSession))
	}
}
