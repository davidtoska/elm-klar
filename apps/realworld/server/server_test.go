package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type fixture struct {
	t       *testing.T
	db      *sql.DB
	app     *klar.App[*account]
	handler http.Handler
	path    string
}

func setup(t *testing.T) *fixture {
	t.Helper()
	path := filepath.Join(t.TempDir(), "test.sqlite")
	app, err := newApp(path, os.DirFS("../public"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.Close() })
	if err = seed(app.DB()); err != nil {
		t.Fatal(err)
	}
	return &fixture{t, app.DB(), app, app, path}
}
func (f *fixture) call(method, path, token string, body any, status int) map[string]json.RawMessage {
	f.t.Helper()
	var b []byte
	if body != nil {
		b = jsonBytes(body)
	}
	r := httptest.NewRequest(method, path, bytes.NewReader(b))
	r.Header.Set("Content-Type", "application/json")
	if token != "" {
		r.Header.Set("Authorization", "Token "+token)
	}
	w := httptest.NewRecorder()
	f.handler.ServeHTTP(w, r)
	if w.Code != status {
		f.t.Fatalf("%s %s: want %d got %d: %s", method, path, status, w.Code, w.Body.String())
	}
	result := map[string]json.RawMessage{}
	if w.Body.Len() > 0 {
		if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
			f.t.Fatal(err)
		}
	}
	return result
}
func (f *fixture) login(name string) string {
	f.t.Helper()
	data := f.call("POST", "/api/users/login", "", map[string]any{"user": map[string]string{"username": name}}, 200)
	var u User
	json.Unmarshal(data["user"], &u)
	if u.Token == "" {
		f.t.Fatal("missing session token")
	}
	return u.Token
}
func payload(title string) any {
	return map[string]any{"article": map[string]any{"title": title, "description": "A precise introduction", "body": "## A useful idea\n\nKeep **writing**.", "tagList": []string{"elm", "testing"}}}
}
func readArticle(t *testing.T, data map[string]json.RawMessage) Article {
	t.Helper()
	var a Article
	if err := json.Unmarshal(data["article"], &a); err != nil {
		t.Fatal(err)
	}
	return a
}

