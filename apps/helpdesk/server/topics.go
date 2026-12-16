package main

// The contact reasons of Tindra AS (plan section 3, "Content"): six product areas with four
// reasons each. The seed, the keyword rules of the seeded automations and the simulated
// assistant read this one list. The text of each area lives in topics_<area>.go.

// topicArea is a product area, the parent of four contact reasons.
type topicArea struct{ name, nameNb string }

var topicAreas = []topicArea{
	{"Invoices and payments", "Fakturaer og betaling"},
	{"Subscriptions", "Abonnement"},
	{"Accounts and access", "Kontoer og tilgang"},
	{"API and webhooks", "API og webhooks"},
	{"Exports and reports", "Eksport og rapporter"},
	{"Mobile app", "Mobilappen"},
}

// topicDef is one contact reason. Queue is a queue id (1 Billing, 2 Technical, 3 Onboarding,
// 4 Accounts and access, 5 Integrations, 6 Security and privacy); Tags are tag ids. Text
// carries slots ({inv}, {amt}, {plan}, {err}, {month}) that seed_content.go fills in.
type topicDef struct {
	Area          int // index into topicAreas
	Name, NameNb  string
	Queue         int
	Priority      string
	Keywords      []string
	KeywordsNb    []string
	Tags          []int
	Subjects      []string // eight or more patterns, each with a slot
	Openings      []string // what the customer first writes, English
	OpeningsNb    []string // the same for a Norwegian customer
	Resolutions   []string // the agent's closing line, English
	ResolutionsNb []string
	Type          string // the usual ticket type
}

// topicDefs is the whole list in database order (reason i has id topicID(i)).
var topicDefs = joinTopics(topicsInvoices, topicsSubscriptions, topicsAccess, topicsAPI, topicsExports, topicsMobile)

func joinTopics(areas ...[]topicDef) []topicDef {
	var all []topicDef
	for _, a := range areas {
		all = append(all, a...)
	}
	return all
}

// topicRow is what GET /topics returns for one entry of the two-level list.
type topicRow struct {
	ID       int64  `json:"id"`
	ParentID *int64 `json:"parentId"`
	Name     string `json:"name"`
	NameNb   string `json:"nameNb"`
	QueueID  *int64 `json:"queueId"`
	Position int    `json:"position"`
}

// seedTopics writes the six areas (ids 1-6) and the 24 reasons (ids 7-30).
func seedTopics(db DB) error {
	for i, a := range topicAreas {
		if _, err := db.Exec(`INSERT INTO topics(id,parent_id,name,name_nb,queue_id,position) VALUES(?,NULL,?,?,NULL,?)`, i+1, a.name, a.nameNb, i+1); err != nil {
			return err
		}
	}
	for i, t := range topicDefs {
		if _, err := db.Exec(`INSERT INTO topics(id,parent_id,name,name_nb,queue_id,position) VALUES(?,?,?,?,?,?)`,
			len(topicAreas)+i+1, t.Area+1, t.Name, t.NameNb, t.Queue, i+1); err != nil {
			return err
		}
	}
	return nil
}

// topicFor is the contact reason a request leaves a ticket with: the requested one, which
// must be one of the reasons (not an area), or the ticket's own when none is requested.
func (c *Ctx) topicFor(cur, requested *int64) (*int64, error) {
	if requested == nil {
		return cur, nil
	}
	if !exists(c.db, `SELECT COUNT(*) FROM topics WHERE id=? AND parent_id IS NOT NULL`, *requested) {
		return nil, oneInvalid("topic", c.say("Choose a contact reason.", "Velg en kontaktårsak."))
	}
	return requested, nil
}

// saveTopic writes a changed contact reason.
func (c *Ctx) saveTopic(id int64, cur, next *int64) error {
	if idText(cur) == idText(next) {
		return nil
	}
	_, err := c.db.Exec(`UPDATE tickets SET topic_id=? WHERE id=?`, next, id)
	return err
}

// topicID is the database id of reason i of topicDefs.
func topicID(i int) int { return len(topicAreas) + i + 1 }

// listTopics answers GET /api/topics: areas first, each followed by its reasons.
func listTopics(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,parent_id,name,name_nb,queue_id,position FROM topics ORDER BY COALESCE(parent_id,id), parent_id IS NOT NULL, position`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []topicRow{}
	for rows.Next() {
		var t topicRow
		if err = rows.Scan(&t.ID, &t.ParentID, &t.Name, &t.NameNb, &t.QueueID, &t.Position); err != nil {
			return nil, err
		}
		items = append(items, t)
	}
	return map[string]any{"items": items}, rows.Err()
}
