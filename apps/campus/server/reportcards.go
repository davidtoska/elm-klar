package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"
)

// Report cards (5.5, S19): written by the close of a term, then listed per homeroom group, commented on
// by the homeroom teacher while draft, and published. A line is a copy: nothing here joins back to
// courses or staff, so a later rename never changes a card.

// writeReportCards writes one card per student with completed enrolments in the term and the lines
// copied from those enrolments. It returns the number of cards.
func writeReportCards(db DB, term int64, status, issuedOn, signatory string, published any, from, to string) (int64, error) {
	res, err := db.Exec(`INSERT INTO report_cards(student_id,term_id,status,issued_on,signatory,published_at,lessons_total,absent_days,absent_lessons,excused_lessons,late_lessons)
		SELECT st.id,?,?,?,?,?,
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ?),
		 (SELECT count(*) FROM student_days d WHERE d.student_id=st.id AND d.date BETWEEN ? AND ? AND d.marks>0 AND d.absent+d.excused=d.marks),
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ? AND m.status='absent'),
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ? AND m.status='excused'),
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ? AND m.status='late')
		FROM students st WHERE st.id IN (SELECT e.student_id FROM enrollments e JOIN sections s ON s.id=e.section_id
		 WHERE s.term_id=? AND s.status<>'cancelled' AND e.status='completed') ORDER BY st.id`,
		term, status, issuedOn, signatory, published, from, to, from, to, from, to, from, to, from, to, term)
	if err != nil {
		return 0, err
	}
	cards, _ := res.RowsAffected()
	_, err = db.Exec(`INSERT INTO report_card_lines(report_card_id,course_code,course_title,teacher_name,percent_bp,mark,credits,comment,position)
		SELECT rc.id,c.code,c.title,
		 COALESCE((SELECT st.first_name||' '||st.last_name FROM section_teachers x JOIN staff st ON st.id=x.staff_id WHERE x.section_id=s.id ORDER BY x.role,st.id LIMIT 1),''),
		 e.final_percent_bp,COALESCE(e.final_mark,''),c.credits,e.final_comment,
		 ROW_NUMBER() OVER (PARTITION BY rc.id ORDER BY c.title,s.id)-1
		FROM report_cards rc JOIN enrollments e ON e.student_id=rc.student_id JOIN sections s ON s.id=e.section_id AND s.term_id=rc.term_id
		JOIN courses c ON c.id=s.course_id
		WHERE rc.term_id=? AND e.status='completed' AND s.status<>'cancelled'`, term)
	return cards, err
}

func (c *Ctx) isOffice() bool {
	return c.User.Role == roleAdministrator || c.User.Role == roleRegistrar
}

