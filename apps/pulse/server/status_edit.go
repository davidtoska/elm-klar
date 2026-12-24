package main

import (
	"fmt"
	"reflect"
	"slices"
	"strings"
	"unicode/utf8"
)

// The status page editor (screen 25): the whole page is saved at once, guarded by the version of the
// page, so two editors never mix their lists. Posts are not part of it.

const maxComponents = 40

type componentBody struct {
	ID          *int64   `json:"id"`
	Group       string   `json:"group"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	Services    []string `json:"services"` // keys
}

type statusPageBody struct {
	Version    int             `json:"version"`
	Title      string          `json:"title"`
	Intro      string          `json:"intro"`
	Components []componentBody `json:"components"`
}

type serviceLink struct {
	Key  string `json:"key"`
	Name string `json:"name"`
}

// linkedServices answers the services of every component, for the editor.
func linkedServices(db DB) (map[int64][]serviceLink, error) {
	rows, err := db.Query(`SELECT x.component_id,s.key,s.name FROM status_component_services x JOIN services s ON s.id=x.service_id ORDER BY x.component_id,s.name,s.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64][]serviceLink{}
	for rows.Next() {
		var c int64
		var l serviceLink
		if err = rows.Scan(&c, &l.Key, &l.Name); err != nil {
			return nil, err
		}
		out[c] = append(out[c], l)
	}
	return out, rows.Err()
}

