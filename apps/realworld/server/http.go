package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// KLAR-GO GAP: this whole file (own error body {"errors":...}, optional Idempotency-Key, session-aware
// public GETs, public register, inline-script CSP) waits for klar-go; see FINDINGS.md "klar-go".
type server struct {
	db     *sql.DB
	public string
}
type apiError struct {
	status int
	fields map[string][]string
}

func (e apiError) Error() string { return fmt.Sprint(e.fields) }
func invalid(field, message string) error {
	return apiError{422, map[string][]string{field: {message}}}
}
func failure(status int, message string) error {
	return apiError{status, map[string][]string{"body": {message}}}
}
func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}
func endpoint(fn func(http.ResponseWriter, *http.Request) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if err := fn(w, r); err != nil {
			var e apiError
			switch {
			case errors.As(err, &e):
			case errors.Is(err, sql.ErrNoRows):
				e = apiError{404, map[string][]string{"body": {"Not found."}}}
			default:
				log.Printf("%s %s: %v", r.Method, r.URL.Path, err)
				e = apiError{500, map[string][]string{"body": {"The server could not finish this request. Try again."}}}
			}
			writeJSON(w, e.status, map[string]any{"errors": e.fields})
		}
	}
}
func decode(w http.ResponseWriter, r *http.Request, value any) error {
	if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
		return failure(415, "Expected application/json.")
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256<<10))
	if err := d.Decode(value); err != nil {
		return failure(400, "Invalid JSON or request larger than 256 KiB.")
	}
	if d.Decode(&struct{}{}) != io.EOF {
		return failure(400, "Expected exactly one JSON object.")
	}
	return nil
}
func newServer(db *sql.DB, public string) http.Handler {
	s := &server{db, public}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", endpoint(func(w http.ResponseWriter, r *http.Request) error {
		if err := db.PingContext(r.Context()); err != nil {
			return err
		}
		writeJSON(w, 200, map[string]string{"status": "ok", "database": "sqlite"})
		return nil
	}))
	mux.HandleFunc("GET /api/demo/users", endpoint(s.demoUsers))
	mux.HandleFunc("POST /api/users/login", endpoint(s.login))
	mux.HandleFunc("POST /api/users", endpoint(s.idempotent(s.register)))
	mux.HandleFunc("DELETE /api/session", endpoint(s.logout))
	mux.HandleFunc("GET /api/user", endpoint(s.currentUser))
	mux.HandleFunc("PUT /api/user", endpoint(s.updateUser))
	mux.HandleFunc("GET /api/profiles/{username}", endpoint(s.getProfile))
	mux.HandleFunc("POST /api/profiles/{username}/follow", endpoint(s.follow))
	mux.HandleFunc("DELETE /api/profiles/{username}/follow", endpoint(s.follow))
	mux.HandleFunc("GET /api/articles", endpoint(s.listArticles))
	mux.HandleFunc("GET /api/articles/feed", endpoint(s.listArticles))
	mux.HandleFunc("POST /api/articles", endpoint(s.idempotent(s.saveArticle)))
	mux.HandleFunc("GET /api/articles/{slug}", endpoint(s.getArticle))
	mux.HandleFunc("PUT /api/articles/{slug}", endpoint(s.saveArticle))
	mux.HandleFunc("DELETE /api/articles/{slug}", endpoint(s.deleteArticle))
	mux.HandleFunc("POST /api/articles/{slug}/favorite", endpoint(s.favorite))
	mux.HandleFunc("DELETE /api/articles/{slug}/favorite", endpoint(s.favorite))
	mux.HandleFunc("GET /api/articles/{slug}/comments", endpoint(s.listComments))
	mux.HandleFunc("POST /api/articles/{slug}/comments", endpoint(s.idempotent(s.addComment)))
	mux.HandleFunc("DELETE /api/articles/{slug}/comments/{id}", endpoint(s.deleteComment))
	mux.HandleFunc("GET /api/tags", endpoint(s.tags))
	mux.HandleFunc("/api/", endpoint(func(w http.ResponseWriter, r *http.Request) error {
		return failure(404, "Unknown API endpoint or method.")
	}))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" && r.Method != "HEAD" {
			http.Error(w, "Method not allowed", 405)
			return
		}
		if r.URL.Path == "/main.js" {
			http.ServeFile(w, r, filepath.Join(public, "main.js"))
			return
		}
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		if _, err := os.Stat(filepath.Join(public, "index.html")); err != nil {
			http.Error(w, "Run npm run build first.", 503)
			return
		}
		http.ServeFile(w, r, filepath.Join(public, "index.html"))
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:; object-src 'none'; frame-ancestors 'none'; base-uri 'self'")
		if origin := r.Header.Get("Origin"); origin != "" {
			u, err := url.Parse(origin)
			if err != nil || u.Host != r.Host {
				writeJSON(w, 403, map[string]any{"errors": map[string][]string{"body": {"Use this demo from its own local address."}}})
				return
			}
		}
		mux.ServeHTTP(w, r)
	})
}
func (s *server) identity(r *http.Request) (int64, string) {
	token := strings.TrimPrefix(r.Header.Get("Authorization"), "Token ")
	if token == "" {
		if c, err := r.Cookie("conduit_session"); err == nil {
			token = c.Value
		}
	}
	var id int64
	_ = s.db.QueryRow(`SELECT user_id FROM sessions WHERE token=? AND expires>?`, token, time.Now().Unix()).Scan(&id)
	return id, token
}
func (s *server) require(r *http.Request) (int64, error) {
	id, _ := s.identity(r)
	if id == 0 {
		return 0, failure(401, "Choose a demo identity to continue.")
	}
	return id, nil
}
func (s *server) session(w http.ResponseWriter, id int64) error {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return err
	}
	token := hex.EncodeToString(b)
	if _, err := s.db.Exec(`DELETE FROM sessions WHERE expires<=?`, time.Now().Unix()); err != nil {
		return err
	}
	if _, err := s.db.Exec(`INSERT INTO sessions VALUES(?,?,?)`, token, id, time.Now().Add(7*24*time.Hour).Unix()); err != nil {
		return err
	}
	http.SetCookie(w, &http.Cookie{Name: "conduit_session", Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 7 * 24 * 3600})
	u, err := user(s.db, id, token)
	if err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"user": u})
	return nil
}
func (s *server) demoUsers(w http.ResponseWriter, r *http.Request) error {
	rows, err := s.db.Query(`SELECT username,bio,image FROM users ORDER BY id`)
	if err != nil {
		return err
	}
	defer rows.Close()
	users := []Profile{}
	for rows.Next() {
		var p Profile
		if err = rows.Scan(&p.Username, &p.Bio, &p.Image); err != nil {
			return err
		}
		users = append(users, p)
	}
	if err = rows.Err(); err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"profiles": users})
	return nil
}
func (s *server) login(w http.ResponseWriter, r *http.Request) error {
	var input struct {
		User struct{ Username, Email string }
	}
	if err := decode(w, r, &input); err != nil {
		return err
	}
	var id int64
	err := s.db.QueryRow(`SELECT id FROM users WHERE (username=? AND ?<>'') OR (email=? AND ?<>'')`, input.User.Username, input.User.Username, input.User.Email, input.User.Email).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return invalid("username", "Choose an existing demo identity.")
	}
	if err != nil {
		return err
	}
	return s.session(w, id)
}
func validUsername(name string) bool {
	if len(name) < 2 || len(name) > 32 {
		return false
	}
	for _, c := range name {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-' || c == '_') {
			return false
		}
	}
	return true
}
func (s *server) register(w http.ResponseWriter, r *http.Request) error {
	var input struct{ User struct{ Username string } }
	if err := decode(w, r, &input); err != nil {
		return err
	}
	name := input.User.Username
	if !validUsername(name) {
		return invalid("username", "Use 2–32 letters, digits, dashes or underscores.")
	}
	var exists bool
	if err := s.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM users WHERE username=?)`, name).Scan(&exists); err != nil {
		return err
	}
	if exists {
		return invalid("username", "This username is already taken.")
	}
	result, err := s.db.Exec(`INSERT INTO users(username,email) VALUES(?,?)`, name, strings.ToLower(name)+"@example.test")
	if err != nil {
		return err
	}
	id, err := result.LastInsertId()
	if err != nil {
		return err
	}
	return s.session(w, id)
}
func (s *server) logout(w http.ResponseWriter, r *http.Request) error {
	_, token := s.identity(r)
	if _, err := s.db.Exec(`DELETE FROM sessions WHERE token=?`, token); err != nil {
		return err
	}
	http.SetCookie(w, &http.Cookie{Name: "conduit_session", Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	w.WriteHeader(204)
	return nil
}
func (s *server) currentUser(w http.ResponseWriter, r *http.Request) error {
	id, token := s.identity(r)
	if id == 0 {
		return failure(401, "Choose a demo identity to continue.")
	}
	u, err := user(s.db, id, token)
	if err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"user": u})
	return nil
}
func (s *server) updateUser(w http.ResponseWriter, r *http.Request) error {
	id, err := s.require(r)
	if err != nil {
		return err
	}
	_, token := s.identity(r)
	u, err := user(s.db, id, token)
	if err != nil {
		return err
	}
	var input struct {
		User struct{ Username, Email, Bio, Image *string }
	}
	if err = decode(w, r, &input); err != nil {
		return err
	}
	if input.User.Username != nil {
		u.Username = *input.User.Username
	}
	if input.User.Email != nil {
		u.Email = *input.User.Email
	}
	if input.User.Bio != nil {
		u.Bio = *input.User.Bio
	}
	if input.User.Image != nil {
		u.Image = *input.User.Image
	}
	if !validUsername(u.Username) {
		return invalid("username", "Use 2–32 letters, digits, dashes or underscores.")
	}
	if len(u.Email) > 254 || !strings.HasSuffix(u.Email, "@example.test") {
		return invalid("email", "Use an @example.test address for this demo.")
	}
	if len(u.Bio) > 2000 {
		return invalid("bio", "Keep your bio under 2,000 bytes.")
	}
	if u.Image != "" {
		imageURL, e := url.Parse(u.Image)
		if e != nil || imageURL.Scheme != "https" || imageURL.Host == "" || len(u.Image) > 2000 {
			return invalid("image", "Use an HTTPS image URL, or leave it empty for initials.")
		}
	}
	for _, f := range []struct{ key, value string }{{"username", u.Username}, {"email", u.Email}} {
		var exists bool
		if err = s.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM users WHERE `+f.key+`=? AND id<>?)`, f.value, id).Scan(&exists); err != nil {
			return err
		}
		if exists {
			return invalid(f.key, "Already taken by another demo identity.")
		}
	}
	_, err = s.db.Exec(`UPDATE users SET username=?,email=?,bio=?,image=? WHERE id=?`, u.Username, u.Email, u.Bio, u.Image, id)
	if err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"user": u})
	return nil
}
func (s *server) profileID(r *http.Request) (id int64, err error) {
	err = s.db.QueryRow(`SELECT id FROM users WHERE username=?`, r.PathValue("username")).Scan(&id)
	return
}
func (s *server) getProfile(w http.ResponseWriter, r *http.Request) error {
	id, err := s.profileID(r)
	if err != nil {
		return err
	}
	viewer, _ := s.identity(r)
	p, err := profile(s.db, id, viewer)
	if err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"profile": p})
	return nil
}
func (s *server) follow(w http.ResponseWriter, r *http.Request) error {
	viewer, err := s.require(r)
	if err != nil {
		return err
	}
	id, err := s.profileID(r)
	if err != nil {
		return err
	}
	if id == viewer {
		return invalid("username", "You cannot follow yourself.")
	}
	if r.Method == "POST" {
		_, err = s.db.Exec(`INSERT OR IGNORE INTO follows VALUES(?,?)`, viewer, id)
	} else {
		_, err = s.db.Exec(`DELETE FROM follows WHERE follower_id=? AND author_id=?`, viewer, id)
	}
	if err != nil {
		return err
	}
	return s.getProfile(w, r)
}
func (s *server) articleID(r *http.Request) (id, author int64, err error) {
	err = s.db.QueryRow(`SELECT id,author_id FROM articles WHERE slug=?`, r.PathValue("slug")).Scan(&id, &author)
	return
}
func (s *server) getArticle(w http.ResponseWriter, r *http.Request) error {
	id, _, err := s.articleID(r)
	if err != nil {
		return err
	}
	return s.sendArticle(w, r, id, 200)
}
func (s *server) sendArticle(w http.ResponseWriter, r *http.Request, id int64, status int) error {
	viewer, _ := s.identity(r)
	a, err := article(s.db, id, viewer)
	if err != nil {
		return err
	}
	writeJSON(w, status, map[string]any{"article": a})
	return nil
}
func queryInt(r *http.Request, name string, fallback, min, max int) (int, error) {
	raw := r.URL.Query().Get(name)
	if raw == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < min || n > max {
		return 0, invalid(name, fmt.Sprintf("Choose an integer from %d to %d.", min, max))
	}
	return n, nil
}
func (s *server) listArticles(w http.ResponseWriter, r *http.Request) error {
	viewer, _ := s.identity(r)
	where := []string{"1=1"}
	args := []any{}
	if r.URL.Path == "/api/articles/feed" {
		if viewer == 0 {
			return failure(401, "Choose a demo identity to see your feed.")
		}
		where = append(where, `EXISTS(SELECT 1 FROM follows WHERE follower_id=? AND author_id=a.author_id)`)
		args = append(args, viewer)
	}
	for _, filter := range []struct{ key, sql string }{{"tag", `EXISTS(SELECT 1 FROM tags WHERE article_id=a.id AND tag=?)`}, {"author", `a.author_id=(SELECT id FROM users WHERE username=?)`}, {"favorited", `EXISTS(SELECT 1 FROM favorites JOIN users ON users.id=favorites.user_id WHERE article_id=a.id AND username=?)`}} {
		if v := r.URL.Query().Get(filter.key); v != "" {
			where = append(where, filter.sql)
			args = append(args, v)
		}
	}
	limit, err := queryInt(r, "limit", 20, 1, 100)
	if err != nil {
		return err
	}
	offset, err := queryInt(r, "offset", 0, 0, 1000000)
	if err != nil {
		return err
	}
	condition := strings.Join(where, " AND ")
	var total int
	if err = s.db.QueryRow(`SELECT COUNT(*) FROM articles a WHERE `+condition, args...).Scan(&total); err != nil {
		return err
	}
	rows, err := s.db.Query(`SELECT a.id FROM articles a WHERE `+condition+` ORDER BY a.created DESC,a.id DESC LIMIT ? OFFSET ?`, append(args, limit, offset)...)
	if err != nil {
		return err
	}
	ids := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	articles := []Article{}
	for _, id := range ids {
		a, e := article(s.db, id, viewer)
		if e != nil {
			return e
		}
		a.Body = "" // The current RealWorld list contract omits article bodies.
		articles = append(articles, a)
	}
	writeJSON(w, 200, map[string]any{"articles": articles, "articlesCount": total})
	return nil
}
func (s *server) saveArticle(w http.ResponseWriter, r *http.Request) error {
	viewer, err := s.require(r)
	if err != nil {
		return err
	}
	id := int64(0)
	a := Article{TagList: []string{}}
	status := 201
	if r.Method == "PUT" {
		var author int64
		id, author, err = s.articleID(r)
		if err != nil {
			return err
		}
		if author != viewer {
			return failure(403, "Only the author can edit this article.")
		}
		a, err = article(s.db, id, viewer)
		if err != nil {
			return err
		}
		status = 200
	}
	var input struct {
		Article struct {
			Title, Description, Body *string
			TagList                  *[]string
		}
	}
	if err = decode(w, r, &input); err != nil {
		return err
	}
	previousTitle := a.Title
	if input.Article.Title != nil {
		a.Title = *input.Article.Title
	}
	if input.Article.Description != nil {
		a.Description = *input.Article.Description
	}
	if input.Article.Body != nil {
		a.Body = *input.Article.Body
	}
	if input.Article.TagList != nil {
		a.TagList = *input.Article.TagList
	}
	for _, f := range []struct {
		key, value string
		max        int
	}{{"title", a.Title, 200}, {"description", a.Description, 500}, {"body", a.Body, 100000}} {
		if strings.TrimSpace(f.value) == "" {
			return invalid(f.key, "This field is required.")
		}
		if len(f.value) > f.max {
			return invalid(f.key, fmt.Sprintf("Use at most %d bytes.", f.max))
		}
	}
	if len(a.TagList) > 12 {
		return invalid("tagList", "Use at most 12 tags.")
	}
	for _, tag := range a.TagList {
		if strings.TrimSpace(tag) == "" || len(tag) > 40 {
			return invalid("tagList", "Each tag must contain 1–40 bytes.")
		}
	}
	stamp := time.Now().UTC().Format(time.RFC3339)
	slug := a.Slug
	if a.Title != previousTitle || id == 0 {
		suffix := make([]byte, 6)
		if _, err = rand.Read(suffix); err != nil {
			return err
		}
		slug = slugify(a.Title) + "-" + hex.EncodeToString(suffix)
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if id == 0 {
		res, e := tx.Exec(`INSERT INTO articles(slug,author_id,title,description,body,created,updated) VALUES(?,?,?,?,?,?,?)`, slug, viewer, a.Title, a.Description, a.Body, stamp, stamp)
		if e != nil {
			return e
		}
		id, err = res.LastInsertId()
	} else {
		_, err = tx.Exec(`UPDATE articles SET slug=?,title=?,description=?,body=?,updated=? WHERE id=?`, slug, a.Title, a.Description, a.Body, stamp, id)
	}
	if err != nil {
		return err
	}
	if _, err = tx.Exec(`DELETE FROM tags WHERE article_id=?`, id); err != nil {
		return err
	}
	for _, tag := range a.TagList {
		if _, err = tx.Exec(`INSERT OR IGNORE INTO tags VALUES(?,?)`, id, tag); err != nil {
			return err
		}
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	return s.sendArticle(w, r, id, status)
}
func (s *server) deleteArticle(w http.ResponseWriter, r *http.Request) error {
	viewer, err := s.require(r)
	if err != nil {
		return err
	}
	id, author, err := s.articleID(r)
	if err != nil {
		return err
	}
	if author != viewer {
		return failure(403, "Only the author can delete this article.")
	}
	if _, err = s.db.Exec(`DELETE FROM articles WHERE id=?`, id); err != nil {
		return err
	}
	w.WriteHeader(204)
	return nil
}
func (s *server) favorite(w http.ResponseWriter, r *http.Request) error {
	viewer, err := s.require(r)
	if err != nil {
		return err
	}
	id, _, err := s.articleID(r)
	if err != nil {
		return err
	}
	if r.Method == "POST" {
		_, err = s.db.Exec(`INSERT OR IGNORE INTO favorites VALUES(?,?)`, viewer, id)
	} else {
		_, err = s.db.Exec(`DELETE FROM favorites WHERE user_id=? AND article_id=?`, viewer, id)
	}
	if err != nil {
		return err
	}
	return s.sendArticle(w, r, id, 200)
}
func (s *server) listComments(w http.ResponseWriter, r *http.Request) error {
	id, _, err := s.articleID(r)
	if err != nil {
		return err
	}
	viewer, _ := s.identity(r)
	rows, err := s.db.Query(`SELECT c.id,c.body,c.created,c.updated,u.username,u.bio,u.image,EXISTS(SELECT 1 FROM follows WHERE follower_id=? AND author_id=u.id) FROM comments c JOIN users u ON u.id=c.author_id WHERE article_id=? ORDER BY c.created,c.id`, viewer, id)
	if err != nil {
		return err
	}
	defer rows.Close()
	comments := []Comment{}
	for rows.Next() {
		var c Comment
		if err = rows.Scan(&c.ID, &c.Body, &c.CreatedAt, &c.UpdatedAt, &c.Author.Username, &c.Author.Bio, &c.Author.Image, &c.Author.Following); err != nil {
			return err
		}
		comments = append(comments, c)
	}
	if err = rows.Err(); err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"comments": comments})
	return nil
}
func (s *server) addComment(w http.ResponseWriter, r *http.Request) error {
	viewer, err := s.require(r)
	if err != nil {
		return err
	}
	id, _, err := s.articleID(r)
	if err != nil {
		return err
	}
	var input struct{ Comment struct{ Body string } }
	if err = decode(w, r, &input); err != nil {
		return err
	}
	body := input.Comment.Body
	if strings.TrimSpace(body) == "" || len(body) > 10000 {
		return invalid("body", "Write a comment of 1–10,000 bytes.")
	}
	stamp := time.Now().UTC().Format(time.RFC3339)
	res, err := s.db.Exec(`INSERT INTO comments(article_id,author_id,body,created,updated) VALUES(?,?,?,?,?)`, id, viewer, body, stamp, stamp)
	if err != nil {
		return err
	}
	commentID, err := res.LastInsertId()
	if err != nil {
		return err
	}
	author, err := profile(s.db, viewer, viewer)
	if err != nil {
		return err
	}
	writeJSON(w, 201, map[string]any{"comment": Comment{commentID, body, stamp, stamp, author}})
	return nil
}
func (s *server) deleteComment(w http.ResponseWriter, r *http.Request) error {
	viewer, err := s.require(r)
	if err != nil {
		return err
	}
	articleID, _, err := s.articleID(r)
	if err != nil {
		return err
	}
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil {
		return failure(404, "Comment not found.")
	}
	var author int64
	if err = s.db.QueryRow(`SELECT author_id FROM comments WHERE id=? AND article_id=?`, id, articleID).Scan(&author); err != nil {
		return err
	}
	if viewer != author {
		return failure(403, "Only the author can delete this comment.")
	}
	if _, err = s.db.Exec(`DELETE FROM comments WHERE id=?`, id); err != nil {
		return err
	}
	w.WriteHeader(204)
	return nil
}
func (s *server) tags(w http.ResponseWriter, r *http.Request) error {
	rows, err := s.db.Query(`SELECT DISTINCT tag FROM tags ORDER BY tag`)
	if err != nil {
		return err
	}
	defer rows.Close()
	tags := []string{}
	for rows.Next() {
		var tag string
		if err = rows.Scan(&tag); err != nil {
			return err
		}
		tags = append(tags, tag)
	}
	if err = rows.Err(); err != nil {
		return err
	}
	writeJSON(w, 200, map[string]any{"tags": tags})
	return nil
}
