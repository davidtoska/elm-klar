package main

import (
	"database/sql"
	"encoding/json"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"
)

// Feature flags (S13): the model, the list, create, update, archive and restore. Evaluation is in
// flag_eval.go and flag_api.go; the targeting editor (writing an environment) is S14.

var flagKeyPattern = regexp.MustCompile(`^[a-z0-9-]{3,60}$`)
var variationKeyPattern = regexp.MustCompile(`^[a-z0-9-]{1,30}$`)

var flagEnvNames = []string{"production", "staging"}

// staleAfter is how long a flag may serve one variation to everyone in production before it is stale.
const staleAfter = 60 * 24 * time.Hour

type flagRow struct {
	ID          int64
	Key         string
	Name        string
	Description string
	Audience    string
	Kind        string
	Variations  []flagVariation
	Tags        []string
	OwnerID     int64
	OwnerName   string
	Salt        string
	Archived    string
	CreatedAt   string
	Version     int64
}

const flagColumns = `f.id,f.key,f.name,f.description,f.audience,f.kind,f.variations,f.tags,COALESCE(f.owner_id,0),COALESCE(u.name,''),f.salt,COALESCE(f.archived_at,''),f.created_at,f.version`
const flagFrom = `flags f LEFT JOIN users u ON u.id=f.owner_id`

func scanFlag(row interface{ Scan(...any) error }) (*flagRow, error) {
	var f flagRow
	var vars, tags string
	if err := row.Scan(&f.ID, &f.Key, &f.Name, &f.Description, &f.Audience, &f.Kind, &vars, &tags, &f.OwnerID, &f.OwnerName, &f.Salt, &f.Archived, &f.CreatedAt, &f.Version); err != nil {
		return nil, err
	}
	if err := json.Unmarshal([]byte(vars), &f.Variations); err != nil {
		return nil, err
	}
	f.Tags = tagList(tags)
	return &f, nil
}

func (c *Ctx) loadFlag(key string) (*flagRow, error) {
	f, err := scanFlag(c.DB.QueryRow(`SELECT `+flagColumns+` FROM `+flagFrom+` WHERE f.key=?`, key))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return f, err
}

// loadEnv reads one environment of a flag with its version and update time.
func loadEnv(db DB, flagID int64, env string) (flagEnv, int64, string, error) {
	var e flagEnv
	var enabled int
	var fall, rules, updated string
	var version int64
	err := db.QueryRow(`SELECT enabled,off_variation,fallthrough,rules,updated_at,version FROM flag_envs WHERE flag_id=? AND env=?`, flagID, env).
		Scan(&enabled, &e.OffVariation, &fall, &rules, &updated, &version)
	if err != nil {
		return e, 0, "", err
	}
	e.Enabled = enabled == 1
	if err := json.Unmarshal([]byte(fall), &e.Fallthrough); err != nil {
		return e, 0, "", err
	}
	e.Rules = []flagRuleRow{}
	if err := json.Unmarshal([]byte(rules), &e.Rules); err != nil {
		return e, 0, "", err
	}
	return e, version, updated, nil
}

// servedPercent is the share of tenants the fallthrough hands the first variation, 0 when off.
func (e flagEnv) servedPercent(first string) int {
	if !e.Enabled {
		return 0
	}
	if e.Fallthrough.Variation != "" {
		if e.Fallthrough.Variation == first {
			return 100
		}
		return 0
	}
	for _, w := range e.Fallthrough.Rollout {
		if w.Variation == first {
			return w.Weight
		}
	}
	return 0
}

// isStale: production is on, serves one variation to everyone and has not changed for 60 days.
func (e flagEnv) isStale(updated string, now time.Time) bool {
	t, err := time.Parse(time.RFC3339, updated)
	return err == nil && e.Enabled && len(e.Rules) == 0 && e.Fallthrough.Variation != "" && e.Fallthrough.Variation != e.OffVariation && now.Sub(t) >= staleAfter
}

type flagEnvSummary struct {
	Enabled   bool   `json:"enabled"`
	Percent   int    `json:"percent"`
	Rules     int    `json:"rules"`
	UpdatedAt *int64 `json:"updatedAt"`
}

type flagItem struct {
	Key         string          `json:"key"`
	Name        string          `json:"name"`
	Description string          `json:"description"`
	Audience    string          `json:"audience"`
	Kind        string          `json:"kind"`
	Variations  []flagVariation `json:"variations"`
	Tags        []string        `json:"tags"`
	Owner       string          `json:"owner"`
	Archived    bool            `json:"archived"`
	CreatedAt   *int64          `json:"createdAt"`
	Production  flagEnvSummary  `json:"production"`
	Staging     flagEnvSummary  `json:"staging"`
	Stale       bool            `json:"stale"`
	Differs     bool            `json:"differs"`
}

