package main

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"strconv"
	"strings"
	"time"
)

func articleID(c *ctx) (id, author int64, err error) {
	err = c.DB.QueryRow(`SELECT id,author_id FROM articles WHERE slug=?`, c.R.PathValue("slug")).Scan(&id, &author)
	return id, author, missing(c, err)
}

func getArticle(c *ctx) (any, error) {
	id, _, err := articleID(c)
	if err != nil {
		return nil, err
	}
	return articleBody(c, id)
}

func articleBody(c *ctx, id int64) (any, error) {
	a, err := article(c.DB, id, viewer(c))
	if err != nil {
		return nil, missing(c, err)
	}
	return map[string]any{"article": a}, nil
}

func queryInt(c *ctx, name string, fallback, min, max int) (int, error) {
	raw := c.R.URL.Query().Get(name)
	if raw == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < min || n > max {
		return 0, invalid(c, name, fmt.Sprintf("Choose an integer from %d to %d.", min, max))
	}
	return n, nil
}

func listArticles(feed bool) func(c *ctx) (any, error) {
	return func(c *ctx) (any, error) {
		me := viewer(c)
		where := []string{"1=1"}
		args := []any{}
		if feed {
			where = append(where, `EXISTS(SELECT 1 FROM follows WHERE follower_id=? AND author_id=a.author_id)`)
			args = append(args, me)
		}
		for _, filter := range []struct{ key, sql string }{{"tag", `EXISTS(SELECT 1 FROM tags WHERE article_id=a.id AND tag=?)`}, {"author", `a.author_id=(SELECT id FROM users WHERE username=?)`}, {"favorited", `EXISTS(SELECT 1 FROM favorites JOIN users ON users.id=favorites.user_id WHERE article_id=a.id AND username=?)`}} {
			if v := c.R.URL.Query().Get(filter.key); v != "" {
				where = append(where, filter.sql)
				args = append(args, v)
			}
		}
		limit, err := queryInt(c, "limit", 20, 1, 100)
		if err != nil {
			return nil, err
		}
		offset, err := queryInt(c, "offset", 0, 0, 1000000)
		if err != nil {
			return nil, err
		}
		condition := strings.Join(where, " AND ")
		var total int
		if err = c.DB.QueryRow(`SELECT COUNT(*) FROM articles a WHERE `+condition, args...).Scan(&total); err != nil {
			return nil, err
		}
		rows, err := c.DB.Query(`SELECT a.id FROM articles a WHERE `+condition+` ORDER BY a.created DESC,a.id DESC LIMIT ? OFFSET ?`, append(args, limit, offset)...)
		if err != nil {
			return nil, err
		}
		ids := []int64{}
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				rows.Close()
				return nil, err
			}
			ids = append(ids, id)
		}
		err = rows.Err()
		rows.Close()
		if err != nil {
			return nil, err
		}
		articles := []Article{}
		for _, id := range ids {
			a, e := article(c.DB, id, me)
			if e != nil {
				return nil, e
			}
			a.Body = "" // The current RealWorld list contract omits article bodies.
			articles = append(articles, a)
		}
		return map[string]any{"articles": articles, "articlesCount": total}, nil
	}
}

func saveArticle(c *ctx) (any, error) {
	me := c.User.ID
	id := int64(0)
	a := Article{TagList: []string{}}
	c.Status = 201
	if c.R.Method == "PUT" {
		var author int64
		var err error
		id, author, err = articleID(c)
		if err != nil {
			return nil, err
		}
		if author != me {
			return nil, forbid(c, "Only the author can edit this article.")
		}
		if a, err = article(c.DB, id, me); err != nil {
			return nil, err
		}
		c.Status = 200
	}
	var in struct {
		Article struct {
			Title       *string   `json:"title"`
			Description *string   `json:"description"`
			Body        *string   `json:"body"`
			TagList     *[]string `json:"tagList"`
		} `json:"article"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	previousTitle := a.Title
	if in.Article.Title != nil {
		a.Title = *in.Article.Title
	}
	if in.Article.Description != nil {
		a.Description = *in.Article.Description
	}
	if in.Article.Body != nil {
		a.Body = *in.Article.Body
	}
	if in.Article.TagList != nil {
		a.TagList = *in.Article.TagList
	}
	for _, f := range []struct {
		key, value string
		max        int
	}{{"title", a.Title, 200}, {"description", a.Description, 500}, {"body", a.Body, 100000}} {
		if strings.TrimSpace(f.value) == "" {
			return nil, invalid(c, f.key, "This field is required.")
		}
		if len(f.value) > f.max {
			return nil, invalid(c, f.key, fmt.Sprintf("Use at most %d bytes.", f.max))
		}
	}
	if len(a.TagList) > 12 {
		return nil, invalid(c, "tagList", "Use at most 12 tags.")
	}
	for _, tag := range a.TagList {
		if strings.TrimSpace(tag) == "" || len(tag) > 40 {
			return nil, invalid(c, "tagList", "Each tag must contain 1–40 bytes.")
		}
	}
	stamp := time.Now().UTC().Format(time.RFC3339)
	slug := a.Slug
	if a.Title != previousTitle || id == 0 {
		suffix := make([]byte, 6)
		if _, err := rand.Read(suffix); err != nil {
			return nil, err
		}
		slug = slugify(a.Title) + "-" + hex.EncodeToString(suffix)
	}
	var err error
	if id == 0 {
		var res interface{ LastInsertId() (int64, error) }
		res, err = c.DB.Exec(`INSERT INTO articles(slug,author_id,title,description,body,created,updated) VALUES(?,?,?,?,?,?,?)`, slug, me, a.Title, a.Description, a.Body, stamp, stamp)
		if err != nil {
			return nil, err
		}
		id, err = res.LastInsertId()
	} else {
		_, err = c.DB.Exec(`UPDATE articles SET slug=?,title=?,description=?,body=?,updated=? WHERE id=?`, slug, a.Title, a.Description, a.Body, stamp, id)
	}
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM tags WHERE article_id=?`, id); err != nil {
		return nil, err
	}
	for _, tag := range a.TagList {
		if _, err = c.DB.Exec(`INSERT OR IGNORE INTO tags VALUES(?,?)`, id, tag); err != nil {
			return nil, err
		}
	}
	return articleBody(c, id)
}

