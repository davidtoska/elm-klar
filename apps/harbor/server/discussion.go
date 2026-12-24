package main

import (
	"database/sql"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The discussion of an order or a quotation (H26): internal notes, which an external contact never
// receives, and comments shared with the customer. A comment does not change the record, so it
// has no revision; the audit log says that one was written and not what it says.

// discussed are the kinds with a discussion.
var discussed = []string{"orders", "quotations"}

const maxComment = 4000

type commentRow struct {
	ID         int64  `json:"id"`
	Visibility string `json:"visibility"` // internal or shared
	Parent     int64  `json:"parent"`     // 0 for a comment that answers none
	Author     string `json:"author"`
	AuthorName string `json:"authorName"`
	Body       string `json:"body"`
	At         string `json:"at"`
}

func external(a Actor) bool { return a.Role == "customer" || a.Role == "supplier" }

// discussedRecord is the record of the path, for a person who may read it.
func discussedRecord(db DB, a Actor, kind, id string) (Record, error) {
	r, e := authorized(db, a, id)
	if e != nil {
		return r, e
	}
	if r.Kind != kind || !contains(discussed, kind) {
		return r, fail(404, "notFound", say("This record has no discussion.", "Denne posten har ingen diskusjon."))
	}
	return r, nil
}

// comments answers GET P/{kind}/{id}/comments, oldest first.
func (c *Ctx) comments() (any, error) {
	r, e := discussedRecord(c.db, c.a, c.params["kind"], c.params["id"])
	if e != nil {
		return nil, e
	}
	items, e := commentsOf(c.db, c.a, r)
	if e != nil {
		return nil, e
	}
	customer := ""
	if r.Customer != "" {
		if e = c.db.QueryRow(`SELECT title FROM records WHERE org=? AND id=?`, r.Org, r.Customer).Scan(&customer); e != nil {
			return nil, e
		}
	}
	return Object{"items": items, "customer": customer}, nil
}

func commentsOf(db DB, a Actor, r Record) ([]any, error) {
	where := ""
	if external(a) {
		where = " AND visibility='shared'"
	}
	rows, e := db.Query(`SELECT id,visibility,parent,author,author_name,body,at FROM comments WHERE org=? AND record=?`+where+` ORDER BY id`, r.Org, r.ID)
	if e != nil {
		return nil, e
	}
	return scanAll(rows, func(rows *sql.Rows) (any, error) {
		var x commentRow
		e := rows.Scan(&x.ID, &x.Visibility, &x.Parent, &x.Author, &x.AuthorName, &x.Body, &x.At)
		return x, e
	})
}

type newComment struct {
	ID         string `json:"id"`
	Visibility string `json:"visibility"`
	Parent     int64  `json:"parent"`
	Body       string `json:"body"`
}

// postComment answers POST P/{kind}/{id}/comments. The route holds the permission comments.write.
func (s *Store) postComment(c *klar.Ctx[*Member]) (any, error) {
	var in newComment
	if e := c.Decode(&in); e != nil {
		return nil, e
	}
	if len(in.ID) < 8 || in.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", say("The command id must be the request's Idempotency-Key.", "Kommandoens id må være lik forespørselens Idempotency-Key."))
	}
	return addComment(c.DB, c.User.Actor, c.R.PathValue("kind"), c.R.PathValue("id"), in)
}

