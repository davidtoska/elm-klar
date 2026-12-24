package main

import (
	"database/sql"
	"errors"
	"strconv"
)

// wouldCycle reports whether making serviceID depend on depID would close a loop: depID is the
// service itself, or already depends on it (directly or through others). One recursive query.
func wouldCycle(db DB, serviceID, depID int64) (bool, error) {
	if serviceID == 0 {
		return false, nil
	}
	if serviceID == depID {
		return true, nil
	}
	var one int
	err := db.QueryRow(`WITH RECURSIVE reach(id) AS (
  SELECT depends_on_id FROM service_dependencies WHERE service_id=?
  UNION
  SELECT d.depends_on_id FROM service_dependencies d JOIN reach r ON d.service_id=r.id)
SELECT 1 FROM reach WHERE id=? LIMIT 1`, depID, serviceID).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}

type depNode struct {
	Key      string     `json:"key"`
	Name     string     `json:"name"`
	Kind     string     `json:"kind"`
	Tier     int        `json:"tier"`
	Status   string     `json:"status"`
	Mode     string     `json:"mode"`
	Critical bool       `json:"critical"`
	HasMore  bool       `json:"hasMore"`
	Children []*depNode `json:"children"`
}

const maxTreeNodes = 500

// expand fills the children of one node to the given depth. HasMore tells the client that the node
// has edges below the depth it asked for.
func expand(db DB, id int64, down bool, depth int, budget *int) ([]*depNode, bool, error) {
	from, to := "service_id", "depends_on_id"
	if !down {
		from, to = to, from
	}
	rows, err := db.Query(`SELECT s.id,`+edgeColumns+` FROM service_dependencies d JOIN services s ON s.id=d.`+to+` LEFT JOIN service_status st ON st.service_id=s.id WHERE d.`+from+`=? AND s.archived_at IS NULL ORDER BY d.critical DESC, s.name`, id)
	if err != nil {
		return nil, false, err
	}
	type kid struct {
		id int64
		n  *depNode
	}
	var kids []kid
	for rows.Next() {
		var k kid
		k.n = &depNode{Children: []*depNode{}}
		if err = rows.Scan(&k.id, &k.n.Key, &k.n.Name, &k.n.Kind, &k.n.Tier, &k.n.Status, &k.n.Mode, &k.n.Critical); err != nil {
			rows.Close()
			return nil, false, err
		}
		kids = append(kids, k)
	}
	rows.Close()
	out := []*depNode{}
	for _, k := range kids {
		if *budget <= 0 {
			return out, true, nil
		}
		*budget--
		if depth > 1 {
			var more bool
			if k.n.Children, more, err = expand(db, k.id, down, depth-1, budget); err != nil {
				return nil, false, err
			}
			k.n.HasMore = more
		} else {
			var n int
			if err = db.QueryRow(`SELECT COUNT(*) FROM service_dependencies WHERE `+from+`=?`, k.id).Scan(&n); err != nil {
				return nil, false, err
			}
			k.n.HasMore = n > 0
		}
		out = append(out, k.n)
	}
	return out, false, nil
}

// serviceID finds a live service by key.
func (c *Ctx) serviceID(key string) (id int64, name string, err error) {
	err = c.DB.QueryRow(`SELECT id,name FROM services WHERE key=?`, key).Scan(&id, &name)
	if errors.Is(err, sql.ErrNoRows) {
		err = c.NotFound()
	}
	return
}

// getDependencies is GET /services/:key/dependencies?direction=down|up&depth=1-5: the children of
// the service in the dependency tree, a level at a time unless asked for more.
func (s *Server) getDependencies(c *Ctx) (any, error) {
	id, name, err := c.serviceID(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	f := map[string]string{}
	direction := c.Param("direction")
	if direction == "" {
		direction = "down"
	}
	if direction != "down" && direction != "up" {
		f["direction"] = c.Say("Use down (what it depends on) or up (what depends on it).", "Bruk down (det den avhenger av) eller up (det som avhenger av den).")
	}
	depth := 1
	if v := c.Param("depth"); v != "" {
		n, e := strconv.Atoi(v)
		if e != nil || n < 1 || n > 5 {
			f["depth"] = c.Say("Use a whole number from 1 to 5.", "Bruk et helt tall fra 1 til 5.")
		} else {
			depth = n
		}
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	budget := maxTreeNodes
	kids, truncated, err := expand(c.DB, id, direction == "down", depth, &budget)
	if err != nil {
		return nil, err
	}
	return map[string]any{"key": c.R.PathValue("key"), "name": name, "direction": direction, "depth": depth, "children": kids, "truncated": truncated}, nil
}

type impactRow struct {
	Key    string `json:"key"`
	Name   string `json:"name"`
	Kind   string `json:"kind"`
	Tier   int    `json:"tier"`
	Status string `json:"status"`
	Hops   int    `json:"hops"`
	// Critical says that an unbroken chain of critical dependencies leads here: this service fails when that one does.
	Critical bool `json:"critical"`
}

// getImpact is GET /services/:key/impact: every service that depends on this one, directly or
// through others, with the fewest hops to it. Those a chain of critical dependencies reaches come first, with the
// hops of that chain; the others lose something but keep running.
func (s *Server) getImpact(c *Ctx) (any, error) {
	id, name, err := c.serviceID(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`WITH RECURSIVE up(id, hops, critical) AS (
  SELECT service_id, 1, critical FROM service_dependencies WHERE depends_on_id=?
  UNION
  SELECT d.service_id, up.hops+1, up.critical AND d.critical FROM service_dependencies d JOIN up ON d.depends_on_id=up.id WHERE up.hops<12)
SELECT s.key,s.name,s.kind,s.tier,COALESCE(st.status,'operational'),
  COALESCE(MIN(CASE WHEN up.critical THEN up.hops END),MIN(up.hops)) AS hops, MAX(up.critical) AS critical
FROM up JOIN services s ON s.id=up.id LEFT JOIN service_status st ON st.service_id=s.id
WHERE s.archived_at IS NULL GROUP BY s.id ORDER BY critical DESC, hops, s.tier, s.name`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []impactRow{}
	for rows.Next() {
		var r impactRow
		if err = rows.Scan(&r.Key, &r.Name, &r.Kind, &r.Tier, &r.Status, &r.Hops, &r.Critical); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return map[string]any{"key": c.R.PathValue("key"), "name": name, "total": len(items), "items": items}, rows.Err()
}