func TestDemoSessionAndLogout(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	f.call("GET", "/api/user", token, nil, 200)
	f.call("GET", "/api/user", "garbage", nil, 401)
	f.call("DELETE", "/api/session", token, nil, 204)
	f.call("GET", "/api/user", token, nil, 401)
}
func TestSessionCookie(t *testing.T) {
	f := setup(t)
	r := httptest.NewRequest("POST", "/api/users/login", strings.NewReader(`{"user":{"username":"alex"}}`))
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	f.handler.ServeHTTP(w, r)
	cookies := w.Result().Cookies()
	if len(cookies) != 1 || !cookies[0].HttpOnly || cookies[0].SameSite != http.SameSiteStrictMode {
		t.Fatal("cookie must be HttpOnly and same-site")
	}
	r = httptest.NewRequest("GET", "/api/user", nil)
	r.AddCookie(cookies[0])
	w = httptest.NewRecorder()
	f.handler.ServeHTTP(w, r)
	if w.Code != 200 {
		t.Fatal(w.Code)
	}
}
func TestArticlesCRUDAndOwnership(t *testing.T) {
	f := setup(t)
	alex := f.login("alex")
	sam := f.login("sam")
	a := readArticle(t, f.call("POST", "/api/articles", alex, payload("My article"), 201))
	var feed []Article
	json.Unmarshal(f.call("GET", "/api/articles?limit=1", alex, nil, 200)["articles"], &feed)
	if len(feed) != 1 || feed[0].Slug != a.Slug {
		t.Fatal("new publications must precede seeded articles")
	}
	f.call("PUT", "/api/articles/"+a.Slug, sam, payload("Stolen"), 403)
	f.call("DELETE", "/api/articles/"+a.Slug, sam, nil, 403)
	changed := readArticle(t, f.call("PUT", "/api/articles/"+a.Slug, alex, map[string]any{"article": map[string]string{"title": "Renamed"}}, 200))
	if changed.Slug == a.Slug || changed.Body != a.Body {
		t.Fatal("title change must change slug and retain omitted fields")
	}
	f.call("GET", "/api/articles/"+a.Slug, "", nil, 404)
	f.call("DELETE", "/api/articles/"+changed.Slug, alex, nil, 204)
	f.call("GET", "/api/articles/"+changed.Slug, "", nil, 404)
}
func TestDuplicateTitlesAreDistinct(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	a := readArticle(t, f.call("POST", "/api/articles", token, payload("Same title"), 201))
	b := readArticle(t, f.call("POST", "/api/articles", token, payload("Same title"), 201))
	if a.Slug == b.Slug {
		t.Fatal("duplicate titles collided")
	}
}
func TestFilterPaginationAndFeed(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	var first, second []Article
	var count int
	data := f.call("GET", "/api/articles?limit=6", "", nil, 200)
	json.Unmarshal(data["articles"], &first)
	json.Unmarshal(data["articlesCount"], &count)
	if len(first) != 6 || count != 18 {
		t.Fatalf("page size/count %d/%d", len(first), count)
	}
	data = f.call("GET", "/api/articles?limit=6&offset=6", "", nil, 200)
	json.Unmarshal(data["articles"], &second)
	if first[0].Slug == second[0].Slug {
		t.Fatal("offset ignored")
	}
	for _, query := range []string{"tag=design", "author=morgan", "favorited=alex"} {
		data = f.call("GET", "/api/articles?"+query, "", nil, 200)
		var found []Article
		json.Unmarshal(data["articles"], &found)
		if len(found) == 0 {
			t.Fatal("filter empty", query)
		}
		for _, a := range found {
			if query == "author=morgan" && a.Author.Username != "morgan" {
				t.Fatal("wrong author")
			}
			if query == "tag=design" && !strings.Contains(strings.Join(a.TagList, ","), "design") {
				t.Fatal("wrong tag")
			}
		}
	}
	data = f.call("GET", "/api/articles/feed", token, nil, 200)
	json.Unmarshal(data["articles"], &first)
	if len(first) != 6 {
		t.Fatal("seeded follow feed")
	}
	for _, a := range first {
		if a.Author.Username != "morgan" {
			t.Fatal("feed includes unfollowed author")
		}
	}
	f.call("GET", "/api/articles/feed", "", nil, 401)
	f.call("GET", "/api/articles?limit=-1", "", nil, 422)
	data = f.call("GET", "/api/articles?offset=99999", "", nil, 200)
	if string(data["articles"]) != "[]" {
		t.Fatal("empty arrays must not be null")
	}
}
func TestFavoriteAndFollowIdempotence(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	a := readArticle(t, f.call("GET", "/api/articles/make-space-for-the-work-1", token, nil, 200))
	for range 2 {
		liked := readArticle(t, f.call("POST", "/api/articles/"+a.Slug+"/favorite", token, nil, 200))
		if !liked.Favorited || liked.FavoritesCount != a.FavoritesCount+1 {
			t.Fatal("favorite not idempotent")
		}
	}
	for range 2 {
		unliked := readArticle(t, f.call("DELETE", "/api/articles/"+a.Slug+"/favorite", token, nil, 200))
		if unliked.Favorited || unliked.FavoritesCount != a.FavoritesCount {
			t.Fatal("unfavorite not idempotent")
		}
	}
	for range 2 {
		f.call("POST", "/api/profiles/sam/follow", token, nil, 200)
	}
	f.call("POST", "/api/profiles/alex/follow", token, nil, 422)
	for range 2 {
		f.call("DELETE", "/api/profiles/sam/follow", token, nil, 200)
	}
}
func TestCommentsOwnershipAndCascade(t *testing.T) {
	f := setup(t)
	alex := f.login("alex")
	sam := f.login("sam")
	a := readArticle(t, f.call("POST", "/api/articles", alex, payload("Discussion"), 201))
	data := f.call("POST", "/api/articles/"+a.Slug+"/comments", sam, map[string]any{"comment": map[string]string{"body": "A thought"}}, 201)
	var c Comment
	json.Unmarshal(data["comment"], &c)
	path := fmt.Sprintf("/api/articles/%s/comments/%d", a.Slug, c.ID)
	f.call("DELETE", path, alex, nil, 403)
	f.call("DELETE", fmt.Sprintf("/api/articles/make-space-for-the-work-1/comments/%d", c.ID), sam, nil, 404)
	f.call("DELETE", path, sam, nil, 204)
	f.call("POST", "/api/articles/"+a.Slug+"/comments", alex, map[string]any{"comment": map[string]string{"body": "Another"}}, 201)
	f.call("POST", "/api/articles/"+a.Slug+"/favorite", sam, nil, 200)
	f.call("DELETE", "/api/articles/"+a.Slug, alex, nil, 204)
	var count int
	f.db.QueryRow(`SELECT COUNT(*) FROM tags WHERE tag='testing'`).Scan(&count)
	if count != 0 {
		t.Fatal("orphaned tags")
	}
	var check int
	f.db.QueryRow(`SELECT COUNT(*) FROM pragma_foreign_key_check`).Scan(&check)
	if check != 0 {
		t.Fatal("foreign key violation")
	}
}
func TestValidationPreservesArticle(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	a := readArticle(t, f.call("POST", "/api/articles", token, payload("Preserve me"), 201))
	f.call("PUT", "/api/articles/"+a.Slug, token, map[string]any{"article": map[string]string{"body": "  "}}, 422)
	after := readArticle(t, f.call("GET", "/api/articles/"+a.Slug, token, nil, 200))
	if after.Body != a.Body {
		t.Fatal("invalid write changed article")
	}
	f.call("POST", "/api/articles", token, map[string]any{}, 422)
	f.call("POST", "/api/articles", "", payload("No session"), 401)
	f.call("POST", "/api/articles/"+a.Slug+"/comments", token, map[string]any{"comment": map[string]string{"body": " "}}, 422)
}
func TestRegistrationAndProfileValidation(t *testing.T) {
	f := setup(t)
	f.call("POST", "/api/users", "", map[string]any{"user": map[string]string{"username": "alex"}}, 422)
	f.call("POST", "/api/users", "", map[string]any{"user": map[string]string{"username": "demo-writer"}}, 200)
	token := f.login("demo-writer")
	f.call("PUT", "/api/user", token, map[string]any{"user": map[string]string{"username": "sam"}}, 422)
	f.call("PUT", "/api/user", token, map[string]any{"user": map[string]string{"image": "javascript:alert(1)"}}, 422)
	data := f.call("PUT", "/api/user", token, map[string]any{"user": map[string]string{"username": "writer", "bio": "New bio", "email": "writer@example.test"}}, 200)
	var u User
	json.Unmarshal(data["user"], &u)
	if u.Username != "writer" || u.Bio != "New bio" {
		t.Fatal("profile not saved")
	}
	f.call("GET", "/api/profiles/writer", "", nil, 200)
}
func TestPersistenceAfterReopen(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	a := readArticle(t, f.call("POST", "/api/articles", token, payload("Persistent article"), 201))
	f.app.Close()
	app, err := newApp(f.path, os.DirFS("../public"))
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	if err = seed(app.DB()); err != nil {
		t.Fatal(err)
	}
	f.db, f.app, f.handler = app.DB(), app, app
	saved := readArticle(t, f.call("GET", "/api/articles/"+a.Slug, token, nil, 200))
	if saved.Body != a.Body {
		t.Fatal("lost saved body")
	}
	f.call("GET", "/api/user", token, nil, 200)
}
func TestMalformedAndCrossOriginRequests(t *testing.T) {
	f := setup(t)
	for _, body := range []string{`{`, `{} {}`, strings.Repeat("x", 300000)} {
		r := httptest.NewRequest("POST", "/api/users", strings.NewReader(body))
		r.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		f.handler.ServeHTTP(w, r)
		if w.Code != 400 {
			t.Fatal("invalid JSON accepted", w.Code)
		}
	}
	r := httptest.NewRequest("POST", "http://localhost/api/users/login", strings.NewReader(`{"user":{"username":"alex"}}`))
	r.Header.Set("Origin", "https://unrelated.example")
	w := httptest.NewRecorder()
	f.handler.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal("cross-origin request accepted")
	}
}

