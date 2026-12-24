package main

import (
	"database/sql"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

// S34: a published report card is corrected by a new card that takes its place; every card of a group in
// one answer for the print; the transcript over the closed terms; and the undo of a bulk excuse.

var cardMarks = []string{"6", "5", "4", "3", "2", "1", "IV"}

type reissueLine struct {
	ID        int64  `json:"id"`
	Mark      string `json:"mark"`
	PercentBp *int   `json:"percentBp"`
	Comment   string `json:"comment"`
}

type reissueIn struct {
	Version int64         `json:"version"`
	Reason  string        `json:"reason"`
	Lines   []reissueLine `json:"lines"`
}

// reportCardReissue is POST /api/report-cards/{id}/reissue: the lines that change, and why. The old card
// is kept as superseded; the new one has the old issue date and the day of the correction. The enrolments
// of the closed term are not changed (3.2).
func (s *Server) reportCardReissue(c *Ctx) (any, error) {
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
	var in reissueIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if h.supersededBy.Valid {
		return nil, c.Fail(409, "cardSuperseded", "This card is already replaced by a newer one.", "Vitnemålet er allerede erstattet av et nyere.")
	}
	if h.status != "published" {
		return nil, c.Fail(409, "cardNotPublished", "Only a published card is reissued. A draft can still be changed.", "Bare et utstedt vitnemål utstedes på nytt. En kladd kan fortsatt endres.")
	}
	if in.Version != h.version {
		return nil, conflictOf(c, "reportCard", map[string]any{"id": id, "version": h.version, "status": h.status})
	}
	old, err := c.cardLines(id)
	if err != nil {
		return nil, err
	}
	f := c.Fields()
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" || utf8.RuneCountInString(in.Reason) > 300 {
		f.Add("reason", "Say why the card is corrected (up to 300 characters).", "Skriv hvorfor vitnemålet rettes (opptil 300 tegn).")
	}
	changes := []map[string]any{}
	next := slices.Clone(old)
	for i, l := range in.Lines {
		key := fmt.Sprintf("lines.%d", i)
		at := slices.IndexFunc(next, func(x cardLine) bool { return x.id == l.ID })
		if at < 0 {
			f.Add(key+".id", "This course is not on the card.", "Faget står ikke på vitnemålet.")
			continue
		}
		if !slices.Contains(cardMarks, l.Mark) {
			f.Add(key+".mark", "Choose a mark from 1 to 6, or IV.", "Velg en karakter fra 1 til 6, eller IV.")
		}
		if l.PercentBp != nil && (*l.PercentBp < 0 || *l.PercentBp > 10000) {
			f.Add(key+".percentBp", "The percent is between 0 and 100.", "Prosenten er mellom 0 og 100.")
		}
		l.Comment = strings.TrimSpace(l.Comment)
		if utf8.RuneCountInString(l.Comment) > 300 {
			f.Add(key+".comment", "Up to 300 characters.", "Opptil 300 tegn.")
		}
		was := next[at]
		now := was
		now.mark, now.comment, now.percent = l.Mark, l.Comment, sql.NullInt64{}
		if l.PercentBp != nil {
			now.percent = sql.NullInt64{Int64: int64(*l.PercentBp), Valid: true}
		}
		for _, x := range []struct{ field, from, to string }{{"mark", was.mark, now.mark}, {"percent", bpText(was.percent), bpText(now.percent)}, {"comment", was.comment, now.comment}} {
			if x.from != x.to {
				changes = append(changes, map[string]any{"field": was.title + ": " + x.field, "from": x.from, "to": x.to})
			}
		}
		next[at] = now
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if len(changes) == 0 {
		return nil, c.Invalid("lines", "Nothing is changed on the card.", "Ingenting er endret på vitnemålet.")
	}
	today := schoolDate(c.Now())
	// the old card leaves the unique index of current cards before the new one enters it
	if _, err = c.DB.Exec(`UPDATE report_cards SET superseded_by=id,version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO report_cards(student_id,term_id,status,issued_on,signatory,published_at,homeroom_comment,lessons_total,absent_days,
		absent_lessons,excused_lessons,late_lessons,corrected_on,reissue_reason)
		SELECT student_id,term_id,'published',issued_on,signatory,?,homeroom_comment,lessons_total,absent_days,absent_lessons,excused_lessons,late_lessons,?,?
		FROM report_cards WHERE id=?`, c.Now().UTC().Format(time.RFC3339), today, in.Reason, id)
	if err != nil {
		return nil, err
	}
	created, _ := res.LastInsertId()
	if _, err = c.DB.Exec(`UPDATE report_cards SET superseded_by=? WHERE id=?`, created, id); err != nil {
		return nil, err
	}
	for i, l := range next {
		if _, err = c.DB.Exec(`INSERT INTO report_card_lines(report_card_id,course_code,course_title,teacher_name,percent_bp,mark,credits,comment,position)
			VALUES(?,?,?,?,?,?,?,?,?)`, created, l.code, l.title, l.teacher, nullInt(l.percent), l.mark, l.credits, l.comment, i); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("reportcard.reissue", "report_card", created, "Reissued a report card: "+in.Reason, changes); err != nil {
		return nil, err
	}
	h, err = c.loadCard(created)
	if err != nil {
		return nil, err
	}
	return c.cardBody(created, h)
}

func bpText(v sql.NullInt64) string {
	if !v.Valid {
		return ""
	}
	return fmt.Sprintf("%.1f %%", float64(v.Int64)/100)
}

type cardLine struct {
	id                                  int64
	code, title, teacher, mark, comment string
	percent                             sql.NullInt64
	credits                             int
}

func (c *Ctx) cardLines(card int64) ([]cardLine, error) {
	rows, err := c.DB.Query(`SELECT id,course_code,course_title,teacher_name,percent_bp,mark,credits,comment FROM report_card_lines WHERE report_card_id=? ORDER BY position,id`, card)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []cardLine{}
	for rows.Next() {
		var l cardLine
		if err = rows.Scan(&l.id, &l.code, &l.title, &l.teacher, &l.percent, &l.mark, &l.credits, &l.comment); err != nil {
			return nil, err
		}
		out = append(out, l)
	}
	return out, rows.Err()
}

// reportCardsPrint is GET /api/report-cards/print?term&group: every current card of a group, whole.
func (s *Server) reportCardsPrint(c *Ctx) (any, error) {
	term, err := c.cardTerm()
	if err != nil {
		return nil, err
	}
	groups, err := c.Ints("group")
	if err != nil {
		return nil, err
	}
	if len(groups) != 1 {
		return nil, c.Invalid("group", "Choose a group.", "Velg en klasse.")
	}
	if !c.isOffice() && !c.ownGroup(groups[0]) {
		return nil, forbidden(c, "reportcard.read (own homeroom group)")
	}
	ids, err := c.idList(`SELECT r.id FROM report_cards r JOIN students st ON st.id=r.student_id
		WHERE r.term_id=? AND st.group_id=? AND r.superseded_by IS NULL ORDER BY st.sort_name,st.id`, term, groups[0])
	if err != nil {
		return nil, err
	}
	cards := make([]any, 0, len(ids))
	for _, id := range ids {
		h, err := c.loadCard(id)
		if err != nil {
			return nil, err
		}
		body, err := c.cardBody(id, h)
		if err != nil {
			return nil, err
		}
		cards = append(cards, body)
	}
	return map[string]any{"termId": term, "groupId": groups[0], "cards": cards}, nil
}

func (c *Ctx) idList(query string, args ...any) ([]int64, error) {
	rows, err := c.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	ids := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

// transcript is GET /api/students/{id}/transcript: the published cards of the closed terms, oldest first. A
// line earns its credits with a pass mark (2 to 6, as the grades report counts); the totals add up the lines.
func (s *Server) transcript(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var first, last, number, born, group, school string
	var groupID int64
	var year int
	err = c.DB.QueryRow(`SELECT s.first_name,s.last_name,s.number,s.date_of_birth,s.year_level,COALESCE(s.group_id,0),COALESCE(g.name,''),
		(SELECT name FROM school_settings WHERE id=1) FROM students s LEFT JOIN groups g ON g.id=s.group_id WHERE s.id=?`, id).
		Scan(&first, &last, &number, &born, &year, &groupID, &group, &school)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if !c.isOffice() && !c.ownGroup(groupID) {
		return nil, forbidden(c, "reportcard.read (own homeroom group)")
	}
	terms, err := rowsToList(c.DB, `SELECT r.id,t.name,r.issued_on,r.corrected_on FROM report_cards r JOIN terms t ON t.id=r.term_id
		WHERE r.student_id=? AND r.status='published' AND r.superseded_by IS NULL AND t.status='closed' ORDER BY t.starts_on`,
		[]string{"cardId", "term", "issuedOn", "correctedOn"}, id)
	if err != nil {
		return nil, err
	}
	total := 0
	for _, t := range terms {
		lines, err := c.cardLines(t["cardId"].(int64))
		if err != nil {
			return nil, err
		}
		sum, items := 0, []map[string]any{}
		for _, l := range lines {
			earned := 0
			if l.mark >= "2" && l.mark <= "6" {
				earned = l.credits
			}
			sum += earned
			items = append(items, map[string]any{"courseCode": l.code, "courseTitle": l.title, "mark": l.mark, "credits": earned})
		}
		t["lines"], t["credits"] = items, sum
		total += sum
	}
	return map[string]any{"studentId": id, "studentName": first + " " + last, "number": number, "dateOfBirth": born, "yearLevel": year,
		"group": group, "school": school, "today": schoolDate(c.Now()), "terms": terms, "credits": total}, nil
}

// excuseRevert is POST /api/attendance/batches/{id}/revert: within a day of a bulk excuse, its marks are
// what they were. A mark somebody has changed since has left the batch and stays as it is.
func (s *Server) excuseRevert(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var at, reason string
	var count int
	var reverted sql.NullString
	err = c.DB.QueryRow(`SELECT at,reason,count,reverted_at FROM excuse_batches WHERE id=?`, id).Scan(&at, &reason, &count, &reverted)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if reverted.Valid {
		return nil, c.Fail(409, "batchReverted", "This change is already undone.", "Endringen er allerede angret.")
	}
	made, err := time.Parse(time.RFC3339, at)
	if err != nil {
		return nil, err
	}
	if c.Now().Sub(made) > 24*time.Hour {
		return nil, c.Fail(409, "batchTooOld", "A bulk change can be undone for 24 hours. Change the marks in the registers.", "En masseendring kan angres i 24 timer. Endre fraværet i listene.")
	}
	marks, err := c.idList(`SELECT id FROM attendance_marks WHERE batch_id=? AND status='excused' ORDER BY id`, id)
	if err != nil {
		return nil, err
	}
	touched, err := c.touchedBy(marks)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE attendance_marks SET status=status_before,minutes_late=minutes_before,note=note_before,batch_id=NULL,version=version+1
		WHERE batch_id=? AND status='excused'`, id); err != nil {
		return nil, err
	}
	if err = c.recountTouched(touched); err != nil {
		return nil, err
	}
	// a notice recorded since the bulk change covers the restored marks as it would have then
	for _, student := range touched.students() {
		var newer int
		if err = c.DB.QueryRow(`SELECT count(*) FROM absence_notices WHERE student_id=? AND recorded_at>=?`, student, at).Scan(&newer); err != nil {
			return nil, err
		}
		if newer == 0 {
			continue
		}
		if _, err = c.reconcileNotices(student); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE excuse_batches SET reverted_at=? WHERE id=?`, formatMoment(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.Audit("attendance.revert", "attendance", id, fmt.Sprintf("Undid a bulk excuse of %d marks: %d set back", count, len(marks)),
		map[string]any{"count": len(marks), "reason": reason}); err != nil {
		return nil, err
	}
	return map[string]any{"count": len(marks), "changedSince": count - len(marks)}, nil
}

// marksTouched is where a set of marks is counted: their lessons, and the students per day.
type marksTouched struct {
	lessons map[int64]bool
	days    map[string]map[int64]bool
}

func (t marksTouched) students() []int64 {
	seen := map[int64]bool{}
	for _, set := range t.days {
		for id := range set {
			seen[id] = true
		}
	}
	out := make([]int64, 0, len(seen))
	for id := range seen {
		out = append(out, id)
	}
	slices.Sort(out)
	return out
}

func (c *Ctx) touchedBy(marks []int64) (marksTouched, error) {
	t := marksTouched{map[int64]bool{}, map[string]map[int64]bool{}}
	for chunk := range slices.Chunk(marks, 500) {
		rows, err := c.DB.Query(`SELECT lesson_id,date,student_id FROM attendance_marks WHERE id IN (`+placeholders(len(chunk))+`)`, int64s(chunk)...)
		if err != nil {
			return t, err
		}
		for rows.Next() {
			var lesson, student int64
			var date string
			if err = rows.Scan(&lesson, &date, &student); err != nil {
				rows.Close()
				return t, err
			}
			t.lessons[lesson] = true
			if t.days[date] == nil {
				t.days[date] = map[int64]bool{}
			}
			t.days[date][student] = true
		}
		if err = rows.Close(); err != nil {
			return t, err
		}
	}
	return t, nil
}

func (c *Ctx) recountTouched(t marksTouched) error {
	for id := range t.lessons {
		if err := c.recountLesson(id); err != nil {
			return err
		}
	}
	for date, set := range t.days {
		students := make([]any, 0, len(set))
		for id := range set {
			students = append(students, id)
		}
		if err := c.recountDays(date, students); err != nil {
			return err
		}
	}
	return nil
}
