package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Absence follow-ups (screen 32): GET /api/followups, GET /api/followups/{id},
// POST /api/followups/{id}/action and POST /api/followups/{id}/warning.

type followupRow struct {
	ID         int64  `json:"id"`
	Version    int64  `json:"version"`
	StudentID  int64  `json:"studentId"`
	Student    string `json:"student"`
	Number     string `json:"number"`
	Group      string `json:"group"`
	SectionID  *int64 `json:"sectionId,omitempty"`
	Section    string `json:"section"`
	Reason     string `json:"reason"`
	Status     string `json:"status"`
	OpenedOn   string `json:"openedOn"`
	Note       string `json:"note"`
	AssignedTo string `json:"assignedTo"`
}

const followupColumns = `f.id,f.version,f.student_id,s.first_name||' '||s.last_name,s.number,COALESCE(g.name,''),f.section_id,
	COALESCE(sec.name,''),f.reason,f.status,f.opened_on,f.note,COALESCE(st.first_name||' '||st.last_name,'')`

const followupFrom = `followups f JOIN students s ON s.id=f.student_id LEFT JOIN groups g ON g.id=s.group_id
	LEFT JOIN sections sec ON sec.id=f.section_id LEFT JOIN staff st ON st.id=f.assigned_to`

func scanFollowup(row interface{ Scan(...any) error }) (followupRow, error) {
	var f followupRow
	var section sql.NullInt64
	err := row.Scan(&f.ID, &f.Version, &f.StudentID, &f.Student, &f.Number, &f.Group, &section, &f.Section, &f.Reason, &f.Status, &f.OpenedOn, &f.Note, &f.AssignedTo)
	if section.Valid {
		f.SectionID = &section.Int64
	}
	return f, err
}

// followupAccess: the office sees every follow-up, a teacher the students of the own homeroom group.
func (c *Ctx) followupAccess(student int64) bool {
	return c.User.Can("attendance.amend") || c.homeroomOf(student)
}