func (f *fixture) keyedPost(path, token, key string, body any, status int) *httptest.ResponseRecorder {
	f.t.Helper()
	r := httptest.NewRequest("POST", path, bytes.NewReader(jsonBytes(body)))
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Authorization", "Token "+token)
	r.Header.Set("Idempotency-Key", key)
	w := httptest.NewRecorder()
	f.handler.ServeHTTP(w, r)
	if w.Code != status {
		f.t.Fatalf("POST %s: want %d got %d: %s", path, status, w.Code, w.Body.String())
	}
	return w
}
func TestIdempotentCreateReturnsFirstResult(t *testing.T) {
	f := setup(t)
	token := f.login("alex")
	first := f.keyedPost("/api/articles", token, "k-1", payload("Retried"), 201)
	second := f.keyedPost("/api/articles", token, "k-1", payload("Retried"), 201)
	if first.Body.String() != second.Body.String() || second.Header().Get("Idempotent-Replay") != "true" {
		t.Fatal("repeat must return the first result", first.Body.String(), second.Body.String())
	}
	var count int
	if err := f.db.QueryRow("SELECT count(*) FROM articles WHERE title='Retried'").Scan(&count); err != nil || count != 1 {
		t.Fatal("articles written", count, err)
	}
	f.keyedPost("/api/articles", token, "k-2", payload("Retried"), 201)
	if err := f.db.QueryRow("SELECT count(*) FROM articles WHERE title='Retried'").Scan(&count); err != nil || count != 2 {
		t.Fatal("a new key must write", count, err)
	}
	f.keyedPost("/api/articles", f.login("alex"), "k-1", payload("Other"), 422)
}
