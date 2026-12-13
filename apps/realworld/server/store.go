package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

func openStore(path string) (*sql.DB, error) {
	db, err := sql.Open("sqlite", path+"?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY, username TEXT NOT NULL UNIQUE COLLATE NOCASE, email TEXT NOT NULL UNIQUE COLLATE NOCASE, bio TEXT NOT NULL DEFAULT '', image TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS articles(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, author_id INTEGER NOT NULL REFERENCES users(id), title TEXT NOT NULL, description TEXT NOT NULL, body TEXT NOT NULL, created TEXT NOT NULL, updated TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS tags(article_id INTEGER NOT NULL REFERENCES articles(id) ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY(article_id,tag));
CREATE TABLE IF NOT EXISTS favorites(user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, article_id INTEGER NOT NULL REFERENCES articles(id) ON DELETE CASCADE, PRIMARY KEY(user_id,article_id));
CREATE TABLE IF NOT EXISTS follows(follower_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, author_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, PRIMARY KEY(follower_id,author_id), CHECK(follower_id<>author_id));
CREATE TABLE IF NOT EXISTS comments(id INTEGER PRIMARY KEY, article_id INTEGER NOT NULL REFERENCES articles(id) ON DELETE CASCADE, author_id INTEGER NOT NULL REFERENCES users(id), body TEXT NOT NULL, created TEXT NOT NULL, updated TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS articles_recent ON articles(created DESC, id DESC);
CREATE TABLE IF NOT EXISTS idempotency(key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS tags_name ON tags(tag);
CREATE INDEX IF NOT EXISTS comments_article ON comments(article_id);`)
	if err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

type Profile struct {
	Username  string `json:"username"`
	Bio       string `json:"bio"`
	Image     string `json:"image"`
	Following bool   `json:"following"`
}
type User struct {
	Username string `json:"username"`
	Email    string `json:"email"`
	Bio      string `json:"bio"`
	Image    string `json:"image"`
	Token    string `json:"token"`
}
type Article struct {
	Slug           string   `json:"slug"`
	Title          string   `json:"title"`
	Description    string   `json:"description"`
	Body           string   `json:"body,omitempty"`
	TagList        []string `json:"tagList"`
	CreatedAt      string   `json:"createdAt"`
	UpdatedAt      string   `json:"updatedAt"`
	Favorited      bool     `json:"favorited"`
	FavoritesCount int      `json:"favoritesCount"`
	Author         Profile  `json:"author"`
}
type Comment struct {
	ID        int64   `json:"id"`
	Body      string  `json:"body"`
	CreatedAt string  `json:"createdAt"`
	UpdatedAt string  `json:"updatedAt"`
	Author    Profile `json:"author"`
}

func profile(db *sql.DB, id, viewer int64) (p Profile, err error) {
	err = db.QueryRow(`SELECT username,bio,image,EXISTS(SELECT 1 FROM follows WHERE follower_id=? AND author_id=users.id) FROM users WHERE id=?`, viewer, id).Scan(&p.Username, &p.Bio, &p.Image, &p.Following)
	return
}
func user(db *sql.DB, id int64, token string) (u User, err error) {
	u.Token = token
	err = db.QueryRow(`SELECT username,email,bio,image FROM users WHERE id=?`, id).Scan(&u.Username, &u.Email, &u.Bio, &u.Image)
	return
}
func article(db *sql.DB, id, viewer int64) (a Article, err error) {
	var author int64
	err = db.QueryRow(`SELECT slug,title,description,body,created,updated,author_id,(SELECT COUNT(*) FROM favorites WHERE article_id=articles.id),EXISTS(SELECT 1 FROM favorites WHERE article_id=articles.id AND user_id=?) FROM articles WHERE id=?`, viewer, id).Scan(&a.Slug, &a.Title, &a.Description, &a.Body, &a.CreatedAt, &a.UpdatedAt, &author, &a.FavoritesCount, &a.Favorited)
	if err != nil {
		return
	}
	a.Author, err = profile(db, author, viewer)
	if err != nil {
		return
	}
	a.TagList = []string{}
	rows, e := db.Query(`SELECT tag FROM tags WHERE article_id=? ORDER BY tag`, id)
	if e != nil {
		return a, e
	}
	defer rows.Close()
	for rows.Next() {
		var tag string
		if e = rows.Scan(&tag); e != nil {
			return a, e
		}
		a.TagList = append(a.TagList, tag)
	}
	return a, rows.Err()
}

func seed(db *sql.DB) error {
	var count int
	if err := db.QueryRow(`SELECT COUNT(*) FROM users`).Scan(&count); err != nil {
		return err
	}
	if count > 0 {
		return nil
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, u := range [][3]string{{"alex", "alex@example.test", "Product designer. Curious about software that leaves room to think."}, {"morgan", "morgan@example.test", "Building reliable tools for small teams. Writing what I learn."}, {"sam", "sam@example.test", "Engineer, occasional writer, and enthusiastic keeper of field notes."}} {
		if _, err = tx.Exec(`INSERT INTO users(username,email,bio) VALUES(?,?,?)`, u[0], u[1], u[2]); err != nil {
			return err
		}
	}
	posts := [][3]string{
		{"Make space for the work", "design", "A good interface helps people see what matters, then gets out of their way."},
		{"Small tools, lasting habits", "craft", "Why a modest tool you use every day can matter more than a grand system."},
		{"The quiet value of a local database", "engineering", "A practical case for keeping a small application simple and close to its data."},
		{"Write the first draft for yourself", "writing", "Start with what you noticed. The structure can come later."},
		{"A checklist is a design decision", "design", "The right sequence turns a complicated process into a series of clear choices."},
		{"What a useful error message says", "engineering", "Explain what happened, preserve the work, and offer a way forward."},
		{"Notes from a customer conversation", "research", "Listen for the details that do not fit your assumptions."},
		{"Shipping the smaller version", "craft", "A focused first version makes it easier to learn from actual use."},
		{"The case for readable code", "engineering", "Code is a conversation with the next person who needs to change it."},
		{"Designing for the second visit", "design", "A familiar screen should remember enough to make returning feel easy."},
		{"Keep a field notebook", "writing", "Short observations are the raw material for better decisions."},
		{"A prototype should answer a question", "research", "Choose the uncertainty before choosing the fidelity."},
		{"Predictable beats clever", "design", "Consistency gives people the confidence to move quickly."},
		{"One good boundary", "engineering", "Separating transport from presentation keeps both easier to understand."},
		{"The craft of deleting things", "craft", "Removing a feature can be the most useful change in a release."},
		{"Reading with a pencil", "writing", "Leave a trace of what surprised you, not just what you agreed with."},
		{"Before the next meeting", "research", "A written question is often a better starting point than a presentation."},
		{"Build something you can explain", "engineering", "Clarity is a useful constraint for a system and the team maintaining it."},
	}
	seedTime := time.Now().UTC().Add(-time.Hour)
	for i, p := range posts {
		stamp := seedTime.Add(-time.Duration(i) * 17 * time.Hour).Format(time.RFC3339)
		body := p[2] + "\n\n## Start with a real need\n\nThe most useful work begins with a specific situation. Watch what someone is trying to do, and write down what makes it difficult. A small, concrete improvement is easier to evaluate than a broad promise.\n\n> Make the next step clear, and keep the person's work intact.\n\n## Try a small experiment\n\n- Choose one task that matters.\n- Make the result visible.\n- Ask what still feels awkward.\n\nKeep the first version understandable. When the details change, a clear structure makes it easier to respond.\n\nWhat has worked for your team? Share a note below."
		r, e := tx.Exec(`INSERT INTO articles(slug,author_id,title,description,body,created,updated) VALUES(?,?,?,?,?,?,?)`, fmt.Sprintf("%s-%d", slugify(p[0]), i+1), int64(i%3+1), p[0], p[2], body, stamp, stamp)
		if e != nil {
			return e
		}
		id, e := r.LastInsertId()
		if e != nil {
			return e
		}
		for _, tag := range []string{p[1], "field-notes"} {
			if _, err = tx.Exec(`INSERT INTO tags VALUES(?,?)`, id, tag); err != nil {
				return err
			}
		}
		if _, err = tx.Exec(`INSERT INTO favorites VALUES(?,?)`, int64((i+1)%3+1), id); err != nil {
			return err
		}
	}
	_, err = tx.Exec(`INSERT INTO follows VALUES(1,2)`)
	if err != nil {
		return err
	}
	commentTime := seedTime.Add(15 * time.Minute).Format(time.RFC3339)
	_, err = tx.Exec(`INSERT INTO comments(article_id,author_id,body,created,updated) VALUES(1,2,'Keeping the draft intact when a request fails is a small detail that makes a big difference.',?,?)`, commentTime, commentTime)
	if err != nil {
		return err
	}
	return tx.Commit()
}

func slugify(title string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(title) {
		if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
			b.WriteRune(r)
		} else if b.Len() > 0 && !strings.HasSuffix(b.String(), "-") {
			b.WriteByte('-')
		}
	}
	s := strings.Trim(b.String(), "-")
	if len(s) > 80 {
		s = strings.TrimRight(s[:80], "-")
	}
	if s == "" {
		s = "article"
	}
	return s
}

func jsonBytes(v any) []byte { b, _ := json.Marshal(v); return b }
