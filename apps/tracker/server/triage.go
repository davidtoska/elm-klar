package main

import (
	"math"
	"sort"
	"strings"
	"time"
	"unicode"
)

// The triage queue (E2, screen 29). The three actions themselves are in links.go (Server.triage).

// maxTriage is the most issues the queue answers at once; total says how many wait.
const maxTriage = 100

type TriageItem struct {
	IssueRow
	Description  string `json:"description"`
	ReporterName string `json:"reporterName"`
}

type TriageQueue struct {
	Items        []TriageItem        `json:"items"`
	Total        int                 `json:"total"`
	HandledToday int                 `json:"handledToday"`
	Labels       map[string][]string `json:"labels"` // by project key: what the label field offers
}

// inTriage limits a where to the open issues nobody has triaged in the projects the person belongs to
// or leads; someone who belongs to none sees those of every visible project. An archived project has
// nothing to triage: nothing in it can change.
func inTriage(c *Ctx) (func(w *where), []string, error) {
	ids, keys, err := myProjects(c, false)
	return func(w *where) {
		w.add("i.triaged_at='' AND p.archived=0")
		if len(ids) > 0 {
			cond, args := inProjects(ids)
			w.add(cond, args...)
		}
	}, keys, err
}

// untriagedCount is the number on the navigation entry; a person who may not triage gets 0.
func untriagedCount(c *Ctx) (int, error) {
	if !c.User.Can("issue.edit") {
		return 0, nil
	}
	scope, _, err := inTriage(c)
	if err != nil {
		return 0, err
	}
	return countIssues(c, scope)
}

func (s *Server) triageQueue(c *Ctx) (any, error) {
	scope, _, err := inTriage(c)
	if err != nil {
		return nil, err
	}
	out := TriageQueue{Items: []TriageItem{}, Labels: map[string][]string{}}
	if out.Total, err = countIssues(c, scope); err != nil {
		return nil, err
	}
	w := &where{}
	w.scopeIssues(c, "i")
	w.add("COALESCE(ws.category,'todo')<>'done'")
	scope(w)
	rows, err := c.DB.Query(`SELECT `+issueColumns+`,i.description,(SELECT name FROM users WHERE id=i.reporter) `+issueFrom+w.sql()+` ORDER BY i.created_at, i.id LIMIT ?`, append(append([]any{}, w.args...), maxTriage)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var item TriageItem
		if item.IssueRow, err = scanIssueWith(rows, &item.Description, &item.ReporterName); err != nil {
			return nil, err
		}
		out.Items = append(out.Items, item)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	// Issues the person took out of the queue today; one that was triaged as it was made never waited.
	from, err := time.ParseInLocation("2006-01-02", today(c), oslo)
	if err != nil {
		return nil, err
	}
	if err = c.DB.QueryRow(`SELECT count(*) FROM activity WHERE kind='triaged' AND actor=? AND at>=?`, c.User.ID, stamp(from)).Scan(&out.HandledToday); err != nil {
		return nil, err
	}
	pw := &where{}
	pw.scopeProjects(c, "p")
	labels, err := c.DB.Query(`SELECT p.key,l.name FROM labels l JOIN projects p ON p.id=l.project`+pw.sql()+` ORDER BY p.key,l.name`, pw.args...)
	if err != nil {
		return nil, err
	}
	defer labels.Close()
	for labels.Next() {
		var key, name string
		if err = labels.Scan(&key, &name); err != nil {
			return nil, err
		}
		out.Labels[key] = append(out.Labels[key], name)
	}
	return out, labels.Err()
}

// maxSuggestions is how many possible duplicates an issue gets.
const maxSuggestions = 5

// duplicates suggests the open, triaged issues of the same project whose titles share the most words
// with this one, a rare word counting more than a common one (plan 5.6). Equal scores: the title with
// the fewest other words first, then the newest. A title must share a third of the weight.
func (s *Server) duplicates(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	issue, err := issueByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	w := &where{}
	w.scopeIssues(c, "i")
	w.add("i.project=? AND i.id<>? AND i.triaged_at<>'' AND COALESCE(ws.category,'todo')<>'done'", issue.ProjectID, id)
	rows, err := c.DB.Query(`SELECT i.id,i.title FROM issues i LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`+w.sql(), w.args...)
	if err != nil {
		return nil, err
	}
	titles := map[int64]string{}
	for rows.Next() {
		var other int64
		var title string
		if err = rows.Scan(&other, &title); err != nil {
			rows.Close()
			return nil, err
		}
		titles[other] = title
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	out := []IssueRow{}
	for _, other := range rankTitles(issue.Title, titles) {
		row, err := issueByID(c.DB, other)
		if err != nil {
			return nil, err
		}
		out = append(out, *row)
	}
	return map[string]any{"items": out}, nil
}

// rankTitles orders the ids of the titles by what they share with title and cuts the list.
func rankTitles(title string, titles map[int64]string) []int64 {
	words, seen := map[int64]map[string]bool{}, map[string]int{}
	for id, t := range titles {
		words[id] = titleWords(t)
		for word := range words[id] {
			seen[word]++
		}
	}
	weight := func(word string) float64 { return math.Log(1 + float64(len(titles)+1)/float64(seen[word]+1)) }
	own, full := titleWords(title), 0.0
	for word := range own {
		full += weight(word)
	}
	type hit struct {
		id     int64
		shared float64
		extra  int
	}
	hits := []hit{}
	for id, set := range words {
		h := hit{id: id}
		for word := range set {
			if own[word] {
				h.shared += weight(word)
			} else {
				h.extra++
			}
		}
		h.shared = math.Round(h.shared*1e6) / 1e6 // map order must not decide between equal sums
		if h.shared > 0 && h.shared >= full/3 {
			hits = append(hits, h)
		}
	}
	sort.Slice(hits, func(a, b int) bool {
		x, y := hits[a], hits[b]
		if x.shared != y.shared {
			return x.shared > y.shared
		}
		if x.extra != y.extra {
			return x.extra < y.extra
		}
		return x.id > y.id
	})
	out := []int64{}
	for _, h := range hits[:min(len(hits), maxSuggestions)] {
		out = append(out, h.id)
	}
	return out
}

func titleWords(title string) map[string]bool {
	out := map[string]bool{}
	for _, word := range strings.FieldsFunc(strings.ToLower(title), func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsDigit(r) }) {
		out[word] = true
	}
	return out
}
