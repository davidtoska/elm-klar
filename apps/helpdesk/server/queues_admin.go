package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
	"strings"
)

// Queues and tags administration (plan S30). Everyone with ticket.read reads the lists;
// writing a queue needs queue.manage, writing a tag needs tag.manage.

// QueueInfo is a queue as the lists and the administration screen read it. The member
// ids are sent only to a person who may manage queues.
type QueueInfo struct {
	ID          int64   `json:"id"`
	Name        string  `json:"name"`
	Description string  `json:"description"`
	Open        int     `json:"open"`
	Restricted  bool    `json:"restricted"`
	Version     int     `json:"version"`
	Members     []int64 `json:"members"`
}

const queueColumns = `q.id,q.name,q.description,(SELECT COUNT(*) FROM tickets t WHERE t.queue_id=q.id AND t.status IN ('new','open','pending')),q.restricted,q.version`

func scanQueue(row interface{ Scan(...any) error }) (QueueInfo, error) {
	var q QueueInfo
	var restricted int
	err := row.Scan(&q.ID, &q.Name, &q.Description, &q.Open, &restricted, &q.Version)
	q.Restricted = restricted == 1
	q.Members = []int64{}
	return q, err
}

func (c *Ctx) membersOf(queue int64) ([]int64, error) {
	rows, err := c.DB.Query(`SELECT user_id FROM queue_members WHERE queue_id=? ORDER BY user_id`, queue)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

func listQueues(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT ` + queueColumns + ` FROM queues q WHERE ` + c.visibleQueues() + ` ORDER BY q.id`)
	if err != nil {
		return nil, err
	}
	items := []QueueInfo{}
	for rows.Next() {
		q, err := scanQueue(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		items = append(items, q)
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	if c.User.Can("queue.manage") {
		for i := range items {
			if items[i].Members, err = c.membersOf(items[i].ID); err != nil {
				return nil, err
			}
		}
	}
	return map[string]any{"items": items}, nil
}

// loadQueue reads one queue for a write, with its members.
func (c *Ctx) loadQueue(id int64) (QueueInfo, error) {
	q, err := scanQueue(c.DB.QueryRow(`SELECT `+queueColumns+` FROM queues q WHERE q.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return q, c.Fail(404, "notFound", "That queue does not exist.", "Køen finnes ikke.")
	}
	if err != nil {
		return q, err
	}
	q.Members, err = c.membersOf(id)
	return q, err
}

func (c *Ctx) queueConflict(cur QueueInfo) error {
	return &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this queue. Review the current version.", "Noen andre har endret køen. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
}

type queueInput struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Restricted  bool   `json:"restricted"`
	Version     int    `json:"version"`
}

