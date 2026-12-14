package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"reflect"
	"regexp"
	"slices"
	"sort"
	"strings"
	"unicode/utf8"
)

type depBody struct {
	Key      string `json:"key"`
	Mode     string `json:"mode"`
	Critical bool   `json:"critical"`
}

// serviceBody is the body of POST and PUT /services. The key is set on create and fixed afterwards.
type serviceBody struct {
	Key         string    `json:"key"`
	Name        string    `json:"name"`
	Kind        string    `json:"kind"`
	Tier        int       `json:"tier"`
	TeamKey     string    `json:"teamKey"`
	Description string    `json:"description"`
	RunbookURL  string    `json:"runbookUrl"`
	Repo        string    `json:"repo"`
	Language    string    `json:"language"`
	Tags        []string  `json:"tags"`
	DependsOn   []depBody `json:"dependsOn"`
	Version     int       `json:"version"`
}

var serviceKeyPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$`)
var tagPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9:_-]{0,29}$`)

type checked struct {
	teamID int64
	deps   []int64 // ids, in the order of the body
}

func (c *Ctx) checkURL(fields map[string]string, name, v string) {
	if v == "" {
		return
	}
	u, err := url.Parse(v)
	if len(v) > 300 || err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		fields[name] = c.say("Use a web address starting with http:// or https://.", "Bruk en nettadresse som starter med http:// eller https://.")
	}
}

