package main

import (
	"encoding/csv"
	"fmt"
	"net/url"
	"strings"
)

// maxBulk is the most students one bulk action changes (6.1).
const maxBulk = 5000

// maxExportRows cuts a CSV export; a last line says so (COMMON 1.18).
const maxExportRows = 100000

// bulkIn selects students by ids or by the list's own filters ("all matching").
type bulkIn struct {
	Action  string            `json:"action"`
	GroupID *int64            `json:"groupId"`
	Status  string            `json:"status"`
	IDs     []int64           `json:"ids"`
	Except  []int64           `json:"except"`
	Query   map[string]string `json:"query"`
}

// formulaGuard puts a quote before a cell a spreadsheet would run as a formula.
func formulaGuard(s string) string {
	if s != "" && strings.ContainsRune("=+-@\t\r", rune(s[0])) {
		return "'" + s
	}
	return s
}

// exportStudents streams every student that matches the list's parameters (COMMON 1.18).
func (s *Server) exportStudents(c *Ctx) (any, error) {
	l, err := c.studentsSpec()
	if err != nil {
		return nil, err
	}
	order, err := c.orderBy(l)
	if err != nil {
		return nil, err
	}
	rows, err := c.db.Query("SELECT "+l.columns+" FROM "+l.from+l.condition()+order+" LIMIT ?", append(append([]any{}, l.args...), maxExportRows+1)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	scan := c.scanStudentRow(c.fullGroups())
	var out []studentRow
	for rows.Next() {
		r, err := scan(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	cut := len(out) > maxExportRows
	if cut {
		out = out[:maxExportRows]
	}
	if err = c.audit("export.csv", "student", 0, fmt.Sprintf("Exported %d students as CSV", len(out)), nil); err != nil {
		return nil, err
	}
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="campus-students-`+schoolDate(c.now())+`.csv"`)
	_, _ = c.w.Write([]byte("\xEF\xBB\xBF"))
	w := csv.NewWriter(c.w)
	_ = w.Write([]string{c.say("Number", "Nummer"), c.say("First name", "Fornavn"), c.say("Last name", "Etternavn"), c.say("Year", "Trinn"),
		c.say("Group", "Klasse"), c.say("Status", "Status"), c.say("Primary guardian", "Hovedkontakt"), c.say("Email", "E-post"),
		c.say("Phone", "Telefon"), c.say("Notes", "Merknader")})
	for _, r := range out {
		cells := []string{r.Number, r.FirstName, r.LastName, fmt.Sprint(r.YearLevel), r.Group, r.Status, deref(r.PrimaryGuardian), deref(r.Email), deref(r.Phone), r.notes}
		for i := range cells {
			cells[i] = formulaGuard(cells[i])
		}
		_ = w.Write(cells)
	}
	if cut {
		_ = w.Write([]string{c.say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return nil, nil
}

func deref(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}

// selection answers the ids the request names: its ids, or the students its query matches.
func (c *Ctx) selection(in *bulkIn, limit bool) ([]int64, int, error) {
	if len(in.IDs) > 0 {
		if len(in.IDs) > maxBulk {
			return nil, len(in.IDs), c.tooMany(len(in.IDs))
		}
		args := make([]any, len(in.IDs))
		for i, id := range in.IDs {
			args[i] = id
		}
		ids := []int64{}
		rows, err := c.db.Query(`SELECT id FROM students WHERE id IN (`+placeholders(len(args))+`) ORDER BY id`, args...)
		if err != nil {
			return nil, 0, err
		}
		defer rows.Close()
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				return nil, 0, err
			}
			ids = append(ids, id)
		}
		return ids, len(ids), rows.Err()
	}
	if in.Query == nil {
		return nil, 0, c.invalidParam("query", "Choose students or give a filter.", "Velg elever eller oppgi et filter.")
	}
	vals := url.Values{}
	for k, v := range in.Query {
		switch k {
		case "yearLevel", "group", "status", "q", "from", "to":
			vals.Set(k, v)
		default:
			return nil, 0, c.invalidParam("query", "Unknown filter "+k+".", "Ukjent filter "+k+".")
		}
	}
	sub := *c
	r := c.r.Clone(c.r.Context())
	r.URL.RawQuery = vals.Encode()
	sub.r = r
	l, err := sub.studentsSpec()
	if err != nil {
		return nil, 0, err
	}
	if len(in.Except) > 0 {
		args := make([]any, len(in.Except))
		for i, id := range in.Except {
			args[i] = id
		}
		l.and("s.id NOT IN ("+placeholders(len(args))+")", args...)
	}
	var total int
	if err = c.db.QueryRow("SELECT count(*) FROM "+l.from+l.condition(), l.args...).Scan(&total); err != nil {
		return nil, 0, err
	}
	if !limit {
		return nil, total, nil
	}
	if total > maxBulk {
		return nil, total, c.tooMany(total)
	}
	rows, err := c.db.Query("SELECT s.id FROM "+l.from+l.condition()+" ORDER BY s.id", l.args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	ids := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, 0, err
		}
		ids = append(ids, id)
	}
	return ids, total, rows.Err()
}

func (c *Ctx) tooMany(n int) error {
	return c.invalidParam("query", fmt.Sprintf("%d students match; narrow the filter to at most %d.", n, maxBulk),
		fmt.Sprintf("%d elever treffer; snevre inn filteret til høyst %d.", n, maxBulk))
}

// bulkCount is the count the client shows before a bulk action runs.
func (s *Server) bulkCount(c *Ctx) (any, error) {
	var in bulkIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) > 0 {
		_, n, err := c.selection(&in, true)
		if err != nil && n == 0 {
			return nil, err
		}
		return map[string]any{"count": n}, nil
	}
	_, n, err := c.selection(&in, false)
	if err != nil {
		return nil, err
	}
	return map[string]any{"count": n}, nil
}

// bulkApply changes the group or the status (leave, active) of the selected students.
func (s *Server) bulkApply(c *Ctx) (any, error) {
	var in bulkIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	switch in.Action {
	case "setGroup":
		if in.GroupID == nil {
			return nil, c.invalidParam("groupId", "Choose a group.", "Velg en klasse.")
		}
	case "setStatus":
		if in.Status != "leave" && in.Status != "active" {
			return nil, c.invalidParam("status", "Choose leave or active.", "Velg permisjon eller aktiv.")
		}
	default:
		return nil, c.invalidParam("action", "Unknown action.", "Ukjent handling.")
	}
	ids, _, err := c.selection(&in, true)
	if err != nil {
		return nil, err
	}
	if len(ids) == 0 {
		return nil, c.invalidParam("query", "No students match.", "Ingen elever treffer.")
	}
	groupYear := 0
	if in.Action == "setGroup" {
		if err = c.db.QueryRow(`SELECT year_level FROM groups WHERE id=?`, *in.GroupID).Scan(&groupYear); err != nil {
			return nil, c.invalidParam("groupId", "Unknown group.", "Ukjent klasse.")
		}
	}
	type pending struct {
		id     int64
		before map[string]any
	}
	todo := make([]pending, 0, len(ids))
	bad := 0
	for _, id := range ids {
		st, err := studentState(c.db, id)
		if err != nil {
			return nil, err
		}
		if in.Action == "setGroup" && st["yearLevel"].(int) != groupYear {
			bad++
		}
		if in.Action == "setStatus" && (st["status"] == "graduated" || st["status"] == "withdrawn") {
			bad++
		}
		todo = append(todo, pending{id, st})
	}
	if bad > 0 {
		field := "groupId"
		en, nb := fmt.Sprintf("%d selected students are in another year than the group.", bad), fmt.Sprintf("%d valgte elever går på et annet trinn enn klassen.", bad)
		if in.Action == "setStatus" {
			field = "status"
			en, nb = fmt.Sprintf("%d selected students have graduated or withdrawn.", bad), fmt.Sprintf("%d valgte elever er ferdige eller utmeldt.", bad)
		}
		return nil, c.invalidParam(field, en, nb)
	}
	for _, p := range todo {
		if in.Action == "setGroup" {
			_, err = c.db.Exec(`UPDATE students SET group_id=?,version=version+1 WHERE id=?`, *in.GroupID, p.id)
		} else {
			_, err = c.db.Exec(`UPDATE students SET status=?,version=version+1 WHERE id=?`, in.Status, p.id)
		}
		if err != nil {
			return nil, err
		}
		after, err := studentState(c.db, p.id)
		if err != nil {
			return nil, err
		}
		if err = c.audit("student.bulk", "student", p.id, fmt.Sprintf("Bulk %s: %v %v", in.Action, p.before["firstName"], p.before["lastName"]), diff(p.before, after)); err != nil {
			return nil, err
		}
	}
	return map[string]any{"count": len(todo)}, nil
}
