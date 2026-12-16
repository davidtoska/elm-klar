package main

import "strconv"

func tileBacklogAge(c *Ctx, sc dashScope) (any, error) {
	now := c.Now()
	d1, d3, d7 := stamp(now.AddDate(0, 0, -1)), stamp(now.AddDate(0, 0, -3)), stamp(now.AddDate(0, 0, -7))
	args := append([]any{d1, d1, d3, d3, d7, d7}, sc.args...)
	rows, err := c.DB.Query(`SELECT q.id,q.name,
	  COUNT(CASE WHEN t.created_at>? THEN 1 END),COUNT(CASE WHEN t.created_at<=? AND t.created_at>? THEN 1 END),
	  COUNT(CASE WHEN t.created_at<=? AND t.created_at>? THEN 1 END),COUNT(CASE WHEN t.created_at<=? THEN 1 END)
	  FROM queues q JOIN tickets t ON t.queue_id=q.id AND `+activeSQL+` AND `+sc.cond+` WHERE `+c.visibleQueues()+` GROUP BY q.id ORDER BY q.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []QueueAge{}
	for rows.Next() {
		q := QueueAge{Buckets: make([]int, 4)}
		if err = rows.Scan(&q.ID, &q.Name, &q.Buckets[0], &q.Buckets[1], &q.Buckets[2], &q.Buckets[3]); err != nil {
			return nil, err
		}
		q.Query = sc.link("status=new,open,pending&queue="+strconv.FormatInt(q.ID, 10), true)
		out = append(out, q)
	}
	return map[string]any{"queues": out}, rows.Err()
}

func tileDueNext(c *Ctx, sc dashScope) (any, error) {
	rows, err := c.DB.Query(`SELECT t.id,t.subject,qu.name,t.next_due_at FROM tickets t JOIN queues qu ON qu.id=t.queue_id
	  WHERE `+activeSQL+` AND t.next_due_at<>? AND `+c.scoped(sc)+` ORDER BY t.next_due_at, t.id LIMIT 8`, append([]any{noClock}, sc.args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []DueItem{}
	now := stamp(c.Now())
	for rows.Next() {
		var d DueItem
		var due string
		if err = rows.Scan(&d.ID, &d.Subject, &d.Queue, &due); err != nil {
			return nil, err
		}
		d.DueAt, d.Breached = moment(due), due <= now
		out = append(out, d)
	}
	return map[string]any{"items": out}, rows.Err()
}

func tileBadRatings(c *Ctx, sc dashScope) (any, error) {
	rows, err := c.DB.Query(`SELECT t.id,t.subject,cu.name,t.csat,t.csat_comment FROM tickets t JOIN customers cu ON cu.id=t.customer_id
	  WHERE t.csat IS NOT NULL AND t.csat<=2 AND `+c.scoped(sc)+` ORDER BY t.csat_at DESC, t.id DESC LIMIT 5`, sc.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []BadRating{}
	for rows.Next() {
		var b BadRating
		if err = rows.Scan(&b.ID, &b.Subject, &b.Customer, &b.Score, &b.Comment); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return map[string]any{"items": out, "query": sc.link("rating=bad", false)}, rows.Err()
}

// tileAgentLoad is for the scopes that hold more than one person: active tickets against capacity.
func tileAgentLoad(c *Ctx, sc dashScope) (any, error) {
	out := []AgentRow{}
	if sc.name == "me" {
		return map[string]any{"items": out}, nil
	}
	rows, err := c.DB.Query(`SELECT u.id,u.name,COUNT(*),u.capacity,u.availability FROM users u JOIN tickets t ON t.assignee_id=u.id
	  WHERE u.active=1 AND `+activeSQL+` AND `+c.scoped(sc)+` GROUP BY u.id ORDER BY 3 DESC, u.name LIMIT 12`, sc.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var a AgentRow
		if err = rows.Scan(&a.ID, &a.Name, &a.Open, &a.Capacity, &a.Availability); err != nil {
			return nil, err
		}
		a.Query = "status=new,open,pending&assignee=" + strconv.FormatInt(a.ID, 10)
		out = append(out, a)
	}
	return map[string]any{"items": out}, rows.Err()
}

// tileMrr is the recurring revenue of the organisations with a breached ticket in scope.
func tileMrr(c *Ctx, sc dashScope) (any, error) {
	if err := c.Require("organisation.write"); err != nil {
		return nil, err
	}
	cond, args, _ := slaWhere("breached", c.Now())
	out := MrrTile{Currency: "NOK", Query: "breached=true"}
	err := c.DB.QueryRow(`SELECT COALESCE(SUM(o.mrr_minor),0),COUNT(*),COALESCE(MIN(o.currency),'NOK') FROM organisations o WHERE EXISTS(
	  SELECT 1 FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND `+cond+` AND `+c.scoped(sc)+`)`,
		append(args, sc.args...)...).Scan(&out.MrrMinor, &out.Organisations, &out.Currency)
	return out, err
}
