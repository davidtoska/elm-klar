package main

import (
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Review and publishing of articles, and the articles linked in replies (S34). The states:
// draft -> review (to a named reviewer) -> published, or back to draft with a comment;
// published -> archived -> draft.

type articleStatusInput struct {
	Status     string `json:"status"`
	ReviewerID *int64 `json:"reviewerId"`
	Comment    string `json:"comment"`
	Version    int    `json:"version"`
}

// articleStatus is POST /api/kb/articles/{id}/status.
func articleStatus(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in articleStatusInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	a, err := c.article(id)
	if err != nil {
		return nil, err
	}
	in.Comment = strings.TrimSpace(in.Comment)
	f := c.Fields()
	if !contains([]string{"draft", "review", "published", "archived"}, in.Status) {
		f.Add("status", "Choose a status.", "Velg en status.")
	}
	if length(in.Comment) > 1000 {
		f.Add("comment", "The comment can be at most 1 000 characters.", "Kommentaren kan være høyst 1 000 tegn.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if err = c.articleConflict(a, in.Version); err != nil {
		return nil, err
	}
	now := stamp(c.Now())
	move := a.Status + ">" + in.Status
	switch move {
	case "draft>review":
		if a.AuthorID != c.User.ID && !c.User.Can("kb.publish") {
			return nil, c.Fail(403, "forbidden", "Only the author or an editor may ask for a review.", "Bare forfatteren eller en redaktør kan be om vurdering.")
		}
		if in.ReviewerID == nil || *in.ReviewerID == a.AuthorID || !c.canReview(*in.ReviewerID) {
			return nil, c.Invalid("reviewerId", "Choose an editor other than the author.", "Velg en annen redaktør enn forfatteren.")
		}
		_, err = c.DB.Exec(`UPDATE kb_articles SET status='review',reviewer_id=?,review_comment='',updated_at=?,version=version+1 WHERE id=?`, *in.ReviewerID, now, id)
	case "review>published", "review>draft":
		if err = c.require("kb.publish"); err != nil {
			return nil, err
		}
		if !c.mayDecideArticle(a) {
			return nil, c.Fail(403, "notReviewer", "Only the named reviewer or a team lead decides, and never the author.", "Bare den navngitte vurdereren eller en teamleder avgjør, og aldri forfatteren.")
		}
		if in.Status == "draft" && in.Comment == "" {
			return nil, c.Invalid("comment", "Say what must change.", "Skriv hva som må endres.")
		}
		published := string(a.PublishedAt)
		if in.Status == "published" {
			published = now
		}
		_, err = c.DB.Exec(`UPDATE kb_articles SET status=?,reviewer_id=?,review_comment=?,published_at=?,updated_at=?,version=version+1 WHERE id=?`, in.Status, c.User.ID, in.Comment, published, now, id)
		if err == nil {
			err = notifyArticle(c.DB, c.Now(), a.AuthorID, map[string]string{"published": "articlePublished", "draft": "articleReturned"}[in.Status], a)
		}
	case "published>archived", "archived>draft":
		if err = c.require("kb.publish"); err != nil {
			return nil, err
		}
		_, err = c.DB.Exec(`UPDATE kb_articles SET status=?,review_comment='',updated_at=?,version=version+1 WHERE id=?`, in.Status, now, id)
	default:
		return nil, c.Fail(409, "badTransition", "The article cannot go from "+a.Status+" to "+in.Status+".", "Artikkelen kan ikke gå fra "+a.Status+" til "+in.Status+".")
	}
	if err != nil {
		return nil, err
	}
	if move == "draft>review" && *in.ReviewerID != c.User.ID {
		if err = notifyArticle(c.DB, c.Now(), *in.ReviewerID, "reviewRequested", a); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("article.status", "article", id, a.Title, []klar.Change{{Field: "status", From: a.Status, To: in.Status}}); err != nil {
		return nil, err
	}
	if a, err = c.article(id); err != nil {
		return nil, err
	}
	return c.articleDetail(a)
}

// canReview says whether the person is active and holds kb.publish.
func (c *Ctx) canReview(user int64) bool {
	var role string
	if err := c.DB.QueryRow(`SELECT role_name FROM users WHERE id=? AND active=1 AND name<>'System'`, user).Scan(&role); err != nil {
		return false
	}
	return (&User{Role: role}).Can("kb.publish")
}

// notifyArticle writes a notification about an article; body is the article's title, so the
// line reads without a ticket.
func notifyArticle(db DB, now time.Time, user int64, kind string, a kbArticle) error {
	if off, err := kindOff(db, user, kind); err != nil || off {
		return err
	}
	_, err := db.Exec(`INSERT INTO notifications(user_id,kind,article_id,title,body,at,audit_seq) VALUES(?,?,?,?,'',?,(SELECT COALESCE(MAX(id),0)+1 FROM klar_audit))`,
		user, kind, a.ID, a.Title, stamp(now))
	return err
}

// ---- articles in replies ----

// linkArticles keeps which articles a public reply linked. An id that is not a published
// article is refused: a customer cannot open it.
func (c *Ctx) linkArticles(ticket int64, ids []int64) error {
	if len(ids) > 10 {
		return c.Invalid("articleIds", "Link at most 10 articles.", "Lenk til høyst 10 artikler.")
	}
	for _, id := range ids {
		if !exists(c.DB, `SELECT COUNT(*) FROM kb_articles WHERE id=? AND status='published'`, id) {
			n := strconv.FormatInt(id, 10)
			return c.Invalid("articleIds", "Article "+n+" is not published. Remove the link.", "Artikkel "+n+" er ikke publisert. Fjern lenken.")
		}
		if _, err := c.DB.Exec(`INSERT INTO ticket_articles(ticket_id,article_id,linked_at) VALUES(?,?,?) ON CONFLICT DO NOTHING`, ticket, id, stamp(c.Now())); err != nil {
			return err
		}
	}
	return nil
}

// ArticleBrief is an article linked in a reply, for the ticket's Related tab.
type ArticleBrief struct {
	ID       int64  `json:"id"`
	Title    string `json:"title"`
	Status   string `json:"status"`
	LinkedAt moment `json:"linkedAt"`
}

func (c *Ctx) articlesOf(ticket int64) ([]ArticleBrief, error) {
	rows, err := c.DB.Query(`SELECT a.id,a.title,a.status,ta.linked_at FROM ticket_articles ta JOIN kb_articles a ON a.id=ta.article_id
	  WHERE ta.ticket_id=? AND `+c.visibleArticles("a")+` ORDER BY ta.linked_at DESC,a.id LIMIT 20`, ticket)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []ArticleBrief{}
	for rows.Next() {
		var a ArticleBrief
		if err = rows.Scan(&a.ID, &a.Title, &a.Status, &a.LinkedAt); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// GapRow is a contact reason with tickets in the period and no article linked in any of
// them. Articles counts its published articles: none means one is missing, some means
// nobody uses them.
type GapRow struct {
	ID       int64  `json:"id"`
	Name     string `json:"name"`
	NameNb   string `json:"nameNb"`
	Count    int    `json:"count"`
	Articles int    `json:"articles"`
	Query    string `json:"query"`
}

// articleGaps answers the volume report's table "Reasons with many tickets and no linked
// article": the ten with the most tickets.
func articleGaps(c *Ctx, r reportRange) ([]GapRow, error) {
	rows, err := c.DB.Query(`SELECT tp.id,tp.name,tp.name_nb,COUNT(*),
	   (SELECT COUNT(*) FROM kb_articles a WHERE a.topic_id=tp.id AND a.status='published')
	  FROM tickets t JOIN topics tp ON tp.id=t.topic_id LEFT JOIN (SELECT DISTINCT ticket_id FROM ticket_articles) ta ON ta.ticket_id=t.id
	  WHERE `+r.cond+` GROUP BY tp.id HAVING COUNT(ta.ticket_id)=0 ORDER BY 4 DESC,tp.id LIMIT 10`, r.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []GapRow{}
	for rows.Next() {
		var g GapRow
		if err = rows.Scan(&g.ID, &g.Name, &g.NameNb, &g.Count, &g.Articles); err != nil {
			return nil, err
		}
		g.Query = r.link("topic=" + strconv.FormatInt(g.ID, 10))
		out = append(out, g)
	}
	return out, rows.Err()
}
