package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Contact reasons in the application (plan slice X6). A reason belongs to a product area. The
// words and the queue of a reason are what the simulated assistant (assist.go) reads, so a
// desk without demo data teaches it here. Nothing is deleted: an archived reason, or one in
// an archived area, is no longer offered, and the tickets that have it keep it.

const topicColumns = `t.id,t.parent_id,t.name,t.name_nb,t.queue_id,t.position,t.archived,t.archived=0 AND COALESCE(a.archived,0)=0,t.words,t.code,t.version`
const topicFrom = ` FROM topics t LEFT JOIN topics a ON a.id=t.parent_id`

// vocabulary is the seeded reason behind a row, by its code; nil for a reason made here.
func vocabulary(code string) *topicDef {
	for i := range topicDefs {
		if topicDefs[i].Name == code {
			return &topicDefs[i]
		}
	}
	return nil
}

func scanTopic(row interface{ Scan(...any) error }, more ...any) (topicRow, error) {
	var t topicRow
	var words sql.NullString
	err := row.Scan(append([]any{&t.ID, &t.ParentID, &t.Name, &t.NameNb, &t.QueueID, &t.Position, &t.Archived, &t.Offered, &words, &t.code, &t.Version}, more...)...)
	t.Words = []string{}
	if words.Valid {
		if words.String != "" {
			t.Words = strings.Split(words.String, "\n")
		}
	} else if def := vocabulary(t.code); def != nil {
		for _, w := range append(append([]string{}, def.Keywords...), def.KeywordsNb...) {
			if !contains(t.Words, w) {
				t.Words = append(t.Words, w)
			}
		}
	}
	return t, err
}

// topicRows reads the areas in order, each followed by its reasons.
func topicRows(db DB, uses bool) ([]topicRow, error) {
	columns := topicColumns
	if uses {
		columns += `,(SELECT COUNT(*) FROM tickets tk WHERE tk.topic_id=t.id)`
	}
	rows, err := db.Query(`SELECT ` + columns + topicFrom + ` ORDER BY COALESCE(a.position,t.position), COALESCE(t.parent_id,t.id), t.parent_id IS NOT NULL, t.position, t.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []topicRow{}
	for rows.Next() {
		var n int
		var more []any
		if uses {
			more = []any{&n}
		}
		t, err := scanTopic(rows, more...)
		if err != nil {
			return nil, err
		}
		if uses {
			t.Uses = &n
		}
		items = append(items, t)
	}
	return items, rows.Err()
}

// listTopics answers GET /api/topics. Every reason is in it, since lists and filters name the
// archived ones too; `offered` says which may be chosen. `all=1` (tag.manage) adds how many
// tickets have each, for the administration screen.
func listTopics(c *Ctx) (any, error) {
	items, err := topicRows(c.DB, c.Param("all") == "1" && c.User.Can("tag.manage"))
	return map[string]any{"items": items}, err
}

func (c *Ctx) topicWithUses(id int64) (topicRow, error) {
	var n int
	t, err := scanTopic(c.DB.QueryRow(`SELECT `+topicColumns+`,(SELECT COUNT(*) FROM tickets tk WHERE tk.topic_id=t.id)`+topicFrom+` WHERE t.id=?`, id), &n)
	t.Uses = &n
	return t, err
}

type topicInput struct {
	ParentID *int64   `json:"parentId"` // nil for a product area
	Name     string   `json:"name"`
	NameNb   string   `json:"nameNb"`
	QueueID  *int64   `json:"queueId"`
	Words    []string `json:"words"`
	Archived bool     `json:"archived"`
	Version  int      `json:"version"`
}

// checkTopic validates and tidies the input; cur is the row being changed (zero for a new one).
func (c *Ctx) checkTopic(in *topicInput, cur topicRow) error {
	f := c.Fields()
	in.Name, in.NameNb = strings.TrimSpace(in.Name), strings.TrimSpace(in.NameNb)
	for _, field := range []struct{ key, column, value string }{{"name", "name", in.Name}, {"nameNb", "name_nb", in.NameNb}} {
		if n := length(field.value); n < 2 || n > 60 {
			f.Add(field.key, "Use 2 to 60 characters.", "Bruk 2 til 60 tegn.")
		} else if exists(c.DB, `SELECT COUNT(*) FROM topics WHERE lower(`+field.column+`)=lower(?) AND parent_id IS ? AND id<>?`, field.value, in.ParentID, cur.ID) {
			f.Add(field.key, "This name is already in use here.", "Navnet er allerede i bruk her.")
		}
	}
	if cur.ID != 0 && (cur.ParentID == nil) != (in.ParentID == nil) {
		f.Add("parentId", "A product area cannot become a contact reason, nor the other way around.", "Et produktområde kan ikke bli en kontaktårsak, og heller ikke omvendt.")
	} else if in.ParentID != nil && idText(in.ParentID) != idText(cur.ParentID) && !exists(c.DB, `SELECT COUNT(*) FROM topics WHERE id=? AND parent_id IS NULL AND archived=0`, *in.ParentID) {
		f.Add("parentId", "Choose a product area.", "Velg et produktområde.")
	}
	if in.ParentID == nil {
		in.QueueID, in.Words = nil, nil
	}
	if in.QueueID != nil && idText(in.QueueID) != idText(cur.QueueID) && (!exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=?`, *in.QueueID) || !c.queueVisible(*in.QueueID)) {
		f.Add("queueId", "Choose a queue.", "Velg en kø.")
	}
	words, tooShort := []string{}, false
	for _, w := range in.Words {
		w = strings.ToLower(strings.Join(strings.Fields(w), " "))
		if n := length(w); n < 3 || n > 40 {
			tooShort = true
		} else if !contains(words, w) {
			words = append(words, w)
		}
	}
	if tooShort || len(words) > 30 {
		f.Add("words", "Use at most 30 words of 3 to 40 characters.", "Bruk høyst 30 ord på 3 til 40 tegn.")
	}
	in.Words = words
	return f.Err()
}