// ownGroup: the user is the homeroom teacher of the group.
func (c *Ctx) ownGroup(group int64) bool {
	if c.User.StaffID == 0 {
		return false
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM groups WHERE id=? AND homeroom_teacher_id=?`, group, c.User.StaffID).Scan(&n)
	return n > 0
}

// cardTerm is the term of the query, or the latest closed one.
func (c *Ctx) cardTerm() (int64, error) {
	if v := c.Param("term"); v != "" {
		var id int64
		if _, err := fmt.Sscan(v, &id); err != nil {
			return 0, c.Invalid("term", "The term is a number.", "Terminen er et tall.")
		}
		return id, nil
	}
	var id int64
	_ = c.DB.QueryRow(`SELECT id FROM terms WHERE EXISTS (SELECT 1 FROM report_cards r WHERE r.term_id=terms.id) ORDER BY starts_on DESC LIMIT 1`).Scan(&id)
	return id, nil
}

// reportCardsList is GET /api/report-cards?term&group: one row per group, and with a group the cards.
func (s *Server) reportCardsList(c *Ctx) (any, error) {
	term, err := c.cardTerm()
	if err != nil {
		return nil, err
	}
	scope, args := "", []any{term}
	if c.User.Role == roleTeacher {
		scope, args = " AND g.homeroom_teacher_id=?", append(args, c.User.StaffID)
	}
	rows, err := c.DB.Query(`SELECT g.id,g.name,g.year_level,count(*),sum(r.status='draft'),sum(r.status='published')
		FROM report_cards r JOIN students st ON st.id=r.student_id JOIN groups g ON g.id=st.group_id
		WHERE r.term_id=? AND r.superseded_by IS NULL`+scope+` GROUP BY g.id ORDER BY g.year_level,g.name`, args...)
	if err != nil {
		return nil, err
	}
	groups := []map[string]any{}
	for rows.Next() {
		var id int64
		var name string
		var year, n, draft, pub int
		if err = rows.Scan(&id, &name, &year, &n, &draft, &pub); err != nil {
			rows.Close()
			return nil, err
		}
		groups = append(groups, map[string]any{"groupId": id, "name": name, "yearLevel": year, "students": n, "draft": draft, "published": pub})
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	out := map[string]any{"termId": term, "groups": groups, "items": []map[string]any{}}
	if g := c.Param("group"); g != "" {
		var gid int64
		if _, err = fmt.Sscan(g, &gid); err != nil {
			return nil, c.Invalid("group", "The group is a number.", "Gruppen er et tall.")
		}
		if c.User.Role == roleTeacher && !c.ownGroup(gid) {
			return nil, cardsNotYours(c)
		}
		items, err := rowsToList(c.DB, `SELECT r.id,r.status,r.version,st.id,st.number,st.first_name||' '||st.last_name,
			(SELECT count(*) FROM report_card_lines l WHERE l.report_card_id=r.id),r.homeroom_comment<>''
			FROM report_cards r JOIN students st ON st.id=r.student_id WHERE r.term_id=? AND st.group_id=? AND r.superseded_by IS NULL ORDER BY st.sort_name`,
			[]string{"id", "status", "version", "studentId", "number", "name", "lines", "hasComment"}, term, gid)
		if err != nil {
			return nil, err
		}
		out["items"] = items
	}
	return out, nil
}

type cardHead struct {
	id, version, student, term, group    int64
	status, issuedOn, signatory, comment string
	publishedAt                          sql.NullString
	correctedOn, reason                  sql.NullString
	supersededBy, replaces               sql.NullInt64
	lessons, days, absent, excused, late int
}

func (c *Ctx) loadCard(id int64) (cardHead, error) {
	h := cardHead{id: id}
	var group sql.NullInt64
	err := c.DB.QueryRow(`SELECT r.version,r.student_id,r.term_id,COALESCE(st.group_id,0),r.status,r.issued_on,r.signatory,r.homeroom_comment,r.published_at,
		r.lessons_total,r.absent_days,r.absent_lessons,r.excused_lessons,r.late_lessons,r.corrected_on,r.reissue_reason,r.superseded_by,
		(SELECT o.id FROM report_cards o WHERE o.superseded_by=r.id) FROM report_cards r JOIN students st ON st.id=r.student_id WHERE r.id=?`, id).
		Scan(&h.version, &h.student, &h.term, &group, &h.status, &h.issuedOn, &h.signatory, &h.comment, &h.publishedAt, &h.lessons, &h.days, &h.absent, &h.excused, &h.late, &h.correctedOn, &h.reason, &h.supersededBy, &h.replaces)
	h.group = group.Int64
	return h, err
}

func cardsNotYours(c *Ctx) error {
	return notYours(c, "This is not your own homeroom group. Its report cards are for its homeroom teacher and the office.",
		"Dette er ikke din kontaktlærerklasse. Vitnemålene er for kontaktlæreren og kontoret.")
}

// cardAccess: the office, or the homeroom teacher of the student's group.
func (c *Ctx) cardAccess(h cardHead) error {
	if c.isOffice() || (c.User.Role == roleTeacher && c.ownGroup(h.group)) {
		return nil
	}
	return cardsNotYours(c)
}

func (s *Server) reportCardGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	h, err := c.loadCard(id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err = c.cardAccess(h); err != nil {
		return nil, err
	}
	return c.cardBody(id, h)
}

// earnedCredits is what a mark gives: a pass is 2 to 6, so 1 and IV earn nothing. The card and the
// transcript both read it.
func earnedCredits(mark string, credits int64) int64 {
	if mark >= "2" && mark <= "6" {
		return credits
	}
	return 0
}

// cardBody is the card as the office, the homeroom teacher and the guardian read it.
func (c *Ctx) cardBody(id int64, h cardHead) (any, error) {
	var first, last, number, group, term, school string
	var year int
	_ = c.DB.QueryRow(`SELECT first_name,last_name,number,year_level FROM students WHERE id=?`, h.student).Scan(&first, &last, &number, &year)
	_ = c.DB.QueryRow(`SELECT COALESCE((SELECT name FROM groups WHERE id=?),'')`, h.group).Scan(&group)
	_ = c.DB.QueryRow(`SELECT name FROM terms WHERE id=?`, h.term).Scan(&term)
	_ = c.DB.QueryRow(`SELECT name FROM school_settings WHERE id=1`).Scan(&school)
	lines, err := rowsToList(c.DB, `SELECT id,course_code,course_title,teacher_name,percent_bp,mark,credits,comment FROM report_card_lines WHERE report_card_id=? ORDER BY position,id`,
		[]string{"id", "courseCode", "courseTitle", "teacherName", "percentBp", "mark", "credits", "comment"}, id)
	if err != nil {
		return nil, err
	}
	for _, l := range lines {
		mark, _ := l["mark"].(string)
		credits, _ := l["credits"].(int64)
		l["credits"] = earnedCredits(mark, credits)
	}
	card := map[string]any{"id": id, "version": h.version, "status": h.status, "studentId": h.student, "studentName": first + " " + last, "number": number,
		"yearLevel": year, "group": group, "termId": h.term, "term": term, "school": school, "issuedOn": h.issuedOn, "signatory": h.signatory,
		"publishedAt": nullString(h.publishedAt), "homeroomComment": h.comment, "lines": lines,
		"absence": map[string]any{"lessons": h.lessons, "days": h.days, "absentLessons": h.absent, "excusedLessons": h.excused, "lateLessons": h.late},
		"canEdit": h.status == "draft", "correctedOn": nullString(h.correctedOn)}
	if c.User.Role != roleGuardian {
		// why it was corrected, and the card before or after it, are for the school
		card["reissueReason"], card["supersededBy"], card["replaces"] = h.reason.String, nullInt(h.supersededBy), nullInt(h.replaces)
	}
	return card, nil
}

type cardIn struct {
	HomeroomComment string `json:"homeroomComment"`
	Version         int64  `json:"version"`
}

// reportCardPut is PUT /api/report-cards/{id}: the homeroom comment of a draft card.
func (s *Server) reportCardPut(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	h, err := c.loadCard(id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err = c.cardAccess(h); err != nil {
		return nil, err
	}
	var in cardIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	in.HomeroomComment = strings.TrimSpace(in.HomeroomComment)
	if utf8.RuneCountInString(in.HomeroomComment) > 600 {
		return nil, c.Invalid("homeroomComment", "Up to 600 characters.", "Opptil 600 tegn.")
	}
	if in.Version != h.version {
		return nil, changedFirst(c, "report card", map[string]any{"id": id, "homeroomComment": h.comment, "version": h.version, "status": h.status})
	}
	if h.status != "draft" {
		return nil, c.Fail(409, "cardPublished", "A published report card does not change.", "Et utstedt vitnemål endres ikke.")
	}
	if _, err = c.DB.Exec(`UPDATE report_cards SET homeroom_comment=?,version=version+1 WHERE id=?`, in.HomeroomComment, id); err != nil {
		return nil, err
	}
	if err = c.Audit("reportcard.comment", "report_card", id, "Changed the homeroom comment", nil); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "homeroomComment": in.HomeroomComment, "version": h.version + 1, "status": h.status}, nil
}

type publishIn struct {
	TermID  int64 `json:"termId"`
	GroupID int64 `json:"groupId"`
}

// reportCardsPublish is POST /api/report-cards/publish: the draft cards of a term, of one group or of all.
func (s *Server) reportCardsPublish(c *Ctx) (any, error) {
	var in publishIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var n int
	if err := c.DB.QueryRow(`SELECT count(*) FROM terms WHERE id=?`, in.TermID).Scan(&n); err != nil || n == 0 {
		return nil, c.Invalid("termId", "Choose a term.", "Velg en termin.")
	}
	q := `UPDATE report_cards SET status='published',published_at=?,version=version+1 WHERE term_id=? AND status='draft'`
	args := []any{c.Now().UTC().Format(time.RFC3339), in.TermID}
	if in.GroupID != 0 {
		q += ` AND student_id IN (SELECT id FROM students WHERE group_id=?)`
		args = append(args, in.GroupID)
	}
	res, err := c.DB.Exec(q, args...)
	if err != nil {
		return nil, err
	}
	published, _ := res.RowsAffected()
	if published == 0 {
		// pressed again after its answer was lost, or after a colleague did it: the cards are out
		scope, where := `SELECT count(*) FROM report_cards WHERE term_id=? AND status='published'`, []any{in.TermID}
		if in.GroupID != 0 {
			scope += ` AND student_id IN (SELECT id FROM students WHERE group_id=?)`
			where = append(where, in.GroupID)
		}
		if err = c.DB.QueryRow(scope, where...).Scan(&n); err != nil {
			return nil, err
		}
		if n > 0 {
			return c.asItIs(map[string]any{"termId": in.TermID, "groupId": in.GroupID, "published": 0}, nil)
		}
		return nil, c.Fail(409, "nothingToPublish", "There is no draft to publish.", "Det er ingen kladd å utstede.")
	}
	if err = c.Audit("reportcard.publish", "term", in.TermID, "Published "+plural(int(published), "report card", "report cards"), map[string]any{"group": in.GroupID, "cards": published}); err != nil {
		return nil, err
	}
	return map[string]any{"termId": in.TermID, "groupId": in.GroupID, "published": published}, nil
}