func (c *Ctx) loadFollowup(id int64) (followupRow, error) {
	f, err := scanFollowup(c.DB.QueryRow(`SELECT `+followupColumns+` FROM `+followupFrom+` WHERE f.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return f, c.NotFound()
	}
	if err == nil && !c.followupAccess(f.StudentID) {
		return f, c.NotFound()
	}
	return f, err
}

func (s *Server) followupsList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: followupColumns, From: followupFrom,
		Sorts: map[string]string{"opened": "f.opened_on", "student": "s.sort_name",
			"reason": "CASE f.reason WHEN 'limitExceeded' THEN 0 WHEN 'limitWarning' THEN 1 WHEN 'chronic' THEN 2 ELSE 3 END"},
		Sort: "reason", Key: "f.id",
		// the page asks for the first n and for more of them, so a queue that shrinks never skips one
		PageSize: 50, MaxPageSize: 5000,
	}
	statuses, err := c.Values("status", "open", "contacted", "resolved")
	if err != nil {
		return nil, err
	}
	if len(statuses) == 0 {
		statuses = []string{"open", "contacted"}
	}
	klar.In(l, "f.status", statuses)
	reasons, err := c.Values("reason", followupReasons...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "f.reason", reasons)
	c.searchPeople(l, "s.first_name", "s.last_name", "s.number", "g.name", "sec.name")
	if !c.User.Can("attendance.amend") {
		if c.User.StaffID == 0 {
			l.Where("1=0")
		} else {
			l.Where("g.homeroom_teacher_id=?", c.User.StaffID)
		}
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanFollowup(rows) })
}

func (s *Server) followupGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	f, err := c.loadFollowup(id)
	if err != nil {
		return nil, err
	}
	return c.followupDetail(f)
}

func (c *Ctx) followupDetail(f followupRow) (any, error) {
	today := schoolDate(c.Now())
	since := schoolToday(c.Now()).AddDate(0, 0, -30).Format("2006-01-02")
	var limit, warn int
	if err := c.DB.QueryRow(`SELECT absence_limit_bp,absence_warn_bp FROM school_settings WHERE id=1`).Scan(&limit, &warn); err != nil {
		return nil, err
	}
	rate, err := rowsToList(c.DB, `SELECT date,CASE WHEN marks=0 THEN 0 ELSE ((absent+excused)*10000+marks/2)/marks END FROM student_days
		WHERE student_id=? AND date>? AND date<=? ORDER BY date`, []string{"date", "awayBp"}, f.StudentID, since, today)
	if err != nil {
		return nil, err
	}
	courses, err := rowsToList(c.DB, `SELECT sec.id,sec.name,COUNT(*),SUM(m.status='absent'),SUM(m.status='excused')
		FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN sections sec ON sec.id=l.section_id
		WHERE m.student_id=? AND sec.term_id=? GROUP BY sec.id HAVING SUM(m.status IN ('absent','excused'))>0 ORDER BY SUM(m.status='absent')*1.0/COUNT(*) DESC,sec.name LIMIT 12`,
		[]string{"sectionId", "section", "marks", "absent", "excused"}, f.StudentID, currentTermID(c.DB, today))
	if err != nil {
		return nil, err
	}
	for _, x := range courses {
		marks, _ := x["marks"].(int64)
		absent, _ := x["absent"].(int64)
		x["absentBp"] = 0
		if marks > 0 {
			x["absentBp"] = absent * 10000 / marks
		}
	}
	absences, err := rowsToList(c.DB, `SELECT m.date,sec.name,m.status,m.note FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id
		JOIN sections sec ON sec.id=l.section_id WHERE m.student_id=? AND m.date>? AND m.status IN ('absent','excused')
		ORDER BY m.date DESC,l.period_id DESC LIMIT 40`, []string{"date", "section", "status", "note"}, f.StudentID, since)
	if err != nil {
		return nil, err
	}
	contacts, err := rowsToList(c.DB, `SELECT gu.id,gu.first_name||' '||gu.last_name,sg.relation,gu.email,gu.phone,sg.is_primary
		FROM student_guardians sg JOIN guardians gu ON gu.id=sg.guardian_id WHERE sg.student_id=? ORDER BY sg.is_primary DESC,gu.sort_name`,
		[]string{"guardianId", "name", "relation", "email", "phone", "primary"}, f.StudentID)
	if err != nil {
		return nil, err
	}
	for _, x := range contacts {
		x["primary"] = x["primary"] == int64(1)
	}
	return map[string]any{"followup": f, "limitBp": limit, "warnBp": warn, "rate": rate, "courses": courses, "absences": absences, "contacts": contacts}, nil
}

type followupAction struct {
	Version int64  `json:"version"`
	Action  string `json:"action"`
	Note    string `json:"note"`
}

func (s *Server) followupAct(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in followupAction
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.loadFollowup(id)
	if err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	f := c.Fields()
	if in.Version < 1 {
		f.Add("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if in.Action != "contacted" && in.Action != "resolved" {
		f.Add("action", "Choose contacted or resolved.", "Velg kontaktet eller løst.")
	}
	if in.Action == "resolved" && in.Note == "" {
		f.Add("note", "Write a note on how it was resolved.", "Skriv et notat om hvordan det ble løst.")
	}
	if len([]rune(in.Note)) > 1000 {
		f.Add("note", "At most 1,000 characters.", "Høyst 1 000 tegn.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if before.Status == "resolved" {
		return nil, c.Fail(409, "alreadyResolved", "This follow-up is already resolved.", "Denne oppfølgingen er allerede løst.")
	}
	var resolvedOn any
	if in.Action == "resolved" {
		resolvedOn = schoolDate(c.Now())
	}
	res, err := c.DB.Exec(`UPDATE followups SET status=?,note=CASE WHEN ?<>'' THEN ? ELSE note END,resolved_on=?,version=version+1 WHERE id=? AND version=?`,
		in.Action, in.Note, in.Note, resolvedOn, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		now, err := c.loadFollowup(id)
		if err != nil {
			return nil, err
		}
		return nil, changedFirst(c, "follow-up", now)
	}
	text := in.Note
	if text == "" {
		text = "Guardian contacted about absence."
	}
	if in.Action == "resolved" {
		text = "Absence follow-up resolved: " + text
	}
	if err = c.addNote(before.StudentID, "contact", text, false); err != nil {
		return nil, err
	}
	if err = c.Audit("followup."+in.Action, "followup", id, fmt.Sprintf("Absence follow-up of %s marked %s", before.Student, in.Action), nil); err != nil {
		return nil, err
	}
	after, err := c.loadFollowup(id)
	return map[string]any{"followup": after}, err
}

// followupWarning drafts a message to the student's guardians from a template (needs S25).
func (s *Server) followupWarning(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	f, err := c.loadFollowup(id)
	if err != nil {
		return nil, err
	}
	if f.Reason != "limitWarning" && f.Reason != "limitExceeded" {
		return nil, c.Fail(422, "notALimit", "A warning is for a follow-up about the absence limit.", "En advarsel gjelder oppfølging av fraværsgrensen.")
	}
	in := messageIn{
		Subject:   fmt.Sprintf("Absence in %s: %s", f.Section, f.Student),
		Body:      fmt.Sprintf("Dear guardians,\n\n%s has been absent without notice in **%s** to a degree that is close to, or over, the school's limit of absence. We would like to talk about how we can help. Please contact the school office.\n\nKind regards,\nThe school office", f.Student, f.Section),
		SubjectNb: fmt.Sprintf("Fravær i %s: %s", f.Section, f.Student),
		BodyNb:    fmt.Sprintf("Kjære foresatte,\n\n%s har hatt ugyldig fravær i **%s** som er nær eller over skolens fraværsgrense. Vi vil gjerne snakke om hvordan vi kan hjelpe. Ta kontakt med skolekontoret.\n\nVennlig hilsen\nSkolekontoret", f.Student, f.Section),
		Audience:  []audienceNode{{Kind: "student", ID: f.StudentID}},
	}
	if err = c.validateMessage(&in); err != nil {
		return nil, err
	}
	audienceJSON, _ := json.Marshal(in.Audience)
	res, err := c.DB.Exec(`INSERT INTO messages(subject,body,subject_nb,body_nb,sender_id,status,audience,created_at) VALUES(?,?,?,?,?,'draft',?,?)`,
		in.Subject, in.Body, in.SubjectNb, in.BodyNb, c.User.ID, string(audienceJSON), formatMoment(c.Now()))
	if err != nil {
		return nil, err
	}
	mid, _ := res.LastInsertId()
	if err = c.Audit("message.create", "message", mid, "Message drafted: "+in.Subject, nil); err != nil {
		return nil, err
	}
	if err = c.addNote(f.StudentID, "contact", "Warning to guardians drafted (absence limit, "+f.Section+").", false); err != nil {
		return nil, err
	}
	c.Status = 201
	return map[string]any{"messageId": mid}, nil
}