// checkQueue trims the input and says what is wrong with it; except is the queue being
// changed (0 for a new one).
func (c *Ctx) checkQueue(in *queueInput, except int64) error {
	f := c.Fields()
	in.Name, in.Description = strings.TrimSpace(in.Name), strings.TrimSpace(in.Description)
	if n := length(in.Name); n < 2 || n > 60 {
		f.Add("name", "The name must be 2 to 60 characters.", "Navnet må være 2 til 60 tegn.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM queues WHERE name=? AND id<>?`, in.Name, except) {
		f.Add("name", "A queue with this name exists.", "Det finnes en kø med dette navnet.")
	}
	if length(in.Description) > 200 {
		f.Add("description", "Use at most 200 characters.", "Bruk høyst 200 tegn.")
	}
	return f.Err()
}

// createQueue is POST /queues: a queue without members, which PUT /queues/{id}/members sets.
func createQueue(c *Ctx) (any, error) {
	var in queueInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.checkQueue(&in, 0); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO queues(name,description,restricted) VALUES(?,?,?)`, in.Name, in.Description, boolInt(in.Restricted))
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("queue.create", "queue", id, in.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return c.loadQueue(id)
}

// updateQueue is PUT /queues/{id}: name, description and the restricted switch.
func updateQueue(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in queueInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.loadQueue(id)
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, c.queueConflict(cur)
	}
	if err = c.checkQueue(&in, id); err != nil {
		return nil, err
	}
	restricted := boolInt(in.Restricted)
	if _, err = c.DB.Exec(`UPDATE queues SET name=?,description=?,restricted=?,version=version+1 WHERE id=?`, in.Name, in.Description, restricted, id); err != nil {
		return nil, err
	}
	if in.Restricted && !cur.Restricted {
		if err = returnFromQueue(c, id); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("queue.update", "queue", id, in.Name, changesOf([][3]string{{"name", cur.Name, in.Name}, {"description", cur.Description, in.Description},
		{"restricted", boolText(cur.Restricted), boolText(in.Restricted)}})); err != nil {
		return nil, err
	}
	return c.loadQueue(id)
}

type membersInput struct {
	UserIDs []int64 `json:"userIds"`
	Version int     `json:"version"`
}

// setQueueMembers is PUT /queues/{id}/members: the whole member list, replaced.
func setQueueMembers(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in membersInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.loadQueue(id)
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, c.queueConflict(cur)
	}
	f := c.Fields()
	seen := map[int64]bool{}
	for _, u := range in.UserIDs {
		// A deactivated member stays one, for the day the account is opened again; the form does
		// not show them, so they cannot be what stops it from being saved.
		if !exists(c.DB, `SELECT COUNT(*) FROM users u WHERE u.id=? AND (u.active=1 OR EXISTS(SELECT 1 FROM queue_members m WHERE m.queue_id=? AND m.user_id=u.id))`, u, id) {
			f.Add("userIds", "One of the people does not exist or is deactivated.", "Én av personene finnes ikke eller er deaktivert.")
			break
		}
		seen[u] = true
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM queue_members WHERE queue_id=?`, id); err != nil {
		return nil, err
	}
	for u := range seen {
		if _, err = c.DB.Exec(`INSERT INTO queue_members(queue_id,user_id) VALUES(?,?)`, id, u); err != nil {
			return nil, err
		}
	}
	if err = returnFromQueue(c, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE queues SET version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	next, err := c.loadQueue(id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("queue.members", "queue", id, cur.Name, changesOf([][3]string{{"membersAdded", "", idsText(without(next.Members, cur.Members))},
		{"membersRemoved", idsText(without(cur.Members, next.Members)), ""}})); err != nil {
		return nil, err
	}
	return next, nil
}

// ---- tags ----

// TagInfo is a tag with how many tickets carry it.
type TagInfo struct {
	TagRef
	Archived bool `json:"archived"`
	Uses     int  `json:"uses"`
	Version  int  `json:"version"`
}

const tagColumns = `g.id,g.name,g.color,g.archived,g.version,(SELECT COUNT(*) FROM ticket_tags tt WHERE tt.tag_id=g.id)`

func scanTag(row interface{ Scan(...any) error }) (TagInfo, error) {
	var g TagInfo
	var archived int
	err := row.Scan(&g.ID, &g.Name, &g.Color, &archived, &g.Version, &g.Uses)
	g.Archived = archived == 1
	return g, err
}

// listTags offers the tags that are in use for new work. `all=1` (tag.manage) adds the
// archived ones, for the administration screen.
func listTags(c *Ctx) (any, error) {
	where := ` WHERE g.archived=0`
	if c.Param("all") == "1" && c.User.Can("tag.manage") {
		where = ``
	}
	rows, err := c.DB.Query(`SELECT ` + tagColumns + ` FROM tags g` + where + ` ORDER BY g.name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []TagInfo{}
	for rows.Next() {
		g, err := scanTag(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, g)
	}
	return map[string]any{"items": items}, rows.Err()
}

var tagTones = []string{"neutral", "info", "success", "warning", "danger"}

// checkTag validates a name and a colour; except is the tag being renamed (0 for a new one).
func (c *Ctx) checkTag(f *klar.Fields, name, color string, except int64) {
	if n := length(name); n < 2 || n > 30 || strings.ContainsAny(name, " ,") {
		f.Add("name", "Use 2 to 30 characters, no spaces or commas.", "Bruk 2 til 30 tegn, uten mellomrom og komma.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM tags WHERE name=? AND id<>?`, name, except) {
		f.Add("name", "This tag already exists.", "Dette merket finnes allerede.")
	}
	if !contains(tagTones, color) {
		f.Add("color", "Choose neutral, info, success, warning or danger.", "Velg neutral, info, success, warning eller danger.")
	}
}

func createTag(c *Ctx) (any, error) {
	var in TagRef
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Name = strings.ToLower(strings.TrimSpace(in.Name))
	if in.Color == "" {
		in.Color = "neutral"
	}
	f := c.Fields()
	c.checkTag(f, in.Name, in.Color, 0)
	if err := f.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO tags(name,color) VALUES(?,?)`, in.Name, in.Color)
	if err != nil {
		return nil, err
	}
	in.ID, _ = res.LastInsertId()
	if err = c.Audit("tag.create", "tag", in.ID, in.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return scanTag(c.DB.QueryRow(`SELECT `+tagColumns+` FROM tags g WHERE g.id=?`, in.ID))
}

type tagInput struct {
	Name     string `json:"name"`
	Color    string `json:"color"`
	Archived bool   `json:"archived"`
	Version  int    `json:"version"`
}

// updateTag is PUT /tags/{id}: rename, colour, archive or restore.
func updateTag(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in tagInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := scanTag(c.DB.QueryRow(`SELECT `+tagColumns+` FROM tags g WHERE g.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That tag does not exist.", "Merket finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this tag. Review the current version.", "Noen andre har endret merket. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	in.Name = strings.ToLower(strings.TrimSpace(in.Name))
	f := c.Fields()
	c.checkTag(f, in.Name, in.Color, id)
	if err = f.Err(); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE tags SET name=?,color=?,archived=?,version=version+1 WHERE id=?`, in.Name, in.Color, boolInt(in.Archived), id); err != nil {
		return nil, err
	}
	action := "tag.update"
	switch {
	case in.Archived && !cur.Archived:
		action = "tag.archive"
	case !in.Archived && cur.Archived:
		action = "tag.restore"
	}
	if err = c.Audit(action, "tag", id, in.Name, changesOf([][3]string{{"name", cur.Name, in.Name}, {"color", cur.Color, in.Color}})); err != nil {
		return nil, err
	}
	return scanTag(c.DB.QueryRow(`SELECT `+tagColumns+` FROM tags g WHERE g.id=?`, id))
}