const flagListColumns = flagColumns + `,p.enabled,p.off_variation,p.fallthrough,p.rules,p.updated_at,p.snapshot_hash,s.enabled,s.off_variation,s.fallthrough,s.rules,s.updated_at,s.snapshot_hash`
const flagListFrom = flagFrom + ` JOIN flag_envs p ON p.flag_id=f.id AND p.env='production' JOIN flag_envs s ON s.flag_id=f.id AND s.env='staging'`

func (c *Ctx) scanFlagItem(rows *sql.Rows) (any, error) {
	var f flagRow
	var vars, tags string
	var pe, se int
	var pOff, pFall, pRules, pUpd, pHash, sOff, sFall, sRules, sUpd, sHash string
	if err := rows.Scan(&f.ID, &f.Key, &f.Name, &f.Description, &f.Audience, &f.Kind, &vars, &tags, &f.OwnerID, &f.OwnerName, &f.Salt, &f.Archived, &f.CreatedAt, &f.Version,
		&pe, &pOff, &pFall, &pRules, &pUpd, &pHash, &se, &sOff, &sFall, &sRules, &sUpd, &sHash); err != nil {
		return nil, err
	}
	if err := json.Unmarshal([]byte(vars), &f.Variations); err != nil {
		return nil, err
	}
	env := func(enabled int, off, fall, rules string) flagEnv {
		e := flagEnv{Enabled: enabled == 1, OffVariation: off, Rules: []flagRuleRow{}}
		_ = json.Unmarshal([]byte(fall), &e.Fallthrough)
		_ = json.Unmarshal([]byte(rules), &e.Rules)
		return e
	}
	prod, stage := env(pe, pOff, pFall, pRules), env(se, sOff, sFall, sRules)
	first := f.Variations[0].Key
	return flagItem{Key: f.Key, Name: f.Name, Description: f.Description, Audience: f.Audience, Kind: f.Kind, Variations: f.Variations,
		Tags: tagList(tags), Owner: f.OwnerName, Archived: f.Archived != "", CreatedAt: moment(f.CreatedAt),
		Production: flagEnvSummary{prod.Enabled, prod.servedPercent(first), len(prod.Rules), moment(pUpd)},
		Staging:    flagEnvSummary{stage.Enabled, stage.servedPercent(first), len(stage.Rules), moment(sUpd)},
		Stale:      f.Archived == "" && prod.isStale(pUpd, c.Now()), Differs: pHash != sHash}, nil
}

// listFlags: GET /api/flags (flag.read). Filters production and staging (on, off), audience, tag,
// owner (user id), stale, differs, archived (true shows only archived; the default hides them), q.
func listFlags(c *Ctx) (any, error) {
	l := newList(c, flagListColumns, flagListFrom, `f.id`, map[string]string{"key": `f.key`, "name": `f.name`, "created": `f.created_at`, "updated": `p.updated_at`}, "key", "asc")
	for _, e := range []struct{ param, col string }{{"production", "p"}, {"staging", "s"}} {
		if vals := l.values(e.param, "on", "off"); len(vals) == 1 {
			on := 0
			if vals[0] == "on" {
				on = 1
			}
			l.Where(e.col+`.enabled=?`, on)
		}
	}
	l.enum("audience", "f.audience", []string{"internal", "customer"})
	if tag := c.Param("tag"); tag != "" {
		l.Where(`f.tags LIKE ?`, "%,"+tag+",%")
	}
	l.intFilter("owner", "f.owner_id", "=")
	flag := func(name string) *bool {
		v, err := c.Bool(name)
		if err != nil && l.err == nil {
			l.err = err
		}
		return v
	}
	if v := flag("stale"); v != nil {
		cond := `(p.enabled=1 AND p.rules='[]' AND p.fallthrough LIKE '{"variation":%' AND json_extract(p.fallthrough,'$.variation')<>p.off_variation AND p.updated_at<=? AND f.archived_at IS NULL)`
		if *v {
			l.Where(cond, stamp(c.Now().Add(-staleAfter)))
		} else {
			l.Where("NOT "+cond, stamp(c.Now().Add(-staleAfter)))
		}
	}
	if v := flag("differs"); v != nil {
		if *v {
			l.Where(`p.snapshot_hash<>s.snapshot_hash`)
		} else {
			l.Where(`p.snapshot_hash=s.snapshot_hash`)
		}
	}
	if v := flag("archived"); v != nil && *v {
		l.Where(`f.archived_at IS NOT NULL`)
	} else {
		l.Where(`f.archived_at IS NULL`)
	}
	l.Search(c.Param("q"), "f.key", "f.name", "f.description")
	return c.page(l, func(rows *sql.Rows) (any, error) { return c.scanFlagItem(rows) })
}

