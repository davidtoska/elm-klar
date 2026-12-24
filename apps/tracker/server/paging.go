package main

import (
	"database/sql"
	"regexp"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Lists over the large tables. klar.List runs the same From for the count, for the order and for the
// rows, so a list with six joins makes them for every one of 30 000 rows, to count and to sort.
// KLAR-GO GAP: a List has no way to say which tables the count and the order need. Here the list holds
// the key alone over the tables its conditions and its order name, and the wide rows are read for the
// one page.

// pagedWide is paged in those two steps. l selects the key and nothing else; wide is the full
// "SELECT ... FROM ... WHERE key IN" up to its parenthesis, and scan returns a row with its key.
func pagedWide(c *Ctx, l *klar.List, wide string, scan func(*sql.Rows) (int64, any, error)) (*klar.Page, error) {
	page, err := paged(c, l, func(rows *sql.Rows) (any, error) {
		var id int64
		err := rows.Scan(&id)
		return id, err
	})
	if err != nil {
		return nil, err
	}
	ids := page.Items.([]any)
	if len(ids) == 0 {
		return page, nil
	}
	rows, err := c.DB.Query(wide+"("+placeholders(len(ids))+")", ids...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	found := map[int64]any{}
	for rows.Next() {
		id, row, err := scan(rows)
		if err != nil {
			return nil, err
		}
		found[id] = row
	}
	items := make([]any, 0, len(ids))
	for _, id := range ids {
		if row, ok := found[id.(int64)]; ok { // a row deleted between the two reads is left out
			items = append(items, row)
		}
	}
	page.Items = items
	return page, rows.Err()
}

// issueJoins are the tables of issueTables by the alias a condition or an order names them with.
var issueJoins = []struct {
	alias *regexp.Regexp
	join  string
}{
	{regexp.MustCompile(`\bp\.`), ` JOIN projects p ON p.id=i.project`},
	{regexp.MustCompile(`\bws\.`), ` LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`},
	{regexp.MustCompile(`\bu\.`), ` LEFT JOIN users u ON u.id=i.assignee`},
	{regexp.MustCompile(`\bsp\.`), ` LEFT JOIN sprints sp ON sp.id=i.sprint`},
}

// issueTablesFor is the issues with the tables that the given SQL names, and no more.
func issueTablesFor(sql ...string) string {
	from, all := "issues i", strings.Join(sql, " ")
	for _, j := range issueJoins {
		if j.alias.MatchString(all) {
			from += j.join
		}
	}
	return from
}

// pagedIssues is a page of the issues a where lets through, in the order the request asks for.
func pagedIssues(c *Ctx, w *where) (any, error) {
	order := issueSorts[c.Param("sort")]
	l := klar.List{Columns: "i.id", From: issueTablesFor(append(w.parts, order)...), Sorts: issueSorts, Sort: "updated", Desc: true, Key: "i.id"}
	w.into(&l)
	return pagedWide(c, &l, issueSelect+issueFrom+"WHERE i.id IN ", func(rows *sql.Rows) (int64, any, error) {
		r, err := scanIssue(rows)
		return r.ID, r, err
	})
}
