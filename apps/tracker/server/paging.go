package main

import (
	"database/sql"
	"regexp"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// listPageSize is the page of a list when the request names none (the client asks for its own).
const listPageSize = 50

// issueJoins are the tables of issueTables after the issues themselves, by the alias a condition or an
// order names them with.
var issueJoins = []struct {
	alias *regexp.Regexp
	join  string
}{
	{regexp.MustCompile(`\bp\.`), ` JOIN projects p ON p.id=i.project`},
	{regexp.MustCompile(`\bws\.`), ` LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`},
	{regexp.MustCompile(`\bu\.`), ` LEFT JOIN users u ON u.id=i.assignee`},
	{regexp.MustCompile(`\bsp\.`), ` LEFT JOIN sprints sp ON sp.id=i.sprint`},
	{regexp.MustCompile(`\bpa\.`), ` LEFT JOIN issues pa ON pa.id=i.parent`},
}

// issueListTables parts the tables of an issue list for klar.List: From has those the given SQL names,
// which the count and the order need, and Joins the ones that only a row's columns read.
func issueListTables(sql ...string) (from, joins string) {
	from, all := "issues i", strings.Join(sql, " ")
	for _, j := range issueJoins {
		if j.alias.MatchString(all) {
			from += j.join
		} else {
			joins += j.join
		}
	}
	return from, joins
}

// pagedIssues is a page of the issues a where lets through, in the order the request asks for.
func pagedIssues(c *Ctx, w *where) (any, error) {
	from, joins := issueListTables(append(w.parts, issueSorts[c.Param("sort")])...)
	l := klar.List{Columns: issueColumns, From: from, Joins: joins, Sorts: issueSorts, Sort: "updated", Desc: true, Key: "i.id", PageSize: listPageSize}
	w.into(&l)
	return c.Page(&l, func(rows *sql.Rows) (any, error) { return scanIssue(rows) })
}
