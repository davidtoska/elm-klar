package main

import (
	"database/sql"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// likePattern escapes % _ \ for use with ESCAPE '\'.
// KLAR-GO GAP: klar.List.Search escapes the text for one List and the package does not export
// the pattern; /api/search needs it in three queries of its own (?1 twice, a rank by number).
func likePattern(s string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + strings.ToLower(r.Replace(s)) + "%"
}

// employeeOptions answers the pick lists of the forms (a manager, the person to
// review): at most 20 employees who are not terminated, matched by name or
// number. reports=1 limits it to the signed-in person's direct reports.
func (s *Server) employeeOptions(q *req, db DB) (any, error) {
	l := klar.List{
		Columns: `e.id,e.first_name||' '||e.last_name,e.number,e.title`,
		From:    `employees e`,
		Sorts:   map[string]string{"name": byPerson},
		Sort:    "name", Key: "e.id",
	}
	l.Where(`e.status<>'terminated'`)
	l.Search(q.param("q"), `e.first_name||' '||e.last_name`, "e.number")
	if q.param("withoutAccount") == "1" {
		l.Where(`NOT EXISTS (SELECT 1 FROM users u WHERE u.employee_id=e.id)`)
	}
	if q.param("reports") == "1" {
		l.Where(`e.manager_id=?`, q.user.EmployeeID)
	}
	type option struct {
		ID     int64  `json:"id"`
		Name   string `json:"name"`
		Number string `json:"number"`
		Title  string `json:"title"`
	}
	items := []option{}
	_, err := q.All(&l, 20, func(rows *sql.Rows) error {
		var o option
		if err := rows.Scan(&o.ID, &o.Name, &o.Number, &o.Title); err != nil {
			return err
		}
		items = append(items, o)
		return nil
	})
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}
