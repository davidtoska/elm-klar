package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
)

// The S6 routes of 6.1: section capacity and status, the roster with its check, the waiting
// list order, drop, and a student's enrolments.

var sectionStatuses = []string{"planned", "open", "closed", "cancelled"}

type sectionIn struct {
	Version  int64  `json:"version"`
	Capacity int64  `json:"capacity"`
	Status   string `json:"status"`
}

// sectionUpdate is PUT /api/sections/{id}: capacity (never under the enrolled count; a raise
// promotes from the waiting list) and status (section_status.go: the steps and what they carry with them).
func (s *Server) sectionUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in sectionIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if f.termStatus == "closed" {
		return nil, termClosed(c)
	}
	v := c.Fields()
	if in.Version < 1 {
		v.Add("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if in.Capacity < 1 || in.Capacity > 1000 {
		v.Add("capacity", "Between 1 and 1000.", "Mellom 1 og 1000.")
	} else if in.Capacity < f.enrolled {
		v.Add("capacity", fmt.Sprintf("%d students are enrolled: the capacity cannot be lower.", f.enrolled),
			fmt.Sprintf("%d elever er påmeldt: kapasiteten kan ikke være lavere.", f.enrolled))
	}
	if !oneOfStrings(in.Status, sectionStatuses) {
		v.Add("status", "Choose a status.", "Velg en status.")
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	if in.Version == f.version {
		if err = c.checkSectionStep(f, in); err != nil {
			return nil, err
		}
	}
	res, err := c.DB.Exec(`UPDATE sections SET capacity=?,status=?,version=version+1 WHERE id=? AND version=?`, in.Capacity, in.Status, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, _ := s.sectionGet(c)
		return nil, changedFirst(c, "section", current)
	}
	promotions := []promoted{}
	if in.Status != f.status && sectionEnded(in.Status) {
		if err = c.endSection(f, in.Status); err != nil {
			return nil, err
		}
	} else if in.Capacity > f.capacity {
		if promotions, err = c.promote(id); err != nil {
			return nil, err
		}
	}
	var changes []change
	if in.Capacity != f.capacity {
		changes = append(changes, change{Field: "capacity", From: f.capacity, To: in.Capacity})
	}
	if in.Status != f.status {
		changes = append(changes, change{Field: "status", From: f.status, To: in.Status})
	}
	if err = c.Audit("section.update", "section", id, "Section changed: "+f.name, changes); err != nil {
		return nil, err
	}
	out, err := s.sectionGet(c)
	if err != nil {
		return nil, err
	}
	m := out.(map[string]any)
	m["promoted"] = promotions
	return m, nil
}

// sectionRoster is GET /api/sections/{id}/roster: enrolled (with the medical marker by
// permission), the waiting list in order, and the enrolment events for the History tab.
func (s *Server) sectionRoster(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	medical := c.User.Can("student.medical")
	marks := c.isOffice() || c.teachesSection(id)
	list := func(status string) ([]map[string]any, error) {
		rows, err := c.DB.Query(`SELECT e.id,e.version,e.student_id,st.number,st.first_name,st.last_name,st.year_level,COALESCE(g.name,''),
			st.medical_note<>'',COALESCE(e.waitlist_position,0),e.enrolled_at,COALESCE(e.override_reason,''),COALESCE(e.final_mark,'')
			FROM enrollments e JOIN students st ON st.id=e.student_id LEFT JOIN groups g ON g.id=st.group_id
			WHERE e.section_id=? AND e.status IN (`+status+`) ORDER BY e.waitlist_position, st.sort_name, st.id`, id)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := []map[string]any{}
		for rows.Next() {
			var eid, version, sid, year, position int64
			var number, first, last, group, at, override, mark string
			var hasMedical bool
			if err := rows.Scan(&eid, &version, &sid, &number, &first, &last, &year, &group, &hasMedical, &position, &at, &override, &mark); err != nil {
				return nil, err
			}
			row := map[string]any{"id": eid, "version": version, "studentId": sid, "number": number, "firstName": first, "lastName": last,
				"yearLevel": year, "group": group, "enrolledAt": millis(at), "overrideReason": override, "finalMark": ""}
			if marks {
				row["finalMark"] = mark
			}
			if position > 0 {
				row["position"] = position
			}
			if medical {
				row["medical"] = hasMedical
			}
			out = append(out, row)
		}
		return out, rows.Err()
	}
	enrolled, err := list(`'enrolled','completed'`)
	if err != nil {
		return nil, err
	}
	waiting, err := list(`'waitlisted'`)
	if err != nil {
		return nil, err
	}
	events, err := rowsToList(c.DB, `SELECT ev.id,ev.at,ev.kind,ev.note,st.first_name||' '||st.last_name,COALESCE(u.name,'')
		FROM enrollment_events ev JOIN enrollments e ON e.id=ev.enrollment_id JOIN students st ON st.id=e.student_id
		LEFT JOIN users u ON u.id=ev.actor_id WHERE e.section_id=? ORDER BY ev.at DESC, ev.id DESC LIMIT 200`,
		[]string{"id", "at", "kind", "note", "student", "actor"}, id)
	if err != nil {
		return nil, err
	}
	for _, e := range events {
		if at, ok := e["at"].(string); ok {
			e["at"] = millis(at)
		}
		kind, _ := e["kind"].(string)
		note, _ := e["note"].(string)
		e["note"] = c.stored(kind, note)
	}
	return map[string]any{"sectionId": id, "version": f.version, "capacity": f.capacity, "enrolled": enrolled, "waiting": waiting,
		"events": events, "acceptsChanges": f.acceptsChanges()}, nil
}

// sectionEligible is GET /api/sections/{id}/eligible: the active students of the course's year
// who are not in the section, each with the verdict of checkEnrolment as a hint.
func (s *Server) sectionEligible(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT id FROM students WHERE year_level=? AND status='active'
		AND id NOT IN (SELECT student_id FROM enrollments WHERE section_id=? AND status IN ('enrolled','waitlisted','completed'))
		ORDER BY sort_name, id LIMIT 200`, f.year, id)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var sid int64
		if err := rows.Scan(&sid); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, sid)
	}
	rows.Close()
	out := []verdict{}
	for _, sid := range ids {
		v, err := checkEnrolment(c, sid, f)
		if err != nil {
			return nil, err
		}
		if err = c.DB.QueryRow(`SELECT st.number,COALESCE(g.id,0),COALESCE(g.name,''),
			(SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE e.student_id=st.id AND s.term_id=? AND e.status='enrolled')
			FROM students st LEFT JOIN groups g ON g.id=st.group_id WHERE st.id=?`, f.termID, sid).Scan(&v.Number, &v.GroupID, &v.Group, &v.Load); err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return map[string]any{"items": out}, nil
}

type rosterIn struct {
	Version   int64             `json:"version"`
	Add       []int64           `json:"add"`
	Remove    []int64           `json:"remove"`
	Overrides map[string]string `json:"overrides"`
}

// rosterVerdicts runs the rules for each added student in order, counting the places the
// earlier ones take and the ones the removals free.
func (s *Server) rosterVerdicts(c *Ctx, f sectionFacts, in rosterIn) ([]verdict, error) {
	freed := int64(0)
	for _, sid := range in.Remove {
		var status string
		if c.DB.QueryRow(`SELECT status FROM enrollments WHERE section_id=? AND student_id=?`, f.id, sid).Scan(&status) == nil && status == "enrolled" {
			freed++
		}
	}
	sim := f
	sim.enrolled -= freed
	out := []verdict{}
	for _, sid := range in.Add {
		v, err := checkEnrolment(c, sid, sim)
		if err != nil {
			return nil, err
		}
		switch v.Outcome {
		case "enrol":
			sim.enrolled++
		case "wait":
			sim.waiting++
		}
		out = append(out, v)
	}
	return out, nil
}

// rosterCheck is POST /api/sections/{id}/roster/check: a verdict per added student, nothing saved.
func (s *Server) rosterCheck(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in rosterIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	verdicts, err := s.rosterVerdicts(c, f, in)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": verdicts}, nil
}

// rosterApply is PUT /api/sections/{id}/roster: removals first (they promote), then the adds as
// checked. A blocked student answers 422 on `add.<studentId>`; an override needs
// enrolment.override and a reason, and only level and prerequisite can be overridden.
func (s *Server) rosterApply(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in rosterIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if f.termStatus == "closed" {
		return nil, termClosed(c)
	}
	if in.Version != f.version {
		current, _ := s.sectionRoster(c)
		return nil, changedFirst(c, "section", current)
	}
	verdicts, err := s.rosterVerdicts(c, f, in)
	if err != nil {
		return nil, err
	}
	v := c.Fields()
	for _, vd := range verdicts {
		if vd.Outcome != "blocked" {
			continue
		}
		key := fmt.Sprintf("add.%d", vd.StudentID)
		reason := strings.TrimSpace(in.Overrides[fmt.Sprint(vd.StudentID)])
		switch {
		case !vd.Overridable:
			msg := strings.Join(vd.Messages, " ") // already in the request's language
			v.Add(key, msg, msg)
		case !c.User.Can("enrolment.override"):
			msg := strings.Join(vd.Messages, " ")
			v.Add(key, msg+" Only an administrator can override this.", msg+" Bare en administrator kan overstyre dette.")
		case reason == "":
			msg := strings.Join(vd.Messages, " ")
			v.Add(key, msg+" Give a reason to override.", msg+" Oppgi en grunn for å overstyre.")
		}
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	for _, sid := range in.Remove {
		var eid, version int64
		if c.DB.QueryRow(`SELECT id,version FROM enrollments WHERE section_id=? AND student_id=? AND status IN ('enrolled','waitlisted')`, id, sid).Scan(&eid, &version) != nil {
			continue
		}
		if _, err = s.dropOne(c, eid, f); err != nil {
			return nil, err
		}
	}
	for _, vd := range verdicts {
		cur, err := loadSection(c.DB, id)
		if err != nil {
			return nil, err
		}
		outcome, override := vd.Outcome, ""
		if outcome == "blocked" {
			override = strings.TrimSpace(in.Overrides[fmt.Sprint(vd.StudentID)])
			outcome = "enrol"
		}
		if cur.enrolled >= cur.capacity {
			outcome = "wait"
		}
		if _, err = c.enrol(vd.StudentID, cur, outcome, override); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE sections SET version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("section.roster", "section", id, fmt.Sprintf("Roster changed: %s (%d added, %d removed)", f.name, len(in.Add), len(in.Remove)), nil); err != nil {
		return nil, err
	}
	return s.sectionRoster(c)
}

type waitlistIn struct {
	Version int64   `json:"version"`
	Order   []int64 `json:"order"`
}

// waitlistOrder is PUT /api/sections/{id}/waitlist: the new order of the waiting enrolment ids,
// exactly the same set.
func (s *Server) waitlistOrder(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in waitlistIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if !f.acceptsChanges() {
		return nil, termClosed(c)
	}
	if in.Version != f.version {
		current, _ := s.sectionRoster(c)
		return nil, c.conflict("Someone else changed this section first. Your move was not saved; the list shows the order as it is now.",
			"Noen andre endret gruppen først. Flyttingen din er ikke lagret; listen viser rekkefølgen slik den er nå.", current)
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM enrollments WHERE section_id=? AND status='waitlisted'`, id).Scan(&n)
	seen := map[int64]bool{}
	for _, eid := range in.Order {
		var ok int
		_ = c.DB.QueryRow(`SELECT count(*) FROM enrollments WHERE id=? AND section_id=? AND status='waitlisted'`, eid, id).Scan(&ok)
		if ok == 0 || seen[eid] {
			n = -1
			break
		}
		seen[eid] = true
	}
	if n != len(in.Order) {
		return nil, c.Invalid("order", "Send every waiting student once.", "Send hver ventende elev én gang.")
	}
	for i, eid := range in.Order {
		if _, err = c.DB.Exec(`UPDATE enrollments SET waitlist_position=? WHERE id=?`, i+1, eid); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE sections SET version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("section.waitlist", "section", id, "Waiting list reordered: "+f.name, nil); err != nil {
		return nil, err
	}
	return s.sectionRoster(c)
}

// dropOne drops one enrolment and promotes when it held a place.
func (s *Server) dropOne(c *Ctx, eid int64, f sectionFacts) ([]promoted, error) {
	var status string
	if err := c.DB.QueryRow(`SELECT status FROM enrollments WHERE id=?`, eid).Scan(&status); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`UPDATE enrollments SET status='dropped',waitlist_position=NULL,dropped_at=?,version=version+1 WHERE id=?`,
		formatMoment(c.Now()), eid); err != nil {
		return nil, err
	}
	if err := c.event(eid, "dropped", ""); err != nil {
		return nil, err
	}
	if err := recount(c.DB, f.id); err != nil {
		return nil, err
	}
	if status != "enrolled" {
		return []promoted{}, nil
	}
	return c.promote(f.id)
}