func deleteArticle(c *ctx) (any, error) {
	id, author, err := articleID(c)
	if err != nil {
		return nil, err
	}
	if author != c.User.ID {
		return nil, forbid(c, "Only the author can delete this article.")
	}
	if _, err = c.DB.Exec(`DELETE FROM articles WHERE id=?`, id); err != nil {
		return nil, err
	}
	c.Status = 204
	return nil, nil
}

func favorite(c *ctx) (any, error) {
	id, _, err := articleID(c)
	if err != nil {
		return nil, err
	}
	if c.R.Method == "POST" {
		_, err = c.DB.Exec(`INSERT OR IGNORE INTO favorites VALUES(?,?)`, c.User.ID, id)
	} else {
		_, err = c.DB.Exec(`DELETE FROM favorites WHERE user_id=? AND article_id=?`, c.User.ID, id)
	}
	if err != nil {
		return nil, err
	}
	return articleBody(c, id)
}

func listComments(c *ctx) (any, error) {
	id, _, err := articleID(c)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT c.id,c.body,c.created,c.updated,u.username,u.bio,u.image,EXISTS(SELECT 1 FROM follows WHERE follower_id=? AND author_id=u.id) FROM comments c JOIN users u ON u.id=c.author_id WHERE article_id=? ORDER BY c.created,c.id`, viewer(c), id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	comments := []Comment{}
	for rows.Next() {
		var cm Comment
		if err = rows.Scan(&cm.ID, &cm.Body, &cm.CreatedAt, &cm.UpdatedAt, &cm.Author.Username, &cm.Author.Bio, &cm.Author.Image, &cm.Author.Following); err != nil {
			return nil, err
		}
		comments = append(comments, cm)
	}
	return map[string]any{"comments": comments}, rows.Err()
}

func addComment(c *ctx) (any, error) {
	id, _, err := articleID(c)
	if err != nil {
		return nil, err
	}
	var in struct {
		Comment struct {
			Body string `json:"body"`
		} `json:"comment"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	body := in.Comment.Body
	if strings.TrimSpace(body) == "" || len(body) > 10000 {
		return nil, invalid(c, "body", "Write a comment of 1–10,000 bytes.")
	}
	stamp := time.Now().UTC().Format(time.RFC3339)
	res, err := c.DB.Exec(`INSERT INTO comments(article_id,author_id,body,created,updated) VALUES(?,?,?,?,?)`, id, c.User.ID, body, stamp, stamp)
	if err != nil {
		return nil, err
	}
	commentID, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	author, err := profile(c.DB, c.User.ID, c.User.ID)
	if err != nil {
		return nil, err
	}
	c.Status = 201
	return map[string]any{"comment": Comment{commentID, body, stamp, stamp, author}}, nil
}

func deleteComment(c *ctx) (any, error) {
	articleRow, _, err := articleID(c)
	if err != nil {
		return nil, err
	}
	id, err := strconv.ParseInt(c.R.PathValue("id"), 10, 64)
	if err != nil {
		return nil, c.NotFound()
	}
	var author int64
	if err = c.DB.QueryRow(`SELECT author_id FROM comments WHERE id=? AND article_id=?`, id, articleRow).Scan(&author); err != nil {
		return nil, missing(c, err)
	}
	if c.User.ID != author {
		return nil, forbid(c, "Only the author can delete this comment.")
	}
	if _, err = c.DB.Exec(`DELETE FROM comments WHERE id=?`, id); err != nil {
		return nil, err
	}
	c.Status = 204
	return nil, nil
}
