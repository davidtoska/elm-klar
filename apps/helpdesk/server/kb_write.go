package main

import (
	"net/http"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The knowledge base, write side (S34): categories, articles, their revisions and the
// restore. Review and publishing are in kb_review.go.

// kbDetail is one article as its page shows it: the text, what the reader may do with it,
// who can review it, and the tickets that linked it (the ones the reader may see).
type kbDetail struct {
	kbArticle
	Allowed   map[string]bool `json:"allowed"`
	Reviewers []kbPerson      `json:"reviewers"`
	// Tickets are the newest ten that linked the article; SolvedWithoutReopen counts the
	// linked tickets that were solved and never reopened.
	Tickets             []Brief `json:"tickets"`
	SolvedWithoutReopen int     `json:"solvedWithoutReopen"`
}

type kbPerson struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// mayEditArticle: a person with kb.publish edits anything that is not archived; an author
// without it edits a draft only, so nothing published changes without a review.
func (c *Ctx) mayEditArticle(a kbArticle) bool {
	if a.Status == "archived" || !c.User.Can("kb.write") {
		return false
	}
	return c.User.Can("kb.publish") || (a.AuthorID == c.User.ID && a.Status == "draft")
}

// mayDecideArticle: the named reviewer, or a lead or administrator, but never the author.
func (c *Ctx) mayDecideArticle(a kbArticle) bool {
	if a.Status != "review" || !c.User.Can("kb.publish") || a.AuthorID == c.User.ID {
		return false
	}
	return (a.ReviewerID != nil && *a.ReviewerID == c.User.ID) || c.User.Role == "lead" || c.User.Role == "admin"
}

func (c *Ctx) articleDetail(a kbArticle) (any, error) {
	d := kbDetail{kbArticle: a, Reviewers: []kbPerson{}, Tickets: []Brief{}}
	own := a.AuthorID == c.User.ID || c.User.Can("kb.publish")
	d.Allowed = map[string]bool{
		"edit":    c.mayEditArticle(a),
		"submit":  a.Status == "draft" && own && c.User.Can("kb.write"),
		"decide":  c.mayDecideArticle(a),
		"archive": a.Status == "published" && c.User.Can("kb.publish"),
		"reopen":  a.Status == "archived" && c.User.Can("kb.publish"),
		"restore": a.Status != "archived" && c.User.Can("kb.publish"),
	}
	if d.Allowed["submit"] {
		rows, err := c.DB.Query(`SELECT id,name FROM users WHERE active=1 AND id<>? AND role_name IN ('`+strings.Join(editors, "','")+`') AND name<>'System' ORDER BY name`, a.AuthorID)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var p kbPerson
			if err = rows.Scan(&p.ID, &p.Name); err != nil {
				rows.Close()
				return nil, err
			}
			d.Reviewers = append(d.Reviewers, p)
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	linked := `ticket_articles ta JOIN tickets t ON t.id=ta.ticket_id WHERE ta.article_id=? AND ` + c.visibleTickets()
	if err := c.DB.QueryRow(`SELECT COALESCE(SUM(t.status IN ('solved','closed') AND t.reopen_count=0),0) FROM `+linked, a.ID).Scan(&d.SolvedWithoutReopen); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT t.id,t.subject,t.status,t.created_at FROM `+linked+` ORDER BY ta.linked_at DESC, t.id DESC LIMIT 10`, a.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var b Brief
		if err = rows.Scan(&b.ID, &b.Subject, &b.Status, &b.CreatedAt); err != nil {
			return nil, err
		}
		d.Tickets = append(d.Tickets, b)
	}
	return d, rows.Err()
}

// ---- articles ----

type articleInput struct {
	Title      string   `json:"title"`
	CategoryID int64    `json:"categoryId"`
	TopicID    *int64   `json:"topicId"`
	Locale     string   `json:"locale"`
	Keywords   []string `json:"keywords"`
	Body       string   `json:"body"`
	// Note says what changed, for the history.
	Note    string `json:"note"`
	Version int    `json:"version"`
}

func (c *Ctx) validateArticle(own *int64, in *articleInput) error {
	f := c.Fields()
	in.Title, in.Note = strings.TrimSpace(in.Title), strings.TrimSpace(in.Note)
	if n := length(in.Title); n < 3 || n > 160 {
		f.Add("title", "The title must be 3 to 160 characters.", "Tittelen må være 3 til 160 tegn.")
	}
	if n := length(strings.TrimSpace(in.Body)); n < 1 || n > 50000 {
		f.Add("body", "Write 1 to 50 000 characters.", "Skriv 1 til 50 000 tegn.")
	}
	if !exists(c.DB, `SELECT COUNT(*) FROM kb_categories WHERE id=?`, in.CategoryID) {
		f.Add("categoryId", "Choose a category.", "Velg en kategori.")
	}
	if in.TopicID != nil && idText(in.TopicID) != idText(own) && !offeredTopic(c.DB, *in.TopicID) {
		f.Add("topicId", "Choose a contact reason.", "Velg en kontaktårsak.")
	}
	if in.Locale != "en" && in.Locale != "nb" {
		f.Add("locale", "Choose English or Norwegian.", "Velg engelsk eller norsk.")
	}
	if length(in.Note) > 200 {
		f.Add("note", "The note can be at most 200 characters.", "Notatet kan være høyst 200 tegn.")
	}
	words := []string{}
	for _, w := range in.Keywords {
		// The list is stored as one text with commas between the words.
		w = strings.TrimSpace(strings.ReplaceAll(w, ",", " "))
		if w != "" && !contains(words, w) {
			words = append(words, w)
		}
	}
	if len(words) > 20 || length(strings.Join(words, ", ")) > 400 {
		f.Add("keywords", "Use at most 20 keywords and 400 characters.", "Bruk høyst 20 nøkkelord og 400 tegn.")
	}
	in.Keywords = words
	return f.Err()
}

// freeSlug is the title's slug, with a number when another article has it.
func (c *Ctx) freeSlug(title string, id int64) string {
	base := slugOf(title)
	if base == "" {
		base = "article"
	}
	slug := base
	for n := 2; exists(c.DB, `SELECT COUNT(*) FROM kb_articles WHERE slug=? AND id<>?`, slug, id); n++ {
		slug = base + "-" + strconv.Itoa(n)
	}
	return slug
}

func (c *Ctx) addRevision(a int64, version int, title, body, note string) error {
	_, err := c.DB.Exec(`INSERT INTO kb_revisions(article_id,version,title,body,author_name,at,note) VALUES(?,?,?,?,?,?,?)`,
		a, version, title, body, c.User.Name, stamp(c.Now()), note)
	return err
}

func createArticle(c *Ctx) (any, error) {
	var in articleInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateArticle(nil, &in); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO kb_articles(category_id,topic_id,title,slug,body,keywords,status,locale,author_id,updated_at) VALUES(?,?,?,?,?,?,'draft',?,?,?)`,
		in.CategoryID, in.TopicID, in.Title, c.freeSlug(in.Title, 0), in.Body, strings.Join(in.Keywords, ", "), in.Locale, c.User.ID, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if in.Note == "" {
		in.Note = c.Say("First version", "Første versjon")
	}
	if err = c.addRevision(id, 1, in.Title, in.Body, in.Note); err != nil {
		return nil, err
	}
	if err = c.Audit("article.create", "article", id, in.Title, nil); err != nil {
		return nil, err
	}
	a, err := c.article(id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return c.articleDetail(a)
}

// articleConflict is the 409 when the article changed since the version the person read.
func (c *Ctx) articleConflict(a kbArticle, version int) error {
	if a.Version == version {
		return nil
	}
	return &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this article. Review the current version.", "Noen andre har endret artikkelen. Se gjennom den nåværende versjonen."),
		Fields: map[string]string{}, Current: a}
}

func updateArticle(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in articleInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	a, err := c.article(id)
	if err != nil {
		return nil, err
	}
	if !c.mayEditArticle(a) {
		if a.Status == "archived" {
			return nil, c.Fail(409, "archived", "The article is archived. Reopen it as a draft first.", "Artikkelen er arkivert. Gjenåpne den som utkast først.")
		}
		if a.AuthorID == c.User.ID {
			return nil, c.Fail(409, "notDraft", "Only a draft can be changed. Ask an editor.", "Bare et utkast kan endres. Spør en redaktør.")
		}
		return nil, c.Fail(403, "forbidden", "Only the author or an editor may change this article.", "Bare forfatteren eller en redaktør kan endre artikkelen.")
	}
	if err = c.articleConflict(a, in.Version); err != nil {
		return nil, err
	}
	if err = c.validateArticle(a.TopicID, &in); err != nil {
		return nil, err
	}
	slug := a.Slug
	if a.PublishedAt == "" && in.Title != a.Title { // a published address never changes
		slug = c.freeSlug(in.Title, id)
	}
	if _, err = c.DB.Exec(`UPDATE kb_articles SET category_id=?,topic_id=?,title=?,slug=?,body=?,keywords=?,locale=?,updated_at=?,version=version+1 WHERE id=?`,
		in.CategoryID, in.TopicID, in.Title, slug, in.Body, strings.Join(in.Keywords, ", "), in.Locale, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if in.Title != a.Title || in.Body != a.Body || in.Note != "" {
		if err = c.addRevision(id, a.Version+1, in.Title, in.Body, in.Note); err != nil {
			return nil, err
		}
	}
	var changes []klar.Change
	if in.Title != a.Title {
		changes = append(changes, klar.Change{Field: "title", From: a.Title, To: in.Title})
	}
	if err = c.Audit("article.update", "article", id, in.Title, changes); err != nil {
		return nil, err
	}
	if a, err = c.article(id); err != nil {
		return nil, err
	}
	return c.articleDetail(a)
}

type kbRevision struct {
	ID         int64  `json:"id"`
	Version    int    `json:"version"`
	Title      string `json:"title"`
	Body       string `json:"body"`
	AuthorName string `json:"authorName"`
	At         moment `json:"at"`
	Note       string `json:"note"`
}

// listRevisions is GET /api/kb/articles/{id}/revisions: the newest 100, with their text, so
// the client can compare any two.
func listRevisions(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	a, err := c.article(id)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT id,version,title,body,author_name,at,note FROM kb_revisions WHERE article_id=? ORDER BY id DESC LIMIT 100`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []kbRevision{}
	for rows.Next() {
		var r kbRevision
		if err = rows.Scan(&r.ID, &r.Version, &r.Title, &r.Body, &r.AuthorName, &r.At, &r.Note); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return map[string]any{"items": items, "title": a.Title, "version": a.Version, "canRestore": a.Status != "archived" && c.User.Can("kb.publish")}, rows.Err()
}

// restoreRevision is POST /api/kb/articles/{id}/restore: the title and text of an earlier
// revision become a new one. Nothing is removed from the history.
func restoreRevision(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		RevisionID int64 `json:"revisionId"`
		Version    int   `json:"version"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	a, err := c.article(id)
	if err != nil {
		return nil, err
	}
	if a.Status == "archived" {
		return nil, c.Fail(409, "archived", "The article is archived. Reopen it as a draft first.", "Artikkelen er arkivert. Gjenåpne den som utkast først.")
	}
	if err = c.articleConflict(a, in.Version); err != nil {
		return nil, err
	}
	var r kbRevision
	if err = c.DB.QueryRow(`SELECT version,title,body FROM kb_revisions WHERE id=? AND article_id=?`, in.RevisionID, id).Scan(&r.Version, &r.Title, &r.Body); err != nil {
		return nil, c.Invalid("revisionId", "Choose a revision of this article.", "Velg en versjon av denne artikkelen.")
	}
	if _, err = c.DB.Exec(`UPDATE kb_articles SET title=?,body=?,updated_at=?,version=version+1 WHERE id=?`, r.Title, r.Body, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	v := strconv.Itoa(r.Version)
	if err = c.addRevision(id, a.Version+1, r.Title, r.Body, c.Say("Restored version "+v, "Gjenopprettet versjon "+v)); err != nil {
		return nil, err
	}
	if err = c.Audit("article.restore", "article", id, r.Title+", version "+v, nil); err != nil {
		return nil, err
	}
	if a, err = c.article(id); err != nil {
		return nil, err
	}
	return c.articleDetail(a)
}

// ---- categories ----

type categoryInput struct {
	Name     string `json:"name"`
	NameNb   string `json:"nameNb"`
	ParentID *int64 `json:"parentId"`
	Version  int    `json:"version"`
}

// validateCategory keeps the tree at two levels, which is also why a parent can never be a
// descendant: a category that has children cannot get a parent.
func (c *Ctx) validateCategory(in *categoryInput, id int64) error {
	f := c.Fields()
	in.Name, in.NameNb = strings.TrimSpace(in.Name), strings.TrimSpace(in.NameNb)
	if n := length(in.Name); n < 1 || n > 80 {
		f.Add("name", "The name must be 1 to 80 characters.", "Navnet må være 1 til 80 tegn.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM kb_categories WHERE LOWER(name)=LOWER(?) AND COALESCE(parent_id,0)=COALESCE(?,0) AND id<>?`, in.Name, in.ParentID, id) {
		f.Add("name", "Another category here has this name.", "En annen kategori her har dette navnet.")
	}
	if n := length(in.NameNb); n < 1 || n > 80 {
		f.Add("nameNb", "The Norwegian name must be 1 to 80 characters.", "Det norske navnet må være 1 til 80 tegn.")
	}
	if in.ParentID != nil {
		switch {
		case !exists(c.DB, `SELECT COUNT(*) FROM kb_categories WHERE id=? AND parent_id IS NULL AND id<>?`, *in.ParentID, id):
			f.Add("parentId", "Choose one of the main categories.", "Velg en av hovedkategoriene.")
		case id != 0 && exists(c.DB, `SELECT COUNT(*) FROM kb_categories WHERE parent_id=?`, id):
			f.Add("parentId", "This category has categories under it and must stay a main category.", "Kategorien har kategorier under seg og må være en hovedkategori.")
		}
	}
	return f.Err()
}

func (c *Ctx) category(id int64) (kbCategory, error) {
	var k kbCategory
	err := c.DB.QueryRow(`SELECT id,parent_id,name,name_nb,position,version FROM kb_categories WHERE id=?`, id).Scan(&k.ID, &k.ParentID, &k.Name, &k.NameNb, &k.Position, &k.Version)
	return k, err
}

func createCategory(c *Ctx) (any, error) {
	var in categoryInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateCategory(&in, 0); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO kb_categories(parent_id,name,name_nb,position) VALUES(?,?,?,(SELECT COALESCE(MAX(position),0)+1 FROM kb_categories))`, in.ParentID, in.Name, in.NameNb)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("category.create", "category", id, in.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return c.category(id)
}

func updateCategory(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in categoryInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.category(id)
	if err != nil {
		return nil, c.Fail(404, "notFound", "That category does not exist.", "Kategorien finnes ikke.")
	}
	if cur.Version != in.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this category.", "Noen andre har endret kategorien."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateCategory(&in, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE kb_categories SET parent_id=?,name=?,name_nb=?,version=version+1 WHERE id=?`, in.ParentID, in.Name, in.NameNb, id); err != nil {
		return nil, err
	}
	var changes []klar.Change
	if in.Name != cur.Name {
		changes = append(changes, klar.Change{Field: "name", From: cur.Name, To: in.Name})
	}
	if err = c.Audit("category.update", "category", id, in.Name, changes); err != nil {
		return nil, err
	}
	return c.category(id)
}
