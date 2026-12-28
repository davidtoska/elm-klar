package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"net/url"
	"sort"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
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
	scan := c.scanStudentRow(c.fullGroups())
	out := []studentRow{}
	total, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		r, err := scan(rows)
		out = append(out, r)
		return err
	})
	if err != nil {
		return nil, err
	}
	cut := total > maxExportRows
	if err = c.Audit("export.csv", "student", 0, "Exported "+plural(len(out), "student", "students")+" as CSV", nil); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{c.Say("Number", "Nummer"), c.Say("First name", "Fornavn"), c.Say("Last name", "Etternavn"), c.Say("Year", "Trinn"),
		c.Say("Group", "Klasse"), c.Say("Status", "Status"), c.Say("Primary guardian", "Hovedkontakt"), c.Say("Email", "E-post"),
		c.Say("Phone", "Telefon"), c.Say("Notes", "Merknader")})
	for _, r := range out {
		cells := []string{r.Number, r.FirstName, r.LastName, fmt.Sprint(r.YearLevel), r.Group, r.Status, deref(r.PrimaryGuardian), deref(r.Email), deref(r.Phone), r.notes}
		for i := range cells {
			cells[i] = formulaGuard(cells[i])
		}
		_ = w.Write(cells)
	}
	if cut {
		_ = w.Write([]string{c.Say("The export stops at 100,000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return klar.File{Name: "campus-students-" + schoolDate(c.Now()) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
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
		rows, err := c.DB.Query(`SELECT id FROM students WHERE id IN (`+placeholders(len(args))+`) ORDER BY id`, args...)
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
		return nil, 0, c.Invalid("query", "Choose students or give a filter.", "Velg elever eller oppgi et filter.")
	}
	vals := url.Values{}
	for k, v := range in.Query {
		switch k {
		case "yearLevel", "group", "status", "q", "from", "to":
			vals.Set(k, v)
		default:
			return nil, 0, c.Invalid("query", "Unknown filter "+k+".", "Ukjent filter "+k+".")
		}
	}
	c.R.URL.RawQuery = vals.Encode()
	l, err := c.studentsSpec()
	if err != nil {
		return nil, 0, err
	}
	if len(in.Except) > 0 {
		args := make([]any, len(in.Except))
		for i, id := range in.Except {
			args[i] = id
		}
		l.Where("s.id NOT IN ("+placeholders(len(args))+")", args...)
	}
	l.Columns = "s.id"
	if !limit {
		total, err := c.All(l, 0, nil)
		return nil, total, err
	}
	ids := []int64{}
	total, err := c.All(l, maxBulk, func(rows *sql.Rows) error {
		var id int64
		err := rows.Scan(&id)
		ids = append(ids, id)
		return err
	})
	if err != nil {
		return nil, 0, err
	}
	if total > maxBulk {
		return nil, total, c.tooMany(total)
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	return ids, total, nil
}

func (c *Ctx) tooMany(n int) error {
	return c.Invalid("query", fmt.Sprintf("%d students match; narrow the filter to at most %d.", n, maxBulk),
		fmt.Sprintf("%d elever treffer; snevre inn filteret til høyst %d.", n, maxBulk))
}

// bulkCount is the count the client shows before a bulk action runs.
func (s *Server) bulkCount(c *Ctx) (any, error) {
	var in bulkIn
	if err := c.Decode(&in); err != nil {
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	switch in.Action {
	case "setGroup":
		if in.GroupID == nil {
			return nil, c.Invalid("groupId", "Choose a group.", "Velg en klasse.")
		}
	case "setStatus":
		if in.Status != "leave" && in.Status != "active" {
			return nil, c.Invalid("status", "Choose leave or active.", "Velg permisjon eller aktiv.")
		}
	default:
		return nil, c.Invalid("action", "Unknown action.", "Ukjent handling.")
	}
	ids, _, err := c.selection(&in, true)
	if err != nil {
		return nil, err
	}
	if len(ids) == 0 && len(in.IDs) == 0 {
		// pressed again after its answer was lost: a filter on what was changed has no match now
		return c.asItIs(map[string]any{"count": 0}, nil)
	}
	if len(ids) == 0 {
		return nil, c.Invalid("query", "No students match.", "Ingen elever treffer.")
	}
	groupYear := 0
	if in.Action == "setGroup" {
		if err = c.DB.QueryRow(`SELECT year_level FROM groups WHERE id=?`, *in.GroupID).Scan(&groupYear); err != nil {
			return nil, c.Invalid("groupId", "Unknown group.", "Ukjent klasse.")
		}
	}
	type pending struct {
		id     int64
		before map[string]any
	}
	todo := make([]pending, 0, len(ids))
	bad := 0
	for _, id := range ids {
		st, err := studentState(c.DB, id)
		if err != nil {
			return nil, err
		}
		if in.Action == "setGroup" && st["yearLevel"].(int) != groupYear {
			bad++
		}
		if in.Action == "setStatus" && (st["status"] == "graduated" || st["status"] == "withdrawn" || st["status"] == "admitted") {
			bad++
		}
		todo = append(todo, pending{id, st})
	}
	if bad > 0 {
		field := "groupId"
		en := plural(bad, "selected student is", "selected students are") + " in another year than the group."
		nb := plural(bad, "valgt elev", "valgte elever") + " går på et annet trinn enn klassen."
		if in.Action == "setStatus" {
			field = "status"
			en = plural(bad, "selected student has", "selected students have") + " graduated, withdrawn or not started."
			nb = plural(bad, "valgt elev er ferdig, utmeldt eller ikke begynt.", "valgte elever er ferdige, utmeldt eller ikke begynt.")
		}
		return nil, c.Invalid(field, en, nb)
	}
	what := "Group"
	if in.Action == "setStatus" {
		what = "Status"
	}
	changed := 0
	for _, p := range todo {
		if in.Action == "setGroup" && fmt.Sprint(p.before["groupId"]) == fmt.Sprint(*in.GroupID) || in.Action == "setStatus" && p.before["status"] == in.Status {
			continue // it is so already: no new version, no row in the log
		}
		changed++
		if in.Action == "setGroup" {
			_, err = c.DB.Exec(`UPDATE students SET group_id=?,version=version+1 WHERE id=?`, *in.GroupID, p.id)
		} else {
			_, err = c.DB.Exec(`UPDATE students SET status=?,version=version+1 WHERE id=?`, in.Status, p.id)
		}
		if err != nil {
			return nil, err
		}
		after, err := studentState(c.DB, p.id)
		if err != nil {
			return nil, err
		}
		if err = c.Audit("student.bulk", "student", p.id, fmt.Sprintf("%s set for several: %v %v", what, p.before["firstName"], p.before["lastName"]), diff(p.before, after)); err != nil {
			return nil, err
		}
	}
	if changed == 0 {
		c.NoAudit()
	}
	return map[string]any{"count": len(todo)}, nil
}