type ruleAnswer struct {
	flagRuleRow
	MatchCount int `json:"matchCount"`
}

type envAnswer struct {
	flagEnv
	Rules     []ruleAnswer `json:"rules"`
	Version   int64        `json:"version"`
	UpdatedAt *int64       `json:"updatedAt"`
	Percent   int          `json:"percent"`
	Total     int          `json:"total"`
	Overrides int          `json:"overrides"`
	Last      lastChange   `json:"last"`
	Rollout   *rolloutRef  `json:"rollout"`
}

// rolloutRef is the rollout that owns the fallthrough of an environment (E4), null when none does.
type rolloutRef struct {
	ID     int64  `json:"id"`
	Status string `json:"status"`
}

// lastChange is the newest flag_versions row of an environment: who saved it, when, and why.
type lastChange struct {
	N       int64  `json:"n"`
	By      string `json:"by"`
	At      *int64 `json:"at"`
	Comment string `json:"comment"`
}

func (c *Ctx) envAnswer(f *flagRow, env string) (*envAnswer, error) {
	e, version, updated, err := loadEnv(c.DB, f.ID, env)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	out := &envAnswer{flagEnv: e, Version: version, UpdatedAt: moment(updated), Percent: e.servedPercent(f.Variations[0].Key), Rules: []ruleAnswer{}}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants`).Scan(&out.Total); err != nil {
		return nil, err
	}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM flag_overrides WHERE flag_id=? AND env=?`, f.ID, env).Scan(&out.Overrides); err != nil {
		return nil, err
	}
	var at string
	if err := c.DB.QueryRow(`SELECT n,user_name,at,comment FROM flag_versions WHERE flag_id=? AND env=? ORDER BY n DESC LIMIT 1`, f.ID, env).Scan(&out.Last.N, &out.Last.By, &at, &out.Last.Comment); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	out.Last.At = moment(at)
	if id, status := activeRolloutOf(c.DB, f.ID, env); id != 0 {
		out.Rollout = &rolloutRef{ID: id, Status: status}
	}
	for _, r := range e.Rules {
		sqlText, args, err := translateRule(r.Rule, c.Now())
		if err != nil {
			return nil, err
		}
		var n int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants WHERE `+sqlText, args...).Scan(&n); err != nil {
			return nil, err
		}
		out.Rules = append(out.Rules, ruleAnswer{r, n})
	}
	return out, nil
}

func (c *Ctx) flagAnswer(f *flagRow) (any, error) {
	envs := map[string]*envAnswer{}
	for _, name := range flagEnvNames {
		a, err := c.envAnswer(f, name)
		if err != nil {
			return nil, err
		}
		envs[name] = a
	}
	return map[string]any{"id": f.ID, "key": f.Key, "name": f.Name, "description": f.Description, "audience": f.Audience, "kind": f.Kind,
		"variations": f.Variations, "tags": f.Tags, "owner": f.OwnerName, "archived": f.Archived != "", "archivedAt": moment(f.Archived),
		"createdAt": moment(f.CreatedAt), "version": f.Version, "environments": envs}, nil
}

// getFlag: GET /api/flags/{key} (flag.read).
func getFlag(c *Ctx) (any, error) {
	f, err := c.loadFlag(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	return c.flagAnswer(f)
}

// flagKeyAvailable: GET /api/flags/key-available?key= (flag.read).
func flagKeyAvailable(c *Ctx) (any, error) {
	key := strings.ToLower(c.Param("key"))
	var taken int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM flags WHERE key=?`, key).Scan(&taken); err != nil {
		return nil, err
	}
	reason := ""
	switch {
	case !flagKeyPattern.MatchString(key):
		reason = "format"
	case taken > 0:
		reason = "taken"
	}
	return map[string]any{"available": reason == "", "reason": reason}, nil
}

type flagInput struct {
	Key         string          `json:"key"`
	Name        string          `json:"name"`
	Description string          `json:"description"`
	Audience    string          `json:"audience"`
	Kind        string          `json:"kind"`
	Variations  []flagVariation `json:"variations"`
	Tags        []string        `json:"tags"`
	Version     int64           `json:"version"`
}