func addComment(db DB, a Actor, kind, id string, in newComment) (any, error) {
	if !can(a, "comments.write") {
		return nil, fail(403, "forbidden", say("Your role does not hold the permission comments.write.", "Rollen din har ikke rettigheten comments.write."))
	}
	if p := readPermission(kind); p != "" && !can(a, p) {
		return nil, fail(403, "forbidden", say("Your role does not hold the permission ", "Rollen din har ikke rettigheten ")+p+".")
	}
	r, e := discussedRecord(db, a, kind, id)
	if e != nil {
		return nil, e
	}
	if in.Visibility != "internal" && in.Visibility != "shared" {
		return nil, invalid("visibility", say("A comment is internal or shared.", "En kommentar er intern eller delt."))
	}
	if external(a) && in.Visibility != "shared" {
		return nil, fail(403, "forbidden", say("An external contact writes shared comments only.", "En ekstern kontakt skriver bare delte kommentarer."))
	}
	if strings.TrimSpace(in.Body) == "" {
		return nil, invalid("body", say("Write a comment.", "Skriv en kommentar."))
	}
	if len([]rune(in.Body)) > maxComment {
		return nil, invalid("body", say("Use at most ", "Bruk høyst ")+strconv.Itoa(maxComment)+say(" characters.", " tegn."))
	}
	if in.Parent != 0 {
		// The answer stays in the thread of what it answers: a reply never makes a note public.
		var visibility string
		e = db.QueryRow(`SELECT visibility FROM comments WHERE org=? AND record=? AND id=?`, r.Org, r.ID, in.Parent).Scan(&visibility)
		if e != nil && e != sql.ErrNoRows {
			return nil, e
		}
		if visibility != in.Visibility {
			return nil, invalid("parent", say("The comment you answer is not in this discussion.", "Kommentaren du svarer på, er ikke i denne diskusjonen."))
		}
	}
	x := commentRow{Visibility: in.Visibility, Parent: in.Parent, Author: a.ID, AuthorName: a.Name, Body: in.Body, At: now()}
	result, e := db.Exec(`INSERT INTO comments(org,record,visibility,parent,author,author_name,body,at) VALUES(?,?,?,?,?,?,?,?)`, r.Org, r.ID, x.Visibility, x.Parent, x.Author, x.AuthorName, x.Body, x.At)
	if e != nil {
		return nil, e
	}
	if x.ID, e = result.LastInsertId(); e != nil {
		return nil, e
	}
	if e = appendAudit(db, a, in.ID, "comment-"+in.Visibility, r, a.Name+": "+in.Visibility+" comment"); e != nil {
		return nil, e
	}
	if in.Visibility == "shared" && ownerOf(db, r) != a.ID {
		number := firstNonEmpty(str(r.Data, "number"), r.Title)
		if e = notifyOwner(db, in.ID, r, text(a.Name+" wrote in "+number, a.Name+" skrev i "+number)); e != nil {
			return nil, e
		}
	}
	return x, nil
}

// discussions writes the comments of the open orders, two to six on each, and the talk about the
// flagship quotation. The choice follows the position and not the random numbers, so the rest
// of the seed is as it was.
func (g *gen) discussions() {
	type line struct{ visibility, author, body string }
	talk := []line{
		{"internal", "morgan", "Customer called. They can take a partial delivery if the chairs come first."},
		{"internal", "alex", "I hold a slot with the installers until Thursday."},
		{"shared", "morgan", "We have reserved what is in stock. The rest follows as soon as it is received."},
		{"shared", "customer", "Thank you. Please call our reception before the truck arrives."},
		{"internal", "sam", "Two pallets are ready in the outbound area."},
		{"internal", "lin", "The supplier has confirmed the date in writing."},
	}
	rows, e := g.tx.Query(`SELECT id,substr(coalesce(json_extract(data,'$.placedAt'),date),1,10) FROM records WHERE org=? AND kind='orders' AND status IN (`+openOrderStates+`) ORDER BY id`, g.org)
	if e != nil {
		g.fail(e)
		return
	}
	type target struct{ id, day string }
	var orders []target
	for rows.Next() {
		var t target
		if e = rows.Scan(&t.id, &t.day); e != nil {
			break
		}
		orders = append(orders, t)
	}
	rows.Close()
	g.fail(e)
	last := g.wd(-1)
	write := func(record, day string, hour int, l line) {
		if day == "" || day > last {
			day = last
		}
		name := seedPersonaNames[l.author]
		author := l.author
		if l.author == "customer" {
			author, name = "riley", seedPersonaNames["riley"]
		}
		g.exec(`INSERT INTO comments(org,record,visibility,parent,author,author_name,body,at) VALUES(?,?,?,0,?,?,?,?)`, g.org, record, l.visibility, author, name, l.body, g.at(day, hour, 0))
	}
	beacon := g.id("customer-beacon")
	for i, o := range orders {
		var customer string
		g.fail(g.tx.QueryRow(`SELECT customer FROM records WHERE id=?`, o.id).Scan(&customer))
		for k := 0; k < 2+i%5; k++ {
			l := talk[(i+k)%len(talk)]
			if l.author == "customer" && customer != beacon {
				l.author, l.body = "morgan", "Your contact asked us to call the reception before the truck arrives. We will."
			}
			write(o.id, o.day, 8+k, l)
		}
	}
}
