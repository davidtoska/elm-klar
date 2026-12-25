package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
	"strconv"
	"strings"
)

// An audience is a list of nodes: the whole school, a year level, a homeroom group or a section.
// It is stored with the label the sender saw, so the list never has to look the names up again.
type audienceNode struct {
	Kind  string `json:"kind"`
	ID    int64  `json:"id"`
	Label string `json:"label"`
}

// recipient is one guardian who will get a message, with the student they are reached through.
type recipient struct {
	Guardian, Student int64
	Language          string
}

// allowedNode says whether the user may address the node: the office anyone, a teacher the
// own homeroom group and the own sections of the current term.
func (c *Ctx) allowedNode(n audienceNode) bool {
	if c.User.Role != roleTeacher {
		return true
	}
	if c.User.StaffID == 0 {
		return false
	}
	var count int
	switch n.Kind {
	case "group":
		_ = c.DB.QueryRow(`SELECT count(*) FROM groups WHERE id=? AND homeroom_teacher_id=?`, n.ID, c.User.StaffID).Scan(&count)
	case "student":
		var group sql.NullInt64
		_ = c.DB.QueryRow(`SELECT group_id FROM students WHERE id=?`, n.ID).Scan(&group)
		return c.studentFull(group, c.fullGroups())
	case "section":
		_ = c.DB.QueryRow(`SELECT count(*) FROM section_teachers t JOIN sections s ON s.id=t.section_id
			WHERE t.section_id=? AND t.staff_id=? AND s.term_id=?`, n.ID, c.User.StaffID, currentTermID(c.DB, schoolDate(c.Now()))).Scan(&count)
	}
	return count > 0
}

// resolveAudience checks every node (known, allowed) and fills in its label.
func (c *Ctx) resolveAudience(nodes []audienceNode) ([]audienceNode, error) {
	out := []audienceNode{}
	seen := map[string]bool{}
	for _, n := range nodes {
		key := n.Kind + ":" + strconv.FormatInt(n.ID, 10)
		if seen[key] {
			continue
		}
		seen[key] = true
		var label string
		var err error
		switch n.Kind {
		case "school":
			n.ID, label = 0, c.Say("Whole school", "Hele skolen")
		case "year":
			if n.ID < 8 || n.ID > 13 {
				return nil, c.Invalid("audience", "Choose a year from 8 to 13.", "Velg et årstrinn fra 8 til 13.")
			}
			label = fmt.Sprintf("%s %d", c.Say("Year", "Trinn"), n.ID)
		case "group":
			err = c.DB.QueryRow(`SELECT name FROM groups WHERE id=?`, n.ID).Scan(&label)
			label = c.Say("Group ", "Klasse ") + label
		case "section":
			err = c.DB.QueryRow(`SELECT name FROM sections WHERE id=?`, n.ID).Scan(&label)
		case "student":
			err = c.DB.QueryRow(`SELECT first_name||' '||last_name FROM students WHERE id=?`, n.ID).Scan(&label)
		default:
			return nil, c.Invalid("audience", "Unknown audience.", "Ukjent mottakergruppe.")
		}
		if err != nil {
			return nil, c.Invalid("audience", "That group or section does not exist.", "Gruppen eller undervisningsgruppen finnes ikke.")
		}
		if !c.allowedNode(n) {
			return nil, notYours(c, "You write only to the guardians of your own sections and your homeroom group.",
				"Du skriver bare til de foresatte i dine egne undervisningsgrupper og din kontaktlærerklasse.")
		}
		n.Label = label
		out = append(out, n)
	}
	return out, nil
}

// audienceFor is the stored audience with its labels in the reader's language: they were written in the
// language of the person who saved the message.
func (c *Ctx) audienceFor(stored string) []audienceNode {
	nodes := parseAudience(stored)
	for i := range nodes {
		n := &nodes[i]
		switch n.Kind {
		case "school":
			n.Label = c.Say("Whole school", "Hele skolen")
		case "year":
			n.Label = fmt.Sprintf("%s %d", c.Say("Year", "Trinn"), n.ID)
		case "group":
			n.Label = c.Say("Group ", "Klasse ") + strings.TrimPrefix(strings.TrimPrefix(n.Label, "Group "), "Klasse ")
		}
	}
	return nodes
}

func parseAudience(stored string) []audienceNode {
	var nodes []audienceNode
	if json.Unmarshal([]byte(stored), &nodes) != nil || nodes == nil {
		return []audienceNode{}
	}
	return nodes
}

