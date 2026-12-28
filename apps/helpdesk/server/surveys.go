package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/base64"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
)

// The customer's survey page (X2). A solved ticket can have one link; whoever holds it may
// rate that ticket once, without signing in. The desk sends no mail, so an agent copies the
// link into the reply. The token is 128 random bits and opens nothing but the survey.

const (
	// surveyLife is how long after the ticket was first solved a rating is taken.
	surveyLife = 30 * 24 * time.Hour
	// maxSurveyComment is the longest comment, as in the demo's ratings.
	maxSurveyComment = 1000
)

// Survey is what the public page shows: no message, no name of a colleague, no other ticket.
type Survey struct {
	TicketID int64  `json:"ticketId"`
	Subject  string `json:"subject"`
	Name     string `json:"name"`
	Language string `json:"language"`
	// State is open (may be rated), rated, expired or reopened (the desk works on it again).
	State   string `json:"state"`
	Score   *int   `json:"score"`
	Comment string `json:"comment"`
}

func surveyState(status string, merged bool, score sql.NullInt64, requested string, now time.Time) string {
	switch {
	case score.Valid:
		return "rated"
	case merged || status != "solved" && status != "closed":
		return "reopened"
	case requested != "" && !now.Before(fromMillis(millis(requested)).Add(surveyLife)):
		return "expired"
	}
	return "open"
}

func (c *Ctx) survey(token string) (Survey, error) {
	var s Survey
	var status, requested, name string
	var score sql.NullInt64
	var merged bool
	err := c.DB.QueryRow(`SELECT t.id,t.subject,t.status,t.csat,t.csat_comment,t.csat_requested_at,t.merged_into_id IS NOT NULL,cu.name,cu.language
	  FROM surveys s JOIN tickets t ON t.id=s.ticket_id JOIN customers cu ON cu.id=t.customer_id WHERE s.token=?`, token).
		Scan(&s.TicketID, &s.Subject, &status, &score, &s.Comment, &requested, &merged, &name, &s.Language)
	if errors.Is(err, sql.ErrNoRows) {
		return s, c.Fail(404, "notFound", "This survey link does not exist.", "Denne lenken finnes ikke.")
	}
	if err != nil {
		return s, err
	}
	s.Name, _, _ = strings.Cut(name, " ")
	s.State = surveyState(status, merged, score, requested, c.Now())
	if score.Valid {
		n := int(score.Int64)
		s.Score = &n
	}
	return s, nil
}

// showSurvey is GET /surveys/{token}, open to anyone who has the link.
func showSurvey(c *Ctx) (any, error) { return c.survey(c.R.PathValue("token")) }

// answerSurvey is POST /surveys/{token}: one rating, 1 to 5, with an optional comment.
func answerSurvey(c *Ctx) (any, error) {
	s, err := c.survey(c.R.PathValue("token"))
	if err != nil {
		return nil, err
	}
	var in struct {
		Score   int    `json:"score"`
		Comment string `json:"comment"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	in.Comment = strings.TrimSpace(in.Comment)
	f := c.Fields()
	if in.Score < 1 || in.Score > 5 {
		f.Add("score", "Choose 1 to 5.", "Velg 1 til 5.")
	}
	if length(in.Comment) > maxSurveyComment {
		f.Add("comment", "Write at most 1 000 characters.", "Skriv høyst 1 000 tegn.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	switch s.State {
	case "rated":
		return nil, c.Fail(409, "alreadyRated", "This ticket has already been rated.", "Saken er allerede vurdert.")
	case "expired":
		return nil, c.Fail(409, "surveyExpired", "It is too late to rate this ticket.", "Det er for sent å vurdere saken.")
	case "reopened":
		return nil, c.Fail(409, "notSolved", "Only a solved ticket can be rated.", "Bare en løst sak kan vurderes.")
	}
	if err = recordRating(c.DB, c.Now(), s.TicketID, in.Score, in.Comment); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.rated", "ticket", s.TicketID, fmt.Sprintf("Rating %d of 5", in.Score), nil); err != nil {
		return nil, err
	}
	return c.survey(c.R.PathValue("token"))
}

// surveyLink is POST /tickets/{id}/survey: the link of a solved, unrated ticket, made the
// first time and the same one after that.
func surveyLink(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	var requested string
	var merged bool
	if err = c.DB.QueryRow(`SELECT csat_requested_at,merged_into_id IS NOT NULL FROM tickets WHERE id=?`, id).Scan(&requested, &merged); err != nil {
		return nil, err
	}
	score := sql.NullInt64{Valid: t.Csat != nil}
	switch surveyState(t.Status, merged, score, requested, c.Now()) {
	case "rated":
		return nil, c.Fail(409, "alreadyRated", "This ticket has already been rated.", "Saken er allerede vurdert.")
	case "expired":
		return nil, c.Fail(409, "surveyExpired", "It is too late to rate this ticket.", "Det er for sent å vurdere saken.")
	case "reopened":
		return nil, c.Fail(409, "notSolved", "Only a solved ticket can be rated.", "Bare en løst sak kan vurderes.")
	}
	c.NoReplay() // whoever has the link can rate, so it is kept in surveys and nowhere else
	raw := make([]byte, 16)
	if _, err = rand.Read(raw); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT OR IGNORE INTO surveys(ticket_id,token,created_by,created_at) VALUES(?,?,?,?)`,
		id, base64.RawURLEncoding.EncodeToString(raw), c.User.ID, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	var token string
	if err = c.DB.QueryRow(`SELECT token FROM surveys WHERE ticket_id=?`, id).Scan(&token); err != nil {
		return nil, err
	}
	// A change comes from the page's own origin (klar-go checks it), so that is where the
	// customer opens the link; a client without one gets the path.
	link := map[string]any{"url": c.siteURL() + "/survey/" + token}
	if n, _ := res.RowsAffected(); n == 0 {
		return c.asItIs(link, nil)
	}
	c.Status = http.StatusCreated
	// The token stays out of the audit trail: whoever reads the trail could rate with it.
	if err = c.Audit("ticket.surveyLink", "ticket", id, "Survey link", nil); err != nil {
		return nil, err
	}
	return link, nil
}