// checkStatusPage trims the body and answers one message per wrong field.
func (c *Ctx) checkStatusPage(b *statusPageBody, known map[int64]componentOut) error {
	f := map[string]string{}
	length := func(field, text string, low, high int) {
		if n := utf8.RuneCountInString(text); n < low || n > high {
			if low == 0 {
				f[field] = c.Say(fmt.Sprintf("Use at most %d characters.", high), fmt.Sprintf("Bruk høyst %d tegn.", high))
			} else {
				f[field] = c.Say(fmt.Sprintf("Use %d to %d characters.", low, high), fmt.Sprintf("Bruk %d til %d tegn.", low, high))
			}
		}
	}
	b.Title, b.Intro = strings.TrimSpace(b.Title), strings.TrimSpace(b.Intro)
	length("title", b.Title, 3, 80)
	length("intro", b.Intro, 0, 2000)
	if n := len(b.Components); n < 1 || n > maxComponents {
		f["components"] = c.Say(fmt.Sprintf("The page needs 1 to %d components.", maxComponents), fmt.Sprintf("Siden må ha 1 til %d komponenter.", maxComponents))
		return c.invalid(f)
	}
	names, ids, services := map[string]bool{}, map[int64]bool{}, map[string]bool{}
	for i := range b.Components {
		x := &b.Components[i]
		at := fmt.Sprintf("components.%d.", i)
		x.Name, x.Group, x.Description = strings.TrimSpace(x.Name), strings.TrimSpace(x.Group), strings.TrimSpace(x.Description)
		length(at+"name", x.Name, 2, 60)
		length(at+"group", x.Group, 2, 40)
		length(at+"description", x.Description, 0, 200)
		if key := strings.ToLower(x.Name); names[key] {
			f[at+"name"] = c.Say("Another component has this name.", "En annen komponent har dette navnet.")
		} else {
			names[key] = true
		}
		if x.ID != nil {
			if _, ok := known[*x.ID]; !ok || ids[*x.ID] {
				f[at+"id"] = c.Say("No such component.", "Ingen slik komponent.")
			}
			ids[*x.ID] = true
		}
		unique := []string{}
		for _, key := range x.Services {
			if slices.Contains(unique, key) {
				continue
			}
			unique = append(unique, key)
			if !services[key] {
				var one int
				if c.DB.QueryRow(`SELECT 1 FROM services WHERE key=?`, key).Scan(&one) != nil {
					f[at+"services"] = c.Say("No such service.", "Ingen slik tjeneste.")
					continue
				}
				services[key] = true
			}
		}
		x.Services = unique
	}
	for id, old := range known {
		if ids[id] {
			continue
		}
		var open int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM status_post_components pc JOIN status_posts p ON p.id=pc.post_id
WHERE pc.component_id=? AND p.state NOT IN('resolved','completed')`, id).Scan(&open); err != nil {
			return err
		}
		if open > 0 {
			f["components"] = c.Say(old.Name+" has an open post. Close the post before you remove the component.", old.Name+" har et åpent innlegg. Avslutt innlegget før du fjerner komponenten.")
		}
	}
	if len(f) > 0 {
		return c.invalid(f)
	}
	return nil
}

// pageOutline is what the audit log compares: the order with groups, and what each component holds.
func pageOutline(components []componentOut) (order []string, parts map[string]string) {
	parts = map[string]string{}
	for _, x := range components {
		order = append(order, x.Group+" / "+x.Name)
		keys := []string{}
		for _, s := range x.Services {
			keys = append(keys, s.Key)
		}
		parts[x.Name] = strings.TrimSpace(x.Description + " [" + strings.Join(keys, ", ") + "]")
	}
	return order, parts
}

// putStatusPage is PUT /status-page: the title, the intro and every component in its order.
func (s *Server) putStatusPage(c *Ctx) (any, error) {
	var b statusPageBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	old, err := statusSnapshot(c.DB, c.Now(), true)
	if err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved the status page first.", "Noen andre lagret statussiden først."), Fields: map[string]string{}, Current: old}
	}
	known := map[int64]componentOut{}
	for _, x := range old.Components {
		known[x.ID] = x
	}
	if err = c.checkStatusPage(&b, known); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE status_page SET title=?,intro_md=?,version=version+1 WHERE id=1`, b.Title, b.Intro); err != nil {
		return nil, err
	}
	kept := map[int64]bool{}
	for _, x := range b.Components {
		if x.ID != nil {
			kept[*x.ID] = true
		}
	}
	for id := range known {
		if !kept[id] {
			if _, err = c.DB.Exec(`DELETE FROM status_components WHERE id=?`, id); err != nil {
				return nil, err
			}
		}
	}
	for i, x := range b.Components {
		var id int64
		if x.ID != nil {
			id = *x.ID
			if _, err = c.DB.Exec(`UPDATE status_components SET position=?,group_name=?,name=?,description=?,version=version+1 WHERE id=?`, i+1, x.Group, x.Name, x.Description, id); err != nil {
				return nil, err
			}
			if _, err = c.DB.Exec(`DELETE FROM status_component_services WHERE component_id=?`, id); err != nil {
				return nil, err
			}
		} else {
			res, e := c.DB.Exec(`INSERT INTO status_components(position,group_name,name,description) VALUES(?,?,?,?)`, i+1, x.Group, x.Name, x.Description)
			if e != nil {
				return nil, e
			}
			id, _ = res.LastInsertId()
		}
		for _, service := range x.Services {
			if _, err = c.DB.Exec(`INSERT INTO status_component_services(component_id,service_id) SELECT ?,id FROM services WHERE key=?`, id, service); err != nil {
				return nil, err
			}
		}
	}
	now, err := statusSnapshot(c.DB, c.Now(), true)
	if err != nil {
		return nil, err
	}
	changes := []change{}
	add := func(field string, from, to any) {
		if !reflect.DeepEqual(from, to) {
			changes = append(changes, change{field, from, to})
		}
	}
	oldOrder, oldParts := pageOutline(old.Components)
	newOrder, newParts := pageOutline(now.Components)
	add("title", old.Title, now.Title)
	add("intro", old.Intro, now.Intro)
	add("components", oldOrder, newOrder)
	for _, x := range now.Components {
		if from, ok := oldParts[x.Name]; ok {
			add(x.Name, from, newParts[x.Name])
		}
	}
	if err = c.Audit("statusPage.update", "statusPage", "1", c.User.Name+" changed the status page", map[string]any{"changes": changes}); err != nil {
		return nil, err
	}
	return now, nil
}
