package main

// GET api/people?q=&groups=1 (N9): the guest picker. People by name or address (at most 20),
// and with groups=1 the teams and departments whose name matches, with their member count.
// notifyCode is the coded notification of the new writes (migration "notification codes").

import (
	"encoding/json"
	"strings"
)

const peopleLimit = 20

func init() {
	routes := []route{
		{kindRead, "GET", "/api/people", "directory.read", peopleRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

func likePattern(q string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + r.Replace(strings.ToLower(q)) + "%"
}

func peopleRoute(c *Ctx) (any, error) {
	query := c.r.URL.Query()
	q := strings.TrimSpace(query.Get("q"))
	like := likePattern(q)
	rows, err := c.tx.Query(`SELECT email,name,title FROM work_employees WHERE active=1 AND (lower(name) LIKE ? ESCAPE '\' OR lower(email) LIKE ? ESCAPE '\')
UNION SELECT u.email,json_extract(u.record,'$.name'),'' FROM users u WHERE NOT EXISTS(SELECT 1 FROM work_employees e WHERE e.email=u.email)
 AND (lower(json_extract(u.record,'$.name')) LIKE ? ESCAPE '\' OR lower(u.email) LIKE ? ESCAPE '\')
ORDER BY 2,1 LIMIT ?`, like, like, like, like, peopleLimit)
	if err != nil {
		return nil, err
	}
	people := []object{}
	for rows.Next() {
		var email, name, title string
		if err = rows.Scan(&email, &name, &title); err != nil {
			rows.Close()
			return nil, err
		}
		people = append(people, object{"email": email, "name": name, "title": title})
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	groups := []object{}
	if query.Get("groups") == "1" {
		for _, kind := range []string{"team", "department"} {
			grows, err := c.tx.Query(`SELECT `+kind+`,COUNT(*) FROM work_employees WHERE active=1 AND `+kind+`<>'' AND lower(`+kind+`) LIKE ? ESCAPE '\' GROUP BY `+kind+` ORDER BY `+kind+` LIMIT ?`, like, peopleLimit)
			if err != nil {
				return nil, err
			}
			for grows.Next() {
				var name string
				var members int
				if err = grows.Scan(&name, &members); err != nil {
					grows.Close()
					return nil, err
				}
				groups = append(groups, object{"kind": kind, "name": name, "id": kind + ":" + name, "members": members})
			}
			grows.Close()
		}
	}
	return object{"items": people, "groups": groups}, nil
}

// notifyCode writes one coded notification (plan: notify(tx, recipient, code, entity, id,
// data, cause); named so because notify is the legacy share notification). The English
// message is the fallback the legacy inbox shows.
func notifyCode(c *Ctx, recipient, code, eventID string, occurrenceStart int64, data object) error {
	raw, err := json.Marshal(data)
	if err != nil {
		return err
	}
	message := map[string]string{
		"event.invited":     "%s invited you to %s",
		"event.timeChanged": "%s changed the time of %s",
		"event.cancelled":   "%s cancelled %s",
		"event.replied":     "%s replied to %s",
		"room.accepted":     "%s approved the room for %s",
		"room.declined":     "%s declined the room for %s",
	}[code]
	if message == "" {
		message = "%s changed %s"
	}
	message = strings.Replace(strings.Replace(message, "%s", str(data["by"]), 1), "%s", str(data["title"]), 1)
	_, err = c.tx.Exec(`INSERT INTO notifications(id,recipient,kind,message,share_id,created,code,entity,entity_id,occurrence_start,data,cause)
VALUES(?,?,?,?,'',?,?,'event',?,?,?,?)`, newID(), recipient, code, message, c.now().UTC().Format("2006-01-02T15:04:05.000Z"), code, eventID, occurrenceStart, string(raw), c.key)
	return err
}
