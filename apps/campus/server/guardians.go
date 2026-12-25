package main

import (
	klar "github.com/davidtoska/elm-klar/klar-go"

	"database/sql"
	"errors"
)

// visibleGuardianCond narrows guardians to those a teacher may read: guardians of
// full-view students (section 2). Administrators and registrars see every guardian.
func (c *Ctx) visibleGuardianCond() (string, []any) {
	if c.User.Role != roleTeacher {
		return "", nil
	}
	groups := c.fullGroups()
	if len(groups) == 0 {
		return "0", nil
	}
	args := []any{}
	for g := range groups {
		args = append(args, g)
	}
	return `EXISTS (SELECT 1 FROM student_guardians sg JOIN students st ON st.id=sg.student_id
		WHERE sg.guardian_id=g.id AND st.group_id IN (` + placeholders(len(args)) + `))`, args
}

// guardianAccess: a teacher reads the guardians of the students they teach.
func (c *Ctx) guardianAccess(id int64) error {
	cond, args := c.visibleGuardianCond()
	if cond == "" {
		return nil
	}
	var n int
	if err := c.DB.QueryRow(`SELECT count(*) FROM guardians g WHERE g.id=? AND `+cond, append([]any{id}, args...)...).Scan(&n); err != nil {
		return err
	}
	if n == 0 {
		return notYours(c, "You do not teach a child of this guardian. Contact details and messages are not shown.",
			"Du underviser ingen av barna til denne foresatte. Kontaktopplysninger og meldinger vises ikke.")
	}
	return nil
}

// guardianOpen is what a guardian has open in one currency (S30).
func guardianOpen(currency string) string {
	return `COALESCE((SELECT sum(` + openSQL + `) FROM invoices i WHERE i.guardian_id=g.id AND i.currency='` + currency + `'),0)`
}

func (s *Server) guardiansList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `g.id,g.first_name,g.last_name,g.email,g.phone,g.language,g.version,
			(SELECT count(*) FROM student_guardians sg WHERE sg.guardian_id=g.id),
			` + guardianOpen("NOK") + `,` + guardianOpen("EUR"),
		From:  `guardians g`,
		Sorts: map[string]string{"name": "g.sort_name", "children": "(SELECT count(*) FROM student_guardians sg WHERE sg.guardian_id=g.id)"},
		Sort:  "name", Key: "g.id",
	}
	if cond, args := c.visibleGuardianCond(); cond != "" {
		l.Where(cond, args...)
	}
	c.searchPeople(l, "g.first_name", "g.last_name", "g.email")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var id, version, children, nok, eur int64
		var first, last, email, phone, lang string
		if err := rows.Scan(&id, &first, &last, &email, &phone, &lang, &version, &children, &nok, &eur); err != nil {
			return nil, err
		}
		row := map[string]any{"id": id, "firstName": first, "lastName": last, "email": email, "phone": phone,
			"language": lang, "version": version, "children": children}
		if c.User.Can("fees.read") {
			open := []studentMoney{}
			for _, m := range []studentMoney{{nok, "NOK"}, {eur, "EUR"}} {
				if m.Minor != 0 {
					open = append(open, m)
				}
			}
			row["openBalance"] = open
		}
		return row, nil
	})
}

func (s *Server) guardianGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var first, last, email, phone, address, postal, city, lang string
	var version int64
	err = c.DB.QueryRow(`SELECT first_name,last_name,email,phone,address,postal_code,city,language,version FROM guardians WHERE id=?`, id).
		Scan(&first, &last, &email, &phone, &address, &postal, &city, &lang, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err = c.guardianAccess(id); err != nil {
		return nil, err
	}
	children, err := rowsToList(c.DB, `SELECT st.id,st.number,st.first_name,st.last_name,st.year_level,COALESCE(gr.name,''),st.status,
		sg.relation,sg.is_primary,sg.is_billing,sg.receives_messages,sg.portal_access
		FROM student_guardians sg JOIN students st ON st.id=sg.student_id LEFT JOIN groups gr ON gr.id=st.group_id
		WHERE sg.guardian_id=? ORDER BY st.sort_name, st.id`,
		[]string{"id", "number", "firstName", "lastName", "yearLevel", "group", "status", "relation", "isPrimary", "isBilling", "receivesMessages", "portalAccess"}, id)
	if err != nil {
		return nil, err
	}
	for _, ch := range children {
		for _, k := range []string{"isPrimary", "isBilling", "receivesMessages", "portalAccess"} {
			ch[k] = ch[k] == int64(1)
		}
	}
	trail, err := c.trailOf("guardian", id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "firstName": first, "lastName": last, "email": email, "phone": phone, "address": address,
		"postalCode": postal, "city": city, "language": lang, "version": version, "children": children, "trail": trail}, nil
}