// check validates the parts create and update share and fills the boolean default.
func (in *flagInput) check(c *Ctx, v interface{ Add(f, en, nb string) }, create bool) {
	in.Name, in.Description = strings.TrimSpace(in.Name), strings.TrimSpace(in.Description)
	if n := utf8.RuneCountInString(in.Name); n < 2 || n > 120 {
		v.Add("name", "Enter a name of 2 to 120 characters.", "Skriv inn et navn på 2 til 120 tegn.")
	}
	if utf8.RuneCountInString(in.Description) > 500 {
		v.Add("description", "At most 500 characters.", "Høyst 500 tegn.")
	}
	if len(in.Tags) > 12 {
		v.Add("tags", "At most 12 tags.", "Høyst 12 merker.")
	}
	for _, t := range in.Tags {
		if !tagPattern.MatchString(t) {
			v.Add("tags", "Tags use a-z, 0-9 and dashes.", "Merker bruker a-z, 0-9 og bindestrek.")
			break
		}
	}
	if !create {
		return
	}
	in.Key = strings.ToLower(strings.TrimSpace(in.Key))
	if !flagKeyPattern.MatchString(in.Key) {
		v.Add("key", "Use 3 to 60 characters: a-z, 0-9 and dashes.", "Bruk 3 til 60 tegn: a-z, 0-9 og bindestrek.")
	} else {
		var taken int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM flags WHERE key=?`, in.Key).Scan(&taken); err == nil && taken > 0 {
			v.Add("key", "This key is taken.", "Denne nøkkelen er opptatt.")
		}
	}
	if !oneOf(in.Audience, []string{"internal", "customer"}) {
		v.Add("audience", "Choose internal or customer.", "Velg intern eller kunde.")
	}
	switch in.Kind {
	case "boolean":
		if len(in.Variations) == 0 {
			in.Variations = []flagVariation{{"on", "On", true}, {"off", "Off", false}}
		}
		if len(in.Variations) != 2 {
			v.Add("variations", "A boolean flag has exactly two variations.", "Et av/på-flagg har nøyaktig to varianter.")
		}
	case "string":
		if len(in.Variations) < 2 || len(in.Variations) > 6 {
			v.Add("variations", "A string flag has 2 to 6 variations.", "Et tekstflagg har 2 til 6 varianter.")
		}
	default:
		v.Add("kind", "Choose boolean or string.", "Velg av/på eller tekst.")
		return
	}
	seen := map[string]bool{}
	for i, x := range in.Variations {
		field := "variations." + itoa(int64(i)) + "."
		if !variationKeyPattern.MatchString(x.Key) {
			v.Add(field+"key", "Use a-z, 0-9 and dashes, up to 30 characters.", "Bruk a-z, 0-9 og bindestrek, opptil 30 tegn.")
		} else if seen[x.Key] {
			v.Add(field+"key", "Each variation needs its own key.", "Hver variant trenger sin egen nøkkel.")
		}
		seen[x.Key] = true
		if strings.TrimSpace(x.Name) == "" {
			v.Add(field+"name", "Enter a name.", "Skriv inn et navn.")
		}
		_, isBool := x.Value.(bool)
		_, isText := x.Value.(string)
		if in.Kind == "boolean" && !isBool || in.Kind == "string" && !isText {
			v.Add(field+"value", "The value does not fit the kind of flag.", "Verdien passer ikke til typen flagg.")
		}
	}
}

func (c *Ctx) saveEnv(flagID int64, env string, e flagEnv, version int64, comment string) error {
	fall, _ := json.Marshal(e.Fallthrough)
	rules, _ := json.Marshal(e.Rules)
	snapshot, _ := json.Marshal(e)
	now := stamp(c.Now())
	if _, err := c.DB.Exec(`INSERT INTO flag_envs(flag_id,env,enabled,off_variation,fallthrough,rules,snapshot_hash,updated_at,version) VALUES(?,?,?,?,?,?,?,?,?)`,
		flagID, env, boolInt(e.Enabled), e.OffVariation, string(fall), string(rules), e.snapshotHash(), now, version); err != nil {
		return err
	}
	_, err := c.DB.Exec(`INSERT INTO flag_versions(flag_id,env,n,at,user_id,user_name,comment,snapshot) VALUES(?,?,?,?,?,?,?,?)`,
		flagID, env, version, now, c.User.ID, c.User.Name, comment, string(snapshot))
	return err
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

func randomHex(c *Ctx, n int) (string, error) {
	b := make([]byte, n)
	if _, err := c.s.random.Read(b); err != nil {
		return "", err
	}
	return hexOf(b), nil
}

// createFlag: POST /api/flags (flag.write). Both environments start off, serving the off variation.
func createFlag(c *Ctx) (any, error) {
	var in flagInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	in.check(c, v, true)
	if err := v.Err(); err != nil {
		return nil, err
	}
	salt, err := randomHex(c, 8)
	if err != nil {
		return nil, err
	}
	vars, _ := json.Marshal(in.Variations)
	res, err := c.DB.Exec(`INSERT INTO flags(key,name,description,audience,kind,variations,tags,owner_id,salt,created_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		in.Key, in.Name, in.Description, in.Audience, in.Kind, string(vars), storedTags(in.Tags), c.User.ID, salt, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	off := in.Variations[1].Key
	for _, env := range flagEnvNames {
		if err := c.saveEnv(id, env, flagEnv{OffVariation: off, Fallthrough: flagServe{Variation: off}, Rules: []flagRuleRow{}}, 1, "Created"); err != nil {
			return nil, err
		}
	}
	if err := c.audit("flag.create", "flag", id, c.User.Name+" created the flag "+in.Key, map[string]any{"key": in.Key, "audience": in.Audience, "kind": in.Kind}); err != nil {
		return nil, err
	}
	f, err := c.loadFlag(in.Key)
	if err != nil {
		return nil, err
	}
	c.Status = 201
	return c.flagAnswer(f)
}

// putFlag: PUT /api/flags/{key} (flag.write): name, description and tags, with the version read.
func putFlag(c *Ctx) (any, error) {
	f, err := c.loadFlag(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	var in flagInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	in.check(c, v, false)
	if err := v.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE flags SET name=?,description=?,tags=?,version=version+1 WHERE id=? AND version=?`, in.Name, in.Description, storedTags(in.Tags), f.ID, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := c.flagAnswer(f)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed this flag. Compare and choose.", "Noen andre har endret dette flagget. Sammenlign og velg.")}
	}
	diff := []change{}
	for _, p := range []struct {
		field    string
		from, to any
	}{{"name", f.Name, in.Name}, {"description", f.Description, in.Description}, {"tags", strings.Join(f.Tags, ","), strings.Trim(storedTags(in.Tags), ",")}} {
		if p.from != p.to {
			diff = append(diff, change{Field: p.field, From: p.from, To: p.to})
		}
	}
	if err := c.audit("flag.update", "flag", f.ID, c.User.Name+" edited the flag "+f.Key, changes(diff...)); err != nil {
		return nil, err
	}
	f, err = c.loadFlag(f.Key)
	if err != nil {
		return nil, err
	}
	return c.flagAnswer(f)
}

// archiveFlag: POST /api/flags/{key}/archive (flag.write). Refused with 409 flagStillServing while
// production is on and could serve anyone a variation other than the off one.
func archiveFlag(c *Ctx) (any, error) {
	f, err := c.loadFlag(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	if f.Archived != "" {
		return nil, c.Fail(409, "flagArchived", "This flag is already archived.", "Dette flagget er allerede arkivert.")
	}
	e, _, _, err := loadEnv(c.DB, f.ID, "production")
	if err != nil {
		return nil, err
	}
	serving := e.Enabled && e.Fallthrough.servesNonOff(e.OffVariation)
	for _, r := range e.Rules {
		serving = serving || e.Enabled && r.Serve.servesNonOff(e.OffVariation)
	}
	if serving {
		return nil, c.Fail(409, "flagStillServing", "Production still serves this flag. Turn it off first.", "Produksjon serverer fortsatt dette flagget. Slå det av først.")
	}
	if _, err := c.DB.Exec(`UPDATE flags SET archived_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), f.ID); err != nil {
		return nil, err
	}
	if err := c.audit("flag.archive", "flag", f.ID, c.User.Name+" archived the flag "+f.Key, nil); err != nil {
		return nil, err
	}
	f, _ = c.loadFlag(f.Key)
	return c.flagAnswer(f)
}

// restoreFlag: POST /api/flags/{key}/restore (flag.write).
func restoreFlag(c *Ctx) (any, error) {
	f, err := c.loadFlag(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	if f.Archived == "" {
		return nil, c.Fail(409, "flagNotArchived", "This flag is not archived.", "Dette flagget er ikke arkivert.")
	}
	if _, err := c.DB.Exec(`UPDATE flags SET archived_at=NULL,version=version+1 WHERE id=?`, f.ID); err != nil {
		return nil, err
	}
	if err := c.audit("flag.restore", "flag", f.ID, c.User.Name+" restored the flag "+f.Key, nil); err != nil {
		return nil, err
	}
	f, _ = c.loadFlag(f.Key)
	return c.flagAnswer(f)
}