func createTopic(c *Ctx) (any, error) {
	var in topicInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.checkTopic(&in, topicRow{}); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO topics(parent_id,name,name_nb,queue_id,words,position) VALUES(?,?,?,?,?,(SELECT COALESCE(MAX(position),0)+1 FROM topics WHERE parent_id IS ?))`,
		in.ParentID, in.Name, in.NameNb, in.QueueID, strings.Join(in.Words, "\n"), in.ParentID)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("topic.create", "topic", id, in.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return c.topicWithUses(id)
}

// updateTopic is PUT /topics/{id}: the names, the area, the queue, the words, archive or
// restore. The last reason on offer stays, since a ticket needs one to be solved.
func updateTopic(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in topicInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.topicWithUses(id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That contact reason does not exist.", "Kontaktårsaken finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this. Review the current version.", "Noen andre har endret dette. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.checkTopic(&in, cur); err != nil {
		return nil, err
	}
	if in.Archived && !cur.Archived && !exists(c.DB, `SELECT COUNT(*) FROM topics t JOIN topics a ON a.id=t.parent_id WHERE t.archived=0 AND a.archived=0 AND t.id<>? AND a.id<>?`, id, id) {
		return nil, c.Invalid("archived", "At least one contact reason must be on offer: a ticket needs one to be solved.", "Minst én kontaktårsak må kunne velges: en sak trenger en for å bli løst.")
	}
	if _, err = c.DB.Exec(`UPDATE topics SET parent_id=?,name=?,name_nb=?,queue_id=?,words=?,archived=?,version=version+1 WHERE id=?`,
		in.ParentID, in.Name, in.NameNb, in.QueueID, strings.Join(in.Words, "\n"), boolInt(in.Archived), id); err != nil {
		return nil, err
	}
	action := "topic.update"
	switch {
	case in.Archived && !cur.Archived:
		action = "topic.archive"
	case !in.Archived && cur.Archived:
		action = "topic.restore"
	}
	if err = c.Audit(action, "topic", id, in.Name, changesOf([][3]string{{"name", cur.Name, in.Name}, {"nameNb", cur.NameNb, in.NameNb},
		{"parentId", idText(cur.ParentID), idText(in.ParentID)}, {"queueId", idText(cur.QueueID), idText(in.QueueID)},
		{"words", strings.Join(cur.Words, ", "), strings.Join(in.Words, ", ")}})); err != nil {
		return nil, err
	}
	return c.topicWithUses(id)
}

// offeredTopic says whether a person may choose this contact reason now: a reason (not an
// area) that is not archived, in an area that is not archived.
func offeredTopic(db DB, id int64) bool {
	return exists(db, `SELECT COUNT(*) FROM topics t JOIN topics a ON a.id=t.parent_id WHERE t.id=? AND t.archived=0 AND a.archived=0`, id)
}

// topicValue is a contact reason as the assistant writes it in a proposal.
func topicValue(id int64) string { return strconv.FormatInt(id, 10) }
