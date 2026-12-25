package main

import (
	"database/sql"
	"sort"
)

const (
	roleAdministrator = "administrator"
	roleRegistrar     = "registrar"
	roleTeacher       = "teacher"
	roleBursar        = "bursar"
	roleGuardian      = "guardian"
)

// permissions maps a permission to the roles that hold it (section 2). For a teacher a
// permission marked "per record" is held here and narrowed by the helpers below.
var permissions = map[string][]string{
	"student.read":         {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"student.write":        {roleAdministrator, roleRegistrar},
	"student.medical":      {roleAdministrator, roleRegistrar, roleTeacher},
	"guardian.read":        {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"guardian.write":       {roleAdministrator, roleRegistrar},
	"staff.read":           {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"staff.write":          {roleAdministrator},
	"course.read":          {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"section.read":         {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"timetable.read":       {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"calendar.read":        {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"course.write":         {roleAdministrator, roleRegistrar},
	"section.write":        {roleAdministrator, roleRegistrar},
	"enrolment.write":      {roleAdministrator, roleRegistrar},
	"enrolment.override":   {roleAdministrator},
	"timetable.write":      {roleAdministrator, roleRegistrar},
	"timetable.override":   {roleAdministrator},
	"calendar.write":       {roleAdministrator, roleRegistrar},
	"attendance.read":      {roleAdministrator, roleRegistrar, roleTeacher},
	"attendance.take":      {roleAdministrator, roleRegistrar, roleTeacher},
	"attendance.amend":     {roleAdministrator, roleRegistrar},
	"gradebook.read":       {roleAdministrator, roleRegistrar, roleTeacher},
	"gradebook.write":      {roleAdministrator, roleTeacher},
	"grades.approve":       {roleAdministrator, roleRegistrar},
	"reportcard.read":      {roleAdministrator, roleRegistrar, roleTeacher},
	"reportcard.publish":   {roleAdministrator, roleRegistrar},
	"report.read":          {roleAdministrator, roleRegistrar},
	"audit.read":           {roleAdministrator},
	"user.admin":           {roleAdministrator},
	"school.settings":      {roleAdministrator},
	"message.read":         {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"message.send":         {roleAdministrator, roleRegistrar, roleTeacher, roleBursar},
	"admissions.read":      {roleAdministrator, roleRegistrar},
	"admissions.write":     {roleAdministrator, roleRegistrar},
	"admissions.decide":    {roleAdministrator},
	"fees.read":            {roleAdministrator, roleRegistrar, roleBursar},
	"fees.write":           {roleAdministrator, roleBursar},
	"fees.run":             {roleAdministrator, roleBursar},
	"portal.read":          {roleGuardian},
	"portal.reportAbsence": {roleGuardian},
}

type User struct {
	ID         int64
	Name       string
	Email      string
	Role       string
	StaffID    int64
	GuardianID int64
}

// AuditName is the name the audit trail shows.
func (u *User) AuditName() string { return u.Name }

func (u *User) Can(permission string) bool {
	for _, r := range permissions[permission] {
		if r == u.Role {
			return true
		}
	}
	return false
}

// permissionsOf lists the permission names of a role, sorted.
func permissionsOf(role string) []string {
	out := []string{}
	for p, roles := range permissions {
		for _, r := range roles {
			if r == role {
				out = append(out, p)
			}
		}
	}
	sort.Strings(out)
	return out
}

// currentTermID is the term that contains today, else the latest term that has started.
func currentTermID(db DB, today string) int64 {
	var id int64
	err := db.QueryRow(`SELECT id FROM terms WHERE starts_on<=? ORDER BY (ends_on>=?) DESC, starts_on DESC LIMIT 1`, today, today).Scan(&id)
	if err != nil {
		return 0
	}
	return id
}

// enrolmentTermID is the first term that has not started and accepts enrolment.
func enrolmentTermID(db DB, today string) int64 {
	var id int64
	err := db.QueryRow(`SELECT id FROM terms WHERE starts_on>? AND status IN ('planned','open') ORDER BY starts_on LIMIT 1`, today).Scan(&id)
	if err != nil {
		return 0
	}
	return id
}

// teachesSection: a row in section_teachers.
func (c *Ctx) teachesSection(sectionID int64) bool {
	if c.User.StaffID == 0 {
		return false
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM section_teachers WHERE section_id=? AND staff_id=?`, sectionID, c.User.StaffID).Scan(&n)
	return n > 0
}

// homeroomOf: the student's group has the user as homeroom teacher.
func (c *Ctx) homeroomOf(studentID int64) bool {
	if c.User.StaffID == 0 {
		return false
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM students s JOIN groups g ON g.id=s.group_id WHERE s.id=? AND g.homeroom_teacher_id=?`, studentID, c.User.StaffID).Scan(&n)
	return n > 0
}

// guardianOf: a student_guardians row with portal access.
func (c *Ctx) guardianOf(studentID int64) bool {
	if c.User.GuardianID == 0 {
		return false
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM student_guardians WHERE student_id=? AND guardian_id=? AND portal_access=1`, studentID, c.User.GuardianID).Scan(&n)
	return n > 0
}

// fullGroups is the set of groups a teacher sees in full: the groups of the sections they
// teach in the current term (a core section has one group) and their homeroom groups.
// Enrolment rows arrive with S6; until then a group is the unit.
func (c *Ctx) fullGroups() map[int64]bool {
	set := map[int64]bool{}
	if c.User.StaffID == 0 {
		return set
	}
	term := currentTermID(c.DB, schoolDate(c.Now()))
	rows, err := c.DB.Query(`SELECT s.group_id FROM sections s JOIN section_teachers t ON t.section_id=s.id
		WHERE t.staff_id=? AND s.term_id=? AND s.group_id IS NOT NULL
		UNION SELECT id FROM groups WHERE homeroom_teacher_id=?`, c.User.StaffID, term, c.User.StaffID)
	if err != nil {
		return set
	}
	defer rows.Close()
	for rows.Next() {
		var g int64
		if rows.Scan(&g) == nil {
			set[g] = true
		}
	}
	return set
}

// studentNotYours refuses what the limited view leaves out, in the words of the student page.
func studentNotYours(c *Ctx) error {
	if c.User.Role != roleTeacher {
		return notYours(c, "Your role does not see contact details, attendance and grades.", "Rollen din ser ikke kontaktopplysninger, fravær og karakterer.")
	}
	return notYours(c, "You do not teach this student. Contact details, attendance and grades are not shown.",
		"Du underviser ikke denne eleven. Kontaktopplysninger, fravær og karakterer vises ikke.")
}

// studentFull says whether this user sees the student in full (limited otherwise).
func (c *Ctx) studentFull(groupID sql.NullInt64, groups map[int64]bool) bool {
	switch c.User.Role {
	case roleAdministrator, roleRegistrar:
		return true
	case roleTeacher:
		return groupID.Valid && groups[groupID.Int64]
	}
	return false
}
