package main

import "fmt"

const searchLimit = 8

// search answers GET /api/search?q=: up to eight hits per kind and whether there are more, only the kinds the user's role
// may read, and for a student only what a limited row shows (name, number, year, group; never
// contact data). Guardians are searched for the people who can write them: a teacher does not
// get them. Extensions add invoices and applications to the same answer.
//
//	{"q":"sol","groups":[{"kind":"students","more":false,"items":[{"id":1,"label":"...","detail":"...","path":"/students/1"}]}]}
func (s *Server) search(c *Ctx) (any, error) {
	q := c.Param("q")
	groups := []map[string]any{}
	if len([]rune(q)) < 2 {
		return map[string]any{"q": q, "groups": groups}, nil
	}
	if len([]rune(q)) > 100 {
		return nil, c.Invalid("q", "At most 100 characters.", "Høyst 100 tegn.")
	}
	// add runs head, the condition that the columns hold every word of the search, and order.
	add := func(kind, head, order string, columns ...string) error {
		found, args := matchWords(q, personText(columns...))
		items, err := rowsToList(c.DB, head+" WHERE "+found+" ORDER BY "+order+" LIMIT ?", []string{"id", "label", "detail", "path"}, append(args, searchLimit+1)...)
		if err != nil {
			return err
		}
		more := len(items) > searchLimit
		if more {
			items = items[:searchLimit]
		}
		if len(items) > 0 {
			groups = append(groups, map[string]any{"kind": kind, "more": more, "items": items})
		}
		return nil
	}
	// the year level of a column in the words of the language, as SQL
	year := func(column string) string { return c.Say("'Year '||"+column, column+"||'. trinn'") }
	if c.User.Can("student.read") {
		if err := add("students", `SELECT s.id, s.first_name||' '||s.last_name, s.number||' - '||`+year("s.year_level")+`||COALESCE(' - '||g.name,''), '/students/'||s.id
			FROM students s LEFT JOIN groups g ON g.id=s.group_id`,
			"s.sort_name, s.id", "s.first_name", "s.last_name", "s.number"); err != nil {
			return nil, err
		}
	}
	if c.User.Can("guardian.write") {
		if err := add("guardians", `SELECT id, first_name||' '||last_name, email, '/guardians/'||id FROM guardians`,
			"sort_name, id", "first_name", "last_name", "email"); err != nil {
			return nil, err
		}
	}
	if c.User.Can("fees.read") {
		if err := add("invoices", `SELECT i.id, i.number, s.first_name||' '||s.last_name, '/fees/invoices/'||i.id FROM invoices i JOIN students s ON s.id=i.student_id`,
			"i.number DESC, i.id", "i.number", "i.kid"); err != nil {
			return nil, err
		}
	}
	if c.User.Can("staff.read") {
		if err := add("staff", `SELECT st.id, st.first_name||' '||st.last_name, st.number||COALESCE(' - '||d.name,''), '/staff/'||st.id
			FROM staff st LEFT JOIN departments d ON d.id=st.department_id`,
			"lower(st.last_name||' '||st.first_name), st.id", "st.first_name", "st.last_name", "st.number"); err != nil {
			return nil, err
		}
	}
	if c.User.Can("course.read") {
		if err := add("courses", `SELECT id, code||' '||title, `+year("year_level")+`, '/courses/'||id FROM courses`,
			"code, id", "title", "code"); err != nil {
			return nil, err
		}
	}
	if c.User.Can("section.read") {
		// a section has the same name in every term: the term is in the row, and the one of today comes first
		current := fmt.Sprintf("t.id=%d DESC", currentTermID(c.DB, schoolDate(c.Now())))
		if err := add("sections", `SELECT s.id, s.name, c.title||' - '||t.name||' - `+c.Say("block", "blokk")+` '||s.block, '/sections/'||s.id
			FROM sections s JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id`,
			current+", t.starts_on DESC, s.name, s.id", "s.name", "c.title"); err != nil {
			return nil, err
		}
	}
	return map[string]any{"q": q, "groups": groups}, nil
}
