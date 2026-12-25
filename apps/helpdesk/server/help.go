package main

import (
	"database/sql"
	"errors"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

// The customer's page of a published article. A reply that names an article carries an
// address the customer can open without signing in: /help/<token>, 128 random bits that open
// this one article and only while it is published. The page behind /kb/<id> is the desk's own.

// siteURL is where the reader has the desk open: the origin of a change, or of the page a
// read came from (klar-go's referrer policy is same-origin). Without either it is empty, and
// the address is a path.
func (c *Ctx) siteURL() string {
	if origin := c.R.Header.Get("Origin"); origin != "" {
		return origin // klar-go has checked it against the request's host
	}
	if u, err := url.Parse(c.R.Referer()); err == nil && u.Host != "" && u.Host == c.R.Host {
		return u.Scheme + "://" + u.Host
	}
	return ""
}

func (c *Ctx) helpURL(token string) string { return c.siteURL() + "/help/" + token }

// HelpArticle is what the public page shows: the text and its language, and nothing about
// the desk.
type HelpArticle struct {
	Title     string `json:"title"`
	Body      string `json:"body"`
	Locale    string `json:"locale"`
	UpdatedAt moment `json:"updatedAt"`
}

// deskLink is a Markdown link to an article of the desk.
var deskLink = regexp.MustCompile(`\[([^\]]*)\]\((?:https?://[^/)\s]+)?/kb/(\d+)\)`)

// showHelp is GET /help/{token}, open to anyone who has the address. A link in the text to
// another article leads to that article's own public page; to one that is not published it
// becomes plain text.
func showHelp(c *Ctx) (any, error) {
	var a HelpArticle
	err := c.DB.QueryRow(`SELECT title,body,locale,updated_at FROM kb_articles WHERE share_token=? AND status='published'`, c.R.PathValue("token")).
		Scan(&a.Title, &a.Body, &a.Locale, &a.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "This article does not exist or is no longer published.", "Artikkelen finnes ikke eller er ikke lenger publisert.")
	}
	if err != nil {
		return nil, err
	}
	a.Body = deskLink.ReplaceAllStringFunc(a.Body, func(link string) string {
		part := deskLink.FindStringSubmatch(link)
		var token string
		if c.DB.QueryRow(`SELECT share_token FROM kb_articles WHERE id=? AND status='published'`, part[2]).Scan(&token) != nil {
			return part[1]
		}
		return "[" + part[1] + "](/help/" + token + ")"
	})
	return a, nil
}

var helpLink = regexp.MustCompile(`/help/([0-9a-f]{32})`)

// helpArticles are the articles a text links by their public addresses, each once. An
// address that opens nothing is a mistake the customer would meet, so it is refused.
func (c *Ctx) helpArticles(text string) ([]int64, error) {
	var ids []int64
	seen := map[string]bool{}
	for _, m := range helpLink.FindAllStringSubmatch(text, -1) {
		if seen[m[1]] {
			continue
		}
		seen[m[1]] = true
		var id int64
		err := c.DB.QueryRow(`SELECT id FROM kb_articles WHERE share_token=? AND status='published'`, m[1]).Scan(&id)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.Invalid("articleIds", "A link in the reply opens no published article. Remove it.", "En lenke i svaret åpner ingen publisert artikkel. Fjern den.")
		}
		if err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, nil
}

// excerpt is the start of a text on one line, at most limit characters, cut between two
// words with an ellipsis when there is more.
func excerpt(text string, limit int) string {
	s := strings.Join(strings.Fields(text), " ")
	r := []rune(s)
	if len(r) <= limit {
		return s
	}
	cut := string(r[:limit])
	if i := strings.LastIndex(cut, " "); i > 0 {
		cut = cut[:i]
	}
	return strings.TrimRight(cut, " ,;:.-") + "…"
}

// excerptSQL reads enough of a column for excerpt to see that there is more.
func excerptSQL(column string, limit int) string {
	return "substr(" + column + ",1," + strconv.Itoa(2*limit) + ")"
}