// check validates a body against the database. creating is true for POST. A cycle is not found
// here: it needs the service's id and is found by checkCycles.
func (c *Ctx) checkService(b *serviceBody, creating bool) (*checked, error) {
	f := map[string]string{}
	b.Name = strings.TrimSpace(b.Name)
	b.Language = strings.TrimSpace(b.Language)
	b.Description = strings.TrimSpace(b.Description)
	if creating {
		b.Key = strings.TrimSpace(b.Key)
		if !serviceKeyPattern.MatchString(b.Key) {
			f["key"] = c.say("Use 3 to 40 lowercase letters, digits or hyphens, not starting or ending with a hyphen.", "Bruk 3 til 40 små bokstaver, sifre eller bindestreker, uten bindestrek først eller sist.")
		} else {
			var one int
			if err := c.db.QueryRow(`SELECT 1 FROM services WHERE key=?`, b.Key).Scan(&one); err == nil {
				f["key"] = c.say("That key is already used.", "Den nøkkelen er allerede i bruk.")
			}
		}
	}
	if n := utf8.RuneCountInString(b.Name); n < 1 || n > 120 {
		f["name"] = c.say("Enter a name of 1 to 120 characters.", "Skriv et navn på 1 til 120 tegn.")
	}
	if !slices.Contains(serviceKinds, b.Kind) {
		f["kind"] = c.say("Choose service, datastore, queue or external.", "Velg service, datastore, queue eller external.")
	}
	if b.Tier < 1 || b.Tier > 3 {
		f["tier"] = c.say("Choose a tier from 1 to 3.", "Velg et nivå fra 1 til 3.")
	}
	if utf8.RuneCountInString(b.Description) > 2000 {
		f["description"] = c.say("Use at most 2000 characters.", "Bruk høyst 2000 tegn.")
	}
	if utf8.RuneCountInString(b.Language) > 40 {
		f["language"] = c.say("Use at most 40 characters.", "Bruk høyst 40 tegn.")
	}
	c.checkURL(f, "runbookUrl", b.RunbookURL)
	c.checkURL(f, "repo", b.Repo)
	if len(b.Tags) > 10 {
		f["tags"] = c.say("Use at most 10 tags.", "Bruk høyst 10 etiketter.")
	}
	seen := map[string]bool{}
	for i, t := range b.Tags {
		if !tagPattern.MatchString(t) || seen[t] {
			f[fmt.Sprintf("tags.%d", i)] = c.say("Use lowercase letters, digits, : _ or -, once each.", "Bruk små bokstaver, sifre, : _ eller -, hver én gang.")
		}
		seen[t] = true
	}
	out := &checked{}
	if err := c.db.QueryRow(`SELECT id FROM teams WHERE key=?`, b.TeamKey).Scan(&out.teamID); errors.Is(err, sql.ErrNoRows) {
		f["teamKey"] = c.say("Choose a team.", "Velg et team.")
	} else if err != nil {
		return nil, err
	}
	if len(b.DependsOn) > 40 {
		f["dependsOn"] = c.say("Use at most 40 dependencies.", "Bruk høyst 40 avhengigheter.")
	}
	dup := map[string]bool{}
	for i, d := range b.DependsOn {
		at := fmt.Sprintf("dependsOn.%d.", i)
		var id int64
		err := c.db.QueryRow(`SELECT id FROM services WHERE key=? AND archived_at IS NULL`, d.Key).Scan(&id)
		switch {
		case errors.Is(err, sql.ErrNoRows):
			f[at+"key"] = c.say("No such service.", "Ingen slik tjeneste.")
		case err != nil:
			return nil, err
		case d.Key == b.Key || dup[d.Key]:
			f[at+"key"] = c.say("A service cannot depend on itself, and each dependency counts once.", "En tjeneste kan ikke avhenge av seg selv, og hver avhengighet teller én gang.")
		}
		dup[d.Key] = true
		if d.Mode != "sync" && d.Mode != "async" {
			f[at+"mode"] = c.say("Choose sync or async.", "Velg sync eller async.")
		}
		out.deps = append(out.deps, id)
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	return out, nil
}

// checkCycles refuses a set of dependencies that would close a loop through serviceID (0 for a new
// service, which nothing depends on yet).
func (c *Ctx) checkCycles(serviceID int64, b *serviceBody, ck *checked) error {
	for i, dep := range ck.deps {
		bad, err := wouldCycle(c.db, serviceID, dep)
		if err != nil {
			return err
		}
		if bad {
			return &Problem{Status: 422, Code: "wouldCycle", Message: c.say(
				fmt.Sprintf("Depending on %s would close a loop: it already depends on %s.", b.DependsOn[i].Key, b.Key),
				fmt.Sprintf("Å avhenge av %s ville lukke en løkke: den avhenger allerede av %s.", b.DependsOn[i].Key, b.Key)),
				Fields: map[string]string{"dependsOn": c.say("This would make a loop of dependencies.", "Dette ville laget en løkke av avhengigheter.")}}
		}
	}
	return nil
}

func (c *Ctx) writeTagsAndEdges(id int64, b *serviceBody, ck *checked) error {
	if _, err := c.db.Exec(`DELETE FROM service_tags WHERE service_id=?`, id); err != nil {
		return err
	}
	if _, err := c.db.Exec(`DELETE FROM service_dependencies WHERE service_id=?`, id); err != nil {
		return err
	}
	for _, t := range b.Tags {
		if _, err := c.db.Exec(`INSERT INTO service_tags(service_id,tag) VALUES(?,?)`, id, t); err != nil {
			return err
		}
	}
	for i, d := range b.DependsOn {
		if _, err := c.db.Exec(`INSERT INTO service_dependencies(service_id,depends_on_id,mode,critical) VALUES(?,?,?,?)`, id, ck.deps[i], d.Mode, d.Critical); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) createService(c *Ctx) (any, error) {
	var b serviceBody
	if err := c.decode(&b); err != nil {
		return nil, err
	}
	ck, err := c.checkService(&b, true)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(ck.teamID); err != nil {
		return nil, err
	}
	if err = c.checkCycles(0, &b, ck); err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO services(key,name,kind,tier,team_id,description,runbook_url,repo,language) VALUES(?,?,?,?,?,?,?,?,?)`,
		b.Key, b.Name, b.Kind, b.Tier, ck.teamID, b.Description, b.RunbookURL, b.Repo, b.Language)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if _, err = c.db.Exec(`INSERT INTO service_status(service_id,status,since) VALUES(?,'operational',?)`, id, stamp(c.now())); err != nil {
		return nil, err
	}
	if err = c.writeTagsAndEdges(id, &b, ck); err != nil {
		return nil, err
	}
	if err = c.audit("service.create", "service", b.Key, "Created service "+b.Name, nil); err != nil {
		return nil, err
	}
	c.status = 201
	return c.loadService(b.Key)
}

type change struct {
	Field string `json:"field"`
	From  any    `json:"from"`
	To    any    `json:"to"`
}

func depKeys(deps []depBody) []string {
	out := []string{}
	for _, d := range deps {
		m := "sync"
		if d.Mode == "async" {
			m = "async"
		}
		c := ""
		if d.Critical {
			c = "!"
		}
		out = append(out, d.Key+">"+m+c)
	}
	sort.Strings(out)
	return out
}

func (s *Server) updateService(c *Ctx) (any, error) {
	key := c.r.PathValue("key")
	old, err := c.loadService(key)
	if err != nil {
		return nil, err
	}
	var b serviceBody
	if err = c.decode(&b); err != nil {
		return nil, err
	}
	if b.Key != "" && b.Key != key {
		return nil, c.invalid(map[string]string{"key": c.say("The key cannot be changed.", "Nøkkelen kan ikke endres.")})
	}
	b.Key = key
	if err = c.ownsTeam(old.Team.ID); err != nil {
		return nil, err
	}
	if old.ArchivedAt != nil {
		return nil, c.fail(409, "archived", "This service is archived and cannot be edited.", "Denne tjenesten er arkivert og kan ikke redigeres.")
	}
	if b.Version != old.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.say("Someone else saved this service first.", "Noen andre lagret denne tjenesten først."), Fields: map[string]string{}, Current: old}
	}
	ck, err := c.checkService(&b, false)
	if err != nil {
		return nil, err
	}
	if ck.teamID != old.Team.ID {
		if err = c.ownsTeam(ck.teamID); err != nil {
			return nil, err
		}
	}
	if err = c.checkCycles(old.id, &b, ck); err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`UPDATE services SET name=?,kind=?,tier=?,team_id=?,description=?,runbook_url=?,repo=?,language=?,version=version+1 WHERE id=? AND version=?`,
		b.Name, b.Kind, b.Tier, ck.teamID, b.Description, b.RunbookURL, b.Repo, b.Language, old.id, b.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, e := c.loadService(key)
		if e != nil {
			return nil, e
		}
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.say("Someone else saved this service first.", "Noen andre lagret denne tjenesten først."), Fields: map[string]string{}, Current: cur}
	}
	oldDeps := []depBody{}
	for _, d := range old.DependsOn {
		oldDeps = append(oldDeps, depBody{d.Key, d.Mode, d.Critical})
	}
	sortedTags := append([]string{}, b.Tags...)
	sort.Strings(sortedTags)
	var changes []change
	add := func(field string, from, to any) {
		if !reflect.DeepEqual(from, to) {
			changes = append(changes, change{field, from, to})
		}
	}
	add("name", old.Name, b.Name)
	add("kind", old.Kind, b.Kind)
	add("tier", old.Tier, b.Tier)
	add("team", old.Team.Key, b.TeamKey)
	add("description", old.Description, b.Description)
	add("runbookUrl", old.RunbookURL, b.RunbookURL)
	add("repo", old.Repo, b.Repo)
	add("language", old.Language, b.Language)
	add("tags", old.Tags, sortedTags)
	add("dependsOn", depKeys(oldDeps), depKeys(b.DependsOn))
	if err = c.writeTagsAndEdges(old.id, &b, ck); err != nil {
		return nil, err
	}
	if changes == nil {
		changes = []change{}
	}
	if err = c.audit("service.update", "service", key, "Updated service "+b.Name, map[string]any{"changes": changes}); err != nil {
		return nil, err
	}
	return c.loadService(key)
}

func (s *Server) archiveService(c *Ctx) (any, error) {
	key := c.r.PathValue("key")
	d, err := c.loadService(key)
	if err != nil {
		return nil, err
	}
	if d.ArchivedAt != nil {
		return nil, c.fail(409, "archived", "This service is already archived.", "Denne tjenesten er allerede arkivert.")
	}
	n, err := openIncidentsOf(c.db, d.id)
	if err != nil {
		return nil, err
	}
	if n > 0 {
		return nil, c.fail(409, "hasOpenIncident", "An incident is open for this service. Resolve it first.", "En hendelse er åpen for denne tjenesten. Løs den først.")
	}
	if _, err = c.db.Exec(`UPDATE services SET archived_at=?,version=version+1 WHERE id=?`, stamp(c.now()), d.id); err != nil {
		return nil, err
	}
	if err = c.audit("service.archive", "service", key, "Archived service "+d.Name, nil); err != nil {
		return nil, err
	}
	c.status = 204
	return nil, nil
}
