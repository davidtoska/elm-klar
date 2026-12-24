package main

import "strings"

const searchLimit = 8

// likePattern escapes a request text for LIKE ... ESCAPE '\'.
func likePattern(q string) string {
	return "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(strings.ToLower(q)) + "%"
}

// search answers GET /api/search?q=: up to eight hits per kind, only the kinds the user's role
// may read, and for a student only what a limited row shows (name, number, year, group; never
// contact data). Guardians are searched for the people who can write them: a teacher does not
// get them. Extensions add invoices and applications to the same answer.
//
//	{"q":"sol","groups":[{"kind":"students","items":[{"id":1,"label":"...","detail":"...","path":"/students/1"}]}]}
func (s *Server) search(c *Ctx) (any, error) {
	q := c.Param("q")
	groups := []map[string]any{}
	if len([]rune(q)) < 2 {
		return map[string]any{"q": q, "groups": groups}, nil
	}
	if len([]rune(q)) > 100 {
		return nil, c.Invalid("q", "At most 100 characters.", "Høyst 100 tegn.")
	}
	pat := likePattern(q)
	add := func(kind string, patterns int, query string) error {
		args := []any{}
		for i := 0; i < patterns; i++ {
			args = append(args, pat)
		}
		items, err := rowsToList(c.DB, query, []string{"id", "label", "detail", "path"}, append(args, searchLimit)...)
		if err != nil {
			return err
		}
		if len(items) > 0 {
			groups = append(groups, map[string]any{"kind": kind, "items": items})
		}
		return nil
	}
	if c.User.Can("student.read") {
		if err := add("students", 3, `SELECT s.id, s.first_name||' '||s.last_name, s.number||' - Year '||s.year_level||COALESCE(' - '||g.name,''), '/students/'||s.id
			FROM students s LEFT JOIN groups g ON g.id=s.group_id
			WHERE (s.sort_name LIKE ? ESCAPE '\' OR lower(s.number) LIKE ? ESCAPE '\' OR lower(s.first_name||' '||s.last_name) LIKE ? ESCAPE '\')
			ORDER BY s.sort_name, s.id LIMIT ?`); err != nil {
			return nil, err
		}
	}
	if c.User.Can("guardian.write") {
		if err := add("guardians", 2, `SELECT id, first_name||' '||last_name, email, '/guardians/'||id FROM guardians
			WHERE (sort_name LIKE ? ESCAPE '\' OR lower(email) LIKE ? ESCAPE '\') ORDER BY sort_name, id LIMIT ?`); err != nil {
			return nil, err
		}
	}
	if c.User.Can("fees.read") {
		if err := add("invoices", 2, `SELECT i.id, i.number, s.first_name||' '||s.last_name, '/fees/invoices/'||i.id FROM invoices i JOIN students s ON s.id=i.student_id
			WHERE (lower(i.number) LIKE ? ESCAPE '\' OR i.kid LIKE ? ESCAPE '\') ORDER BY i.number DESC, i.id LIMIT ?`); err != nil {
			return nil, err
		}
	}
	if c.User.Can("staff.read") {
		if err := add("staff", 2, `SELECT st.id, st.first_name||' '||st.last_name, st.number||COALESCE(' - '||d.name,''), '/staff/'||st.id
			FROM staff st LEFT JOIN departments d ON d.id=st.department_id
			WHERE (lower(st.last_name||' '||st.first_name) LIKE ? ESCAPE '\' OR lower(st.number) LIKE ? ESCAPE '\')
			ORDER BY lower(st.last_name||' '||st.first_name), st.id LIMIT ?`); err != nil {
			return nil, err
		}
	}
	if c.User.Can("course.read") {
		if err := add("courses", 2, `SELECT id, code||' '||title, 'Year '||year_level, '/courses/'||id FROM courses
			WHERE (lower(title) LIKE ? ESCAPE '\' OR lower(code) LIKE ? ESCAPE '\') ORDER BY code, id LIMIT ?`); err != nil {
			return nil, err
		}
	}
	if c.User.Can("section.read") {
		if err := add("sections", 2, `SELECT s.id, s.name, c.title||' - block '||s.block, '/sections/'||s.id
			FROM sections s JOIN courses c ON c.id=s.course_id
			WHERE (lower(s.name) LIKE ? ESCAPE '\' OR lower(c.title) LIKE ? ESCAPE '\') ORDER BY s.name, s.id LIMIT ?`); err != nil {
			return nil, err
		}
	}
	return map[string]any{"q": q, "groups": groups}, nil
}
