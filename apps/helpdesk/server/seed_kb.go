package main

import (
	"strconv"
	"strings"
	"time"
)

func init() {
	extraSeedAreas = append(extraSeedAreas, seedArea{name: "kb", version: 1, run: seedKb},
		seedArea{name: "kbLinks", version: 1, run: seedArticleLinks})
}

// kbDoc is one hand-written article. Topic is an index into topicDefs (the contact reason
// it answers); the body is built from the parts so every article has the same shape: a
// short introduction, numbered steps and a closing note, with headings for the contents.
type kbDoc struct {
	Topic       int
	Locale      string // "en" or "nb"
	Title       string
	Intro       string
	Steps       []string
	Note        string
	Status      string // empty is published
	Author      string // a demo user's email; empty is the editor
	TroubleShot bool   // a troubleshooting article, not a how-to
}

// kbDocs gathers the articles of every area file in the order of the contact reasons.
var kbDocs = joinKb(kbInvoices, kbSubscriptions, kbAccess, kbAPI, kbExports, kbMobile, kbNorwegian)

func joinKb(areas ...[]kbDoc) []kbDoc {
	var all []kbDoc
	for _, a := range areas {
		all = append(all, a...)
	}
	return all
}

func (d kbDoc) body() string {
	steps, note := "Steps", "If it still does not work"
	if d.Locale == "nb" {
		steps, note = "Fremgangsmåte", "Hvis det fortsatt ikke virker"
	}
	var b strings.Builder
	b.WriteString(d.Intro + "\n\n## " + steps + "\n\n")
	for i, s := range d.Steps {
		b.WriteString(strconv.Itoa(i+1) + ". " + s + "\n")
	}
	b.WriteString("\n## " + note + "\n\n" + d.Note + "\n")
	return b.String()
}

func slugOf(title string) string {
	var b strings.Builder
	dash := false
	for _, r := range strings.ToLower(title) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
			dash = false
		case r == 'æ':
			b.WriteString("ae")
		case r == 'ø':
			b.WriteString("o")
		case r == 'å':
			b.WriteString("a")
		default:
			if !dash && b.Len() > 0 {
				b.WriteByte('-')
			}
			dash = true
		}
	}
	return strings.TrimSuffix(b.String(), "-")
}

// kbRevisionCount is how many revisions article i has: 150 in all for the 48 of the full
// seed (3 each and a fourth for six), 30 for the 14 of the small one.
func kbRevisionCount(i, total int) int {
	if total <= 14 {
		if i < 2 {
			return 3
		}
		return 2
	}
	if i < 6 {
		return 4
	}
	return 3
}

// kbEarlier is what revision j of n looked like: each step back undoes one small edit of
// the last (a typo, then the closing note, then the last step).
func kbEarlier(body string, back int) string {
	if back >= 1 {
		body = strings.Replace(body, "the ", "teh ", 1)
	}
	if back >= 2 {
		if i := strings.LastIndex(body, "\n## "); i > 0 {
			body = strings.TrimRight(body[:i], "\n") + "\n"
		}
	}
	if back >= 3 {
		if i := strings.LastIndex(strings.TrimRight(body, "\n"), "\n"); i > 0 {
			body = body[:i] + "\n"
		}
	}
	return body
}

// seedKb writes the categories (one per product area, one per contact reason under it),
// the articles and their revisions. The small seed keeps the first 14 articles.
func seedKb(db DB, now time.Time, cfg seedSize) error {
	for i, a := range topicAreas {
		if _, err := db.Exec(`INSERT INTO kb_categories(id,parent_id,name,name_nb,position) VALUES(?,NULL,?,?,?)`, i+1, a.name, a.nameNb, i+1); err != nil {
			return err
		}
	}
	for i, t := range topicDefs {
		if _, err := db.Exec(`INSERT INTO kb_categories(id,parent_id,name,name_nb,position) VALUES(?,?,?,?,?)`, len(topicAreas)+i+1, t.Area+1, t.Name, t.NameNb, i+1); err != nil {
			return err
		}
	}
	docs := kbDocs
	if cfg.Tickets <= smallSeed.Tickets && len(docs) > 14 {
		docs = docs[:14]
	}
	userID := func(email string, fallback int64) int64 {
		id := fallback
		_ = db.QueryRow(`SELECT id FROM users WHERE email=?`, email).Scan(&id)
		return id
	}
	editor := userID("editor@helpdesk.test", 1)
	slugs := map[string]bool{}
	for i, d := range docs {
		author, authorName := editor, "Eirin Åsheim"
		if d.Author != "" {
			author = userID(d.Author, 1)
		}
		if err := db.QueryRow(`SELECT name FROM users WHERE id=?`, author).Scan(&authorName); err != nil {
			return err
		}
		status := d.Status
		if status == "" {
			status = "published"
		}
		slug := slugOf(d.Title)
		if slugs[slug] {
			slug += "-" + d.Locale
		}
		slugs[slug] = true
		t := topicDefs[d.Topic]
		keywords := t.Keywords
		if d.Locale == "nb" {
			keywords = t.KeywordsNb
		}
		n := kbRevisionCount(i, len(docs))
		updated := now.AddDate(0, 0, -(3 + i*5%60))
		published := ""
		if status == "published" {
			published = stamp(updated)
		}
		body := d.body()
		res, err := db.Exec(`INSERT INTO kb_articles(category_id,topic_id,title,slug,body,keywords,status,locale,author_id,reviewer_id,published_at,updated_at,version)
		  VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`, len(topicAreas)+d.Topic+1, topicID(d.Topic), d.Title, slug, body, strings.Join(keywords, ", "), status, d.Locale, author,
			map[bool]any{true: editor, false: nil}[status == "review"], published, stamp(updated), n)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		for v := 1; v <= n; v++ {
			note := map[int]string{0: "Fixed a typo", 1: "Added the closing note", 2: "Added the last step"}[n-v]
			if v == 1 {
				note = "First version"
			}
			at := updated.AddDate(0, 0, -(n-v)*9)
			if _, err = db.Exec(`INSERT INTO kb_revisions(article_id,version,title,body,author_name,at,note) VALUES(?,?,?,?,?,?,?)`,
				id, v, d.Title, kbEarlier(body, n-v), authorName, stamp(at), note); err != nil {
				return err
			}
		}
	}
	return nil
}

// seedArticleLinks links published articles to every third solved ticket of their contact
// reason, but leaves every fourth reason without any, so the volume report has gaps.
func seedArticleLinks(db DB, _ time.Time, _ seedSize) error {
	_, err := db.Exec(`INSERT INTO ticket_articles(ticket_id,article_id,linked_at)
	  SELECT t.id,a.id,t.resolved_at FROM tickets t
	  JOIN kb_articles a ON a.id=(SELECT MIN(x.id) FROM kb_articles x WHERE x.topic_id=t.topic_id AND x.status='published')
	  WHERE t.resolved_at IS NOT NULL AND t.resolved_at<>'' AND t.id%3=0 AND t.topic_id%4<>0
	  ON CONFLICT DO NOTHING`)
	return err
}
