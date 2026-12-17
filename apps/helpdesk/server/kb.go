package main

import (
	"database/sql"
	"errors"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The knowledge base, read side (S33): categories, articles and their search. A published
// article is seen by everyone; any other state only by its author and by users with
// kb.publish (plan section 2).

// visibleArticles is the condition over alias a that keeps the articles this user may see.
// The user id is a number of ours, never request text.
func (c *Ctx) visibleArticles(a string) string {
	if c.User.Can("kb.publish") {
		return "1=1"
	}
	return "(" + a + ".status='published' OR " + a + ".author_id=" + strconv.FormatInt(c.User.ID, 10) + ")"
}

type kbCategory struct {
	ID       int64  `json:"id"`
	ParentID *int64 `json:"parentId"`
	Name     string `json:"name"`
	NameNb   string `json:"nameNb"`
	Position int    `json:"position"`
	// Articles counts the articles of this category alone that the user may see.
	Articles int `json:"articles"`
}

// listKbCategories answers GET /api/kb/categories: parents first, each followed by its
// children.
func listKbCategories(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT k.id,k.parent_id,k.name,k.name_nb,k.position,
	  (SELECT COUNT(*) FROM kb_articles a WHERE a.category_id=k.id AND ` + c.visibleArticles("a") + `)
	  FROM kb_categories k ORDER BY COALESCE(k.parent_id,k.id), k.parent_id IS NOT NULL, k.position`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []kbCategory{}
	for rows.Next() {
		var k kbCategory
		if err = rows.Scan(&k.ID, &k.ParentID, &k.Name, &k.NameNb, &k.Position, &k.Articles); err != nil {
			return nil, err
		}
		items = append(items, k)
	}
	return map[string]any{"items": items}, rows.Err()
}

type kbArticle struct {
	ID         int64  `json:"id"`
	CategoryID int64  `json:"categoryId"`
	TopicID    *int64 `json:"topicId"`
	Title      string `json:"title"`
	Slug       string `json:"slug"`
	Keywords   string `json:"keywords"`
	Status     string `json:"status"`
	Locale     string `json:"locale"`
	AuthorID   int64  `json:"authorId"`
	AuthorName string `json:"authorName"`
	// Summary is the start of the body in a list; Body is the whole text on the article.
	Summary       string  `json:"summary,omitempty"`
	Body          string  `json:"body,omitempty"`
	ReviewerID    *int64  `json:"reviewerId"`
	ReviewerName  *string `json:"reviewerName"`
	ReviewComment string  `json:"reviewComment"`
	PublishedAt   moment  `json:"publishedAt"`
	UpdatedAt     moment  `json:"updatedAt"`
	Version       int     `json:"version"`
	LinkedTickets int     `json:"linkedTickets"`
}

const kbFrom = `kb_articles a JOIN users au ON au.id=a.author_id LEFT JOIN users rv ON rv.id=a.reviewer_id`

const kbListColumns = `a.id,a.category_id,a.topic_id,a.title,a.slug,a.keywords,a.status,a.locale,a.author_id,au.name,substr(a.body,1,220),'',
 a.reviewer_id,rv.name,a.review_comment,a.published_at,a.updated_at,a.version,
 (SELECT COUNT(*) FROM ticket_articles ta WHERE ta.article_id=a.id)`

func scanKbArticle(row scanner) (kbArticle, error) {
	var a kbArticle
	err := row.Scan(&a.ID, &a.CategoryID, &a.TopicID, &a.Title, &a.Slug, &a.Keywords, &a.Status, &a.Locale, &a.AuthorID, &a.AuthorName, &a.Summary, &a.Body,
		&a.ReviewerID, &a.ReviewerName, &a.ReviewComment, &a.PublishedAt, &a.UpdatedAt, &a.Version, &a.LinkedTickets)
	return a, err
}

// listKbArticles answers GET /api/kb/articles: search over title, keywords and body, the
// category (with its children), status, language and contact reason, the newest first.
func listKbArticles(c *Ctx) (any, error) {
	l := &klar.List{Columns: kbListColumns, From: kbFrom, Key: "a.id", Sort: "updated", Desc: true, PageSize: 20,
		Sorts: map[string]string{"updated": "a.updated_at", "title": "a.title COLLATE NOCASE", "status": "a.status"}}
	l.Where(c.visibleArticles("a"))
	l.Search(c.Param("q"), "a.title", "a.keywords", "a.body")
	if v := c.Param("category"); v != "" {
		id, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("category", "Use a number.", "Bruk et tall.")
		}
		l.Where(`a.category_id IN (SELECT id FROM kb_categories WHERE id=? OR parent_id=?)`, id, id)
	}
	if v := c.Param("topic"); v != "" {
		id, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("topic", "Use a number.", "Bruk et tall.")
		}
		l.Where(`a.topic_id=?`, id)
	}
	statuses, err := c.Values("status", "draft", "review", "published", "archived")
	if err != nil {
		return nil, err
	}
	klar.In(l, "a.status", statuses)
	locales, err := c.Values("locale", "en", "nb")
	if err != nil {
		return nil, err
	}
	klar.In(l, "a.locale", locales)
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanKbArticle(rows) })
}

// showKbArticle answers GET /api/kb/articles/{id}. An article the user may not see is a
// 404, as if it did not exist.
func showKbArticle(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	a, err := scanKbArticle(c.DB.QueryRow(`SELECT `+kbListColumns+` FROM `+kbFrom+` WHERE a.id=? AND `+c.visibleArticles("a"), id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That article does not exist.", "Artikkelen finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	a.Summary = ""
	if err = c.DB.QueryRow(`SELECT body FROM kb_articles WHERE id=?`, id).Scan(&a.Body); err != nil {
		return nil, err
	}
	return a, nil
}