// expandAudience lists the guardians of the active students in the audience who receive
// messages, once each (a guardian of two children in it is reached through the elder id).
func expandAudience(db DB, nodes []audienceNode) ([]recipient, error) {
	found := map[int64]recipient{}
	for _, n := range nodes {
		var cond string
		var args []any
		switch n.Kind {
		case "school":
			cond = "1=1"
		case "year":
			cond, args = "st.year_level=?", []any{n.ID}
		case "group":
			cond, args = "st.group_id=?", []any{n.ID}
		case "student":
			cond, args = "st.id=?", []any{n.ID}
		case "section":
			cond, args = "st.id IN (SELECT student_id FROM enrollments WHERE section_id=? AND status='enrolled')", []any{n.ID}
		default:
			continue
		}
		rows, err := db.Query(`SELECT sg.guardian_id, MIN(sg.student_id), gu.language
			FROM student_guardians sg JOIN students st ON st.id=sg.student_id JOIN guardians gu ON gu.id=sg.guardian_id
			WHERE sg.receives_messages=1 AND st.status='active' AND `+cond+` GROUP BY sg.guardian_id`, args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var r recipient
			if err = rows.Scan(&r.Guardian, &r.Student, &r.Language); err != nil {
				rows.Close()
				return nil, err
			}
			if old, ok := found[r.Guardian]; !ok || r.Student < old.Student {
				found[r.Guardian] = r
			}
		}
		if err = rows.Close(); err != nil {
			return nil, err
		}
	}
	out := make([]recipient, 0, len(found))
	for _, r := range found {
		out = append(out, r)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Guardian < out[j].Guardian })
	return out, nil
}

// audiences answers the choices the sender has: the whole tree for the office, own homeroom
// group and own sections for a teacher.
func (s *Server) audiences(c *Ctx) (any, error) {
	scope := "office"
	if c.User.Role == roleTeacher {
		scope = "teacher"
	}
	groupQuery := `SELECT g.id,g.name,g.year_level FROM groups g ORDER BY g.year_level,g.name`
	args := []any{}
	sectionQuery := `SELECT s.id,s.name,0 FROM sections s WHERE s.term_id=? AND s.status IN ('open','closed') AND s.group_id IS NULL ORDER BY s.name`
	term := currentTermID(c.DB, schoolDate(c.Now()))
	sectionArgs := []any{term}
	if scope == "teacher" {
		groupQuery = `SELECT g.id,g.name,g.year_level FROM groups g WHERE g.homeroom_teacher_id=? ORDER BY g.year_level,g.name`
		args = []any{c.User.StaffID}
		sectionQuery = `SELECT s.id,s.name,0 FROM sections s JOIN section_teachers t ON t.section_id=s.id
			WHERE t.staff_id=? AND s.term_id=? ORDER BY s.name`
		sectionArgs = []any{c.User.StaffID, term}
	}
	groups, err := rowsToList(c.DB, groupQuery, []string{"id", "name", "yearLevel"}, args...)
	if err != nil {
		return nil, err
	}
	sections := []map[string]any{}
	if scope == "teacher" {
		if sections, err = rowsToList(c.DB, sectionQuery, []string{"id", "name", "yearLevel"}, sectionArgs...); err != nil {
			return nil, err
		}
	}
	years := []int{}
	if scope == "office" {
		years, err = distinctYears(c.DB)
		if err != nil {
			return nil, err
		}
	}
	return map[string]any{"scope": scope, "years": years, "groups": groups, "sections": sections}, nil
}

func distinctYears(db DB) ([]int, error) {
	rows, err := db.Query(`SELECT DISTINCT year_level FROM groups ORDER BY year_level`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []int{}
	for rows.Next() {
		var y int
		if err = rows.Scan(&y); err != nil {
			return nil, err
		}
		out = append(out, y)
	}
	return out, rows.Err()
}

// audienceCount is the live sentence while composing: guardians, split by language.
func (s *Server) audienceCount(c *Ctx) (any, error) {
	var in struct {
		Audience []audienceNode `json:"audience"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	nodes, err := c.resolveAudience(in.Audience)
	if err != nil {
		return nil, err
	}
	list, err := expandAudience(c.DB, nodes)
	if err != nil {
		return nil, err
	}
	nb := 0
	for _, r := range list {
		if r.Language == "nb" {
			nb++
		}
	}
	return map[string]any{"guardians": len(list), "norwegian": nb, "english": len(list) - nb}, nil
}
