package main

import (
	"regexp"
	"strings"
	"unicode"
)

// Full-text search (E7). issue_fts and comment_fts are FTS5 tables over the columns of issues and
// comments; triggers keep them in step, so no write path has to remember them.

// ftsQuery turns what a person typed into an FTS5 query: every word must be there, each as the start of
// a word ("chec cour" finds "Checkout courier"). Words written together with signs ("sign-in", "a/b")
// must stand together. All is quoted, so nothing typed is an operator. "" means that the text has no
// word in it.
func ftsQuery(q string) string {
	var out []string
	for _, chunk := range strings.Fields(q) {
		words := strings.FieldsFunc(chunk, func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsDigit(r) && !unicode.IsMark(r) })
		if len(words) > 0 {
			out = append(out, `"`+strings.Join(words, " ")+`"*`)
		}
	}
	return strings.Join(out, " ")
}

// matchIssues is the condition "the title contains the text, or title and description have its words".
// A key or a number names an issue, so it is not looked for in the descriptions.
func matchIssues(q string) (string, []any) {
	title := `i.title LIKE ? ESCAPE '\'`
	match := ftsQuery(q)
	if match == "" || isWholeNumber(q) || issueKeyPattern.MatchString(q) {
		return title, []any{likePattern(q)}
	}
	return title + ` OR i.id IN (SELECT rowid FROM issue_fts WHERE issue_fts MATCH ?)`, []any{likePattern(q), match}
}

// keyPrefix is a key as far as somebody has typed it: "WEB-", "web-1".
var keyPrefix = regexp.MustCompile(`^([A-Za-z][A-Za-z0-9]{1,5})-(\d*)$`)

// searchIssueMatch is the condition of the search page and the palette: the words in title and
// description by the index alone (no text is scanned, so it stays quick with many issues), and a key
// or a number as far as it is typed.
func searchIssueMatch(q string) (string, []any) {
	match := ftsQuery(q)
	if match == "" {
		return `i.title LIKE ? ESCAPE '\'`, []any{likePattern(q)}
	}
	words := `i.id IN (SELECT rowid FROM issue_fts WHERE issue_fts MATCH ?)`
	if m := keyPrefix.FindStringSubmatch(q); m != nil {
		return `(p.key=? AND i.number LIKE ?) OR ` + words, []any{strings.ToUpper(m[1]), m[2] + "%", match}
	}
	if isWholeNumber(q) {
		return `i.number LIKE ? OR ` + words, []any{q + "%", match}
	}
	return words, []any{match}
}

// oneLine keeps a snippet on one line.
func oneLine(text string) string { return strings.Join(strings.Fields(text), " ") }

// issueSnippets gives the place in the description that matched, for the found issues it is in.
func issueSnippets(c *Ctx, q string, issues []IssueRow) (map[int64]string, error) {
	out, match := map[int64]string{}, ftsQuery(q)
	if match == "" || len(issues) == 0 {
		return out, nil
	}
	args := []any{"description : (" + match + ")"}
	for _, i := range issues {
		args = append(args, i.ID)
	}
	rows, err := c.DB.Query(`SELECT rowid,snippet(issue_fts,1,'','','…',14) FROM issue_fts WHERE issue_fts MATCH ? AND rowid IN (`+placeholders(len(issues))+`)`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var text string
		if err = rows.Scan(&id, &text); err != nil {
			return nil, err
		}
		out[id] = oneLine(text)
	}
	return out, rows.Err()
}

type CommentHit struct {
	ID         int64  `json:"id"`
	IssueKey   string `json:"issueKey"`
	IssueTitle string `json:"issueTitle"`
	AuthorName string `json:"authorName"`
	CreatedAt  Moment `json:"createdAt"`
	Snippet    string `json:"snippet"`
}

// searchComments finds comments by their words in the issues the caller sees, the newest first.
func searchComments(c *Ctx, q string, rowsToo bool, limit, offset int) ([]CommentHit, int, error) {
	out, match := []CommentHit{}, ftsQuery(q)
	if match == "" {
		return out, 0, nil
	}
	w := &where{}
	w.add("comment_fts MATCH ?", match)
	w.add("c.deleted_at=''")
	w.scopeIssues(c, "i")
	from, people := ` FROM comment_fts JOIN comments c ON c.id=comment_fts.rowid JOIN issues i ON i.id=c.issue`, ` JOIN projects p ON p.id=i.project JOIN users u ON u.id=c.author`
	var total int
	if err := c.DB.QueryRow(`SELECT count(*)`+from+w.sql(), w.args...).Scan(&total); err != nil || !rowsToo {
		return out, total, err
	}
	rows, err := c.DB.Query(`SELECT c.id,p.key||'-'||i.number,i.title,u.name,c.created_at,snippet(comment_fts,0,'','','…',18)`+from+people+w.sql()+` ORDER BY comment_fts.rowid DESC LIMIT ? OFFSET ?`, append(append([]any{}, w.args...), limit, offset)...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	for rows.Next() {
		var h CommentHit
		if err = rows.Scan(&h.ID, &h.IssueKey, &h.IssueTitle, &h.AuthorName, &h.CreatedAt, &h.Snippet); err != nil {
			return nil, 0, err
		}
		h.Snippet = oneLine(h.Snippet)
		out = append(out, h)
	}
	return out, total, rows.Err()
}