type dropIn struct {
	Version int64 `json:"version"`
}

// enrolmentDrop is POST /api/enrolments/{id}/drop: version checked; drops also while grading;
// 409 termClosed in a closed term.
func (s *Server) enrolmentDrop(c *Ctx) (any, error) {
	eid, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in dropIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	var section, version int64
	var status string
	err = c.DB.QueryRow(`SELECT section_id,version,status FROM enrollments WHERE id=?`, eid).Scan(&section, &version, &status)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	f, err := loadSection(c.DB, section)
	if err != nil {
		return nil, err
	}
	if f.termStatus == "closed" {
		return nil, termClosed(c)
	}
	if in.Version != version {
		return nil, changedFirst(c, "enrolment", map[string]any{"id": eid, "version": version, "status": status})
	}
	if status != "enrolled" && status != "waitlisted" {
		return nil, c.Fail(409, "invalidTransition", "Only an enrolled or waiting student can be dropped.", "Bare en påmeldt eller ventende elev kan meldes av.")
	}
	promotions, err := s.dropOne(c, eid, f)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("enrolment.drop", "section", section, "Dropped from "+f.name, nil); err != nil {
		return nil, err
	}
	return map[string]any{"id": eid, "status": "dropped", "promoted": promotions}, nil
}

// studentEnrolments is GET /api/students/{id}/enrolments: current and past rows with the term. Who sees the
// student only in the limited view gets the sections without the final marks.
func (s *Server) studentEnrolments(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var group sql.NullInt64
	if err = c.DB.QueryRow(`SELECT group_id FROM students WHERE id=?`, id).Scan(&group); errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	} else if err != nil {
		return nil, err
	}
	marks := c.studentFull(group, c.fullGroups())
	items, err := rowsToList(c.DB, `SELECT e.id,e.version,e.section_id,s.name,s.block,c.code,t.id,t.name,t.status,e.status,
		COALESCE(e.waitlist_position,0),COALESCE(e.final_mark,'')
		FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id
		WHERE e.student_id=? ORDER BY t.starts_on DESC, s.block, s.name`,
		[]string{"id", "version", "sectionId", "section", "block", "courseCode", "termId", "term", "termStatus", "status", "position", "finalMark"}, id)
	if err != nil {
		return nil, err
	}
	for _, it := range items {
		if !marks {
			delete(it, "finalMark")
		}
		alts := []map[string]any{}
		st, _ := it["status"].(string)
		if (st == "enrolled" || st == "waitlisted") && it["termStatus"] != "closed" {
			alts, err = rowsToList(c.DB, `SELECT o.id,o.name,o.block,o.capacity,o.enrolled_count FROM sections o JOIN sections me ON me.id=?
				WHERE o.course_id=me.course_id AND o.term_id=me.term_id AND o.id<>me.id AND o.status IN ('planned','open') ORDER BY o.name`,
				[]string{"sectionId", "name", "block", "capacity", "enrolled"}, it["sectionId"])
			if err != nil {
				return nil, err
			}
		}
		it["alternatives"] = alts
	}
	return map[string]any{"items": items}, nil
}
