package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"time"
	"unicode/utf8"
)

// Staged rollouts with a guard (E4). A rollout walks one variation of a flag through stages of
// exposure (1, 10, 25, 50, 100 %), one stage at a time and only after the soak time. While it
// runs or is paused it owns the fallthrough of its environment: the environment PUT refuses a
// change to it (409 rolloutOwnsFallthrough). Each step writes a flag version. The guard sweep is
// in rollouts_guard.go.

var defaultStages = []int{1, 10, 25, 50, 100}

type rolloutRow struct {
	ID        int64
	FlagID    int64
	FlagKey   string
	FlagName  string
	Salt      string
	OwnerID   int64
	Env       string
	Variation string
	Stages    []int
	Stage     int
	Started   string
	Soak      int
	Status    string
	Guard     bool
	CreatedAt string
	EndedAt   string
	Version   int64
}

const rolloutColumns = `r.id,r.flag_id,f.key,f.name,f.salt,COALESCE(f.owner_id,0),r.env,r.variation,r.stages,r.stage,r.stage_started_at,r.min_soak_hours,r.status,r.paused_by_guard,r.created_at,COALESCE(r.ended_at,''),r.version`
const rolloutFrom = `rollouts r JOIN flags f ON f.id=r.flag_id`

func scanRollout(row interface{ Scan(...any) error }) (*rolloutRow, error) {
	var r rolloutRow
	var stages string
	var guard int
	if err := row.Scan(&r.ID, &r.FlagID, &r.FlagKey, &r.FlagName, &r.Salt, &r.OwnerID, &r.Env, &r.Variation, &stages, &r.Stage, &r.Started, &r.Soak, &r.Status, &guard, &r.CreatedAt, &r.EndedAt, &r.Version); err != nil {
		return nil, err
	}
	r.Guard = guard == 1
	if err := json.Unmarshal([]byte(stages), &r.Stages); err != nil {
		return nil, err
	}
	return &r, nil
}

func (r *rolloutRow) active() bool { return r.Status == "running" || r.Status == "paused" }
func (r *rolloutRow) ended() bool  { return r.Status == "completed" || r.Status == "rolledBack" }

// percent is the share of tenants the rollout exposes now.
func (r *rolloutRow) percent() int {
	switch r.Status {
	case "completed":
		return 100
	case "running", "paused":
		if r.Stage >= 0 && r.Stage < len(r.Stages) {
			return r.Stages[r.Stage]
		}
	}
	return 0
}

func (r *rolloutRow) availableAt() *int64 {
	if !r.active() {
		return nil
	}
	t, err := time.Parse(time.RFC3339, r.Started)
	if err != nil {
		return nil
	}
	ms := t.Add(time.Duration(r.Soak) * time.Hour).UnixMilli()
	return &ms
}

type rolloutItem struct {
	ID            int64  `json:"id"`
	FlagKey       string `json:"flagKey"`
	FlagName      string `json:"flagName"`
	Env           string `json:"env"`
	Variation     string `json:"variation"`
	Stages        []int  `json:"stages"`
	Stage         int    `json:"stage"`
	Percent       int    `json:"percent"`
	StageStarted  *int64 `json:"stageStartedAt"`
	AvailableAt   *int64 `json:"availableAt"`
	MinSoakHours  int    `json:"minSoakHours"`
	Status        string `json:"status"`
	PausedByGuard bool   `json:"pausedByGuard"`
	CreatedAt     *int64 `json:"createdAt"`
	EndedAt       *int64 `json:"endedAt"`
	Version       int64  `json:"version"`
}

func (r *rolloutRow) item() rolloutItem {
	return rolloutItem{ID: r.ID, FlagKey: r.FlagKey, FlagName: r.FlagName, Env: r.Env, Variation: r.Variation, Stages: r.Stages, Stage: r.Stage,
		Percent: r.percent(), StageStarted: moment(r.Started), AvailableAt: r.availableAt(), MinSoakHours: r.Soak, Status: r.Status,
		PausedByGuard: r.Guard, CreatedAt: moment(r.CreatedAt), EndedAt: moment(r.EndedAt), Version: r.Version}
}

// listRollouts: GET /api/rollouts (flag.read): every rollout, oldest stage start first.
func listRollouts(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT ` + rolloutColumns + ` FROM ` + rolloutFrom + ` ORDER BY r.stage_started_at,r.id`)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()
	items := []rolloutItem{}
	for rows.Next() {
		r, err := scanRollout(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, r.item())
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) loadRollout() (*rolloutRow, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	r, err := scanRollout(c.DB.QueryRow(`SELECT `+rolloutColumns+` FROM `+rolloutFrom+` WHERE r.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return r, err
}

// getRollout: GET /api/rollouts/{id} (flag.read): the card with its exposure and the health numbers.
func getRollout(c *Ctx) (any, error) {
	r, err := c.loadRollout()
	if err != nil {
		return nil, err
	}
	exposed, other, err := rolloutHealth(c.DB, r, c.Now())
	if err != nil {
		return nil, err
	}
	return map[string]any{"rollout": r.item(), "exposed": exposed, "unexposed": other, "guardWouldPause": guardReason(exposed, other)}, nil
}

// rolloutIn is the body of every rollout write; Version is the one the page read.
type rolloutIn struct {
	Version int64  `json:"version"`
	Force   bool   `json:"force"`
	Comment string `json:"comment"`
}

// writable opens a write: production needs flag.publish on top of the route's flag.write, a stale
// version is the conflict with the rollout as it is now.
func (c *Ctx) rolloutWrite(in *rolloutIn) (*rolloutRow, error) {
	r, err := c.loadRollout()
	if err != nil {
		return nil, err
	}
	if r.Env == "production" {
		if err := c.Require("flag.publish"); err != nil {
			return nil, err
		}
	}
	if err := c.Decode(in); err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != r.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: r.item(),
			Message: c.Say("Someone else changed this rollout. It is now shown as it is saved. Look at it before you try again.", "Noen andre har endret denne utrullingen. Den vises nå slik den er lagret. Se på den før du prøver igjen.")}
	}
	return r, nil
}

func (c *Ctx) badState(r *rolloutRow, code, en, nb string) error {
	return &Problem{Status: 409, Code: code, Fields: map[string]string{}, Current: r.item(), Message: c.Say(en, nb)}
}

// serveFor is what the fallthrough serves at a percentage: the rolled-out variation against the
// variation served otherwise (the off variation, or the first one that is not the rolled-out).
func serveFor(f *flagRow, e flagEnv, variation string, percent int) flagServe {
	other := e.OffVariation
	if other == variation {
		for _, v := range f.Variations {
			if v.Key != variation {
				other = v.Key
				break
			}
		}
	}
	switch {
	case percent >= 100:
		return flagServe{Variation: variation}
	case percent <= 0:
		return flagServe{Variation: other}
	}
	return flagServe{Rollout: []flagWeight{{variation, percent}, {other, 100 - percent}}}
}

// setFallthrough writes the fallthrough of the rollout's environment as a new flag version.
func (c *Ctx) setFallthrough(r *rolloutRow, percent int, action, summary string) error {
	f, err := scanFlag(c.DB.QueryRow(`SELECT `+flagColumns+` FROM `+flagFrom+` WHERE f.id=?`, r.FlagID))
	if err != nil {
		return err
	}
	e, version, _, err := loadEnv(c.DB, r.FlagID, r.Env)
	if err != nil {
		return err
	}
	e.Fallthrough = serveFor(f, e, r.Variation, percent)
	_, err = c.storeEnv(f, r.Env, e, version, "Rollout: "+itoa(int64(percent))+" %", action, summary)
	return err
}

func (c *Ctx) saveRollout(r *rolloutRow, status string, stage int, startStage bool, guard bool, action, summary string) (any, error) {
	now := stamp(c.Now())
	started, ended := r.Started, any(nil)
	if startStage {
		started = now
	}
	if status == "completed" || status == "rolledBack" {
		ended = now
	}
	res, err := c.DB.Exec(`UPDATE rollouts SET status=?,stage=?,stage_started_at=?,paused_by_guard=?,ended_at=COALESCE(?,ended_at),version=version+1 WHERE id=? AND version=?`,
		status, stage, started, boolInt(guard), ended, r.ID, r.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.badState(r, "conflict", "Someone else changed this rollout. It is now shown as it is saved. Look at it before you try again.", "Noen andre har endret denne utrullingen. Den vises nå slik den er lagret. Se på den før du prøver igjen.")
	}
	if err := c.audit(action, "rollout", r.ID, summary, map[string]any{"flag": r.FlagKey, "env": r.Env, "stage": stage, "status": status}); err != nil {
		return nil, err
	}
	next, err := scanRollout(c.DB.QueryRow(`SELECT `+rolloutColumns+` FROM `+rolloutFrom+` WHERE r.id=?`, r.ID))
	if err != nil {
		return nil, err
	}
	return map[string]any{"rollout": next.item()}, nil
}

// createRollout: POST /api/rollouts (flag.write; production also flag.publish): a draft.
func createRollout(c *Ctx) (any, error) {
	var in struct {
		FlagKey      string `json:"flagKey"`
		Env          string `json:"env"`
		Variation    string `json:"variation"`
		Stages       []int  `json:"stages"`
		MinSoakHours *int   `json:"minSoakHours"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if !oneOf(in.Env, flagEnvNames) {
		return nil, c.Invalid("env", "Choose an environment.", "Velg et miljø.")
	}
	if in.Env == "production" {
		if err := c.Require("flag.publish"); err != nil {
			return nil, err
		}
	}
	f, err := c.loadFlag(strings.TrimSpace(in.FlagKey))
	if err != nil {
		return nil, c.Invalid("flagKey", "This flag does not exist.", "Dette flagget finnes ikke.")
	}
	if f.Archived != "" {
		return nil, c.Fail(409, "flagArchived", "This flag is archived. Restore it before rolling it out.", "Dette flagget er arkivert. Gjenopprett det før du ruller det ut.")
	}
	e, _, _, err := loadEnv(c.DB, f.ID, in.Env)
	if err != nil {
		return nil, err
	}
	v := c.Fields()
	known := false
	for _, x := range f.Variations {
		known = known || x.Key == in.Variation
	}
	if !known || in.Variation == e.OffVariation {
		v.Add("variation", "Choose the variation to roll out: one that is not the off variation.", "Velg varianten som skal rulles ut: en som ikke er av-varianten.")
	}
	stages := in.Stages
	if len(stages) == 0 {
		stages = defaultStages
	}
	prev := 0
	for _, s := range stages {
		if s <= prev || s > 100 {
			v.Add("stages", "Stages are whole percentages in rising order, up to 100.", "Trinnene er hele prosent i stigende rekkefølge, opptil 100.")
			break
		}
		prev = s
	}
	if len(stages) > 8 || stages[len(stages)-1] != 100 {
		v.Add("stages", "At most 8 stages, and the last one is 100 %.", "Høyst 8 trinn, og det siste er 100 %.")
	}
	soak := 24
	if in.MinSoakHours != nil {
		soak = *in.MinSoakHours
	}
	if soak < 0 || soak > 720 {
		v.Add("minSoakHours", "From 0 to 720 hours.", "Fra 0 til 720 timer.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	var open int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM rollouts WHERE flag_id=? AND env=? AND status IN ('draft','running','paused')`, f.ID, in.Env).Scan(&open); err != nil {
		return nil, err
	}
	if open > 0 {
		return nil, c.Fail(409, "rolloutExists", "This flag already has a rollout in this environment.", "Dette flagget har allerede en utrulling i dette miljøet.")
	}
	raw, _ := json.Marshal(stages)
	now := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO rollouts(flag_id,env,variation,stages,stage,stage_started_at,min_soak_hours,status,created_at) VALUES(?,?,?,?,-1,?,?,'draft',?)`,
		f.ID, in.Env, in.Variation, string(raw), now, soak, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("rollout.create", "rollout", id, c.User.Name+" planned a rollout of "+f.Key+" in "+in.Env, map[string]any{"flag": f.Key, "env": in.Env, "stages": stages}); err != nil {
		return nil, err
	}
	r, err := scanRollout(c.DB.QueryRow(`SELECT `+rolloutColumns+` FROM `+rolloutFrom+` WHERE r.id=?`, id))
	if err != nil {
		return nil, err
	}
	c.Status = 201
	return map[string]any{"rollout": r.item()}, nil
}

// advanceRollout: POST /api/rollouts/{id}/advance (flag.write): a draft starts at its first stage;
// a running rollout moves one stage, but only when the soak time has passed. `force` with a comment
// (and flag.publish) moves it early.
func advanceRollout(c *Ctx) (any, error) {
	var in rolloutIn
	r, err := c.rolloutWrite(&in)
	if err != nil {
		return nil, err
	}
	switch r.Status {
	case "draft":
		if err := c.setFallthrough(r, r.Stages[0], "rollout.advance", c.User.Name+" started the rollout of "+r.FlagKey+" at "+itoa(int64(r.Stages[0]))+" %"); err != nil {
			return nil, err
		}
		return c.saveRollout(r, "running", 0, true, false, "rollout.advance", c.User.Name+" started the rollout of "+r.FlagKey+" in "+r.Env)
	case "running":
	case "paused":
		return nil, c.badState(r, "rolloutPaused", "This rollout is paused. Resume it first.", "Denne utrullingen er satt på pause. Gjenoppta den først.")
	default:
		return nil, c.badState(r, "rolloutEnded", "This rollout has ended.", "Denne utrullingen er avsluttet.")
	}
	if r.Stage >= len(r.Stages)-1 {
		return nil, c.badState(r, "lastStage", "The rollout is at its last stage. Complete it.", "Utrullingen er på siste trinn. Fullfør den.")
	}
	if at := r.availableAt(); at != nil && c.Now().UnixMilli() < *at {
		if !in.Force {
			when := time.UnixMilli(*at).UTC().Format("2006-01-02 15:04") + " UTC"
			return nil, &Problem{Status: 409, Code: "soakNotElapsed", Fields: map[string]string{}, Current: map[string]any{"availableAt": *at, "rollout": r.item()},
				Message: c.Say("The rollout has not soaked long enough at this stage. It can move on at "+when+".", "Utrullingen har ikke stått lenge nok på dette trinnet. Den kan gå videre "+when+".")}
		}
		if err := c.Require("flag.publish"); err != nil {
			return nil, err
		}
		if n := utf8.RuneCountInString(strings.TrimSpace(in.Comment)); n < 5 || n > 500 {
			return nil, c.Invalid("comment", "Moving early needs a comment of 5 to 500 characters.", "Å gå videre før tiden krever en kommentar på 5 til 500 tegn.")
		}
	}
	next := r.Stage + 1
	summary := c.User.Name + " moved the rollout of " + r.FlagKey + " to " + itoa(int64(r.Stages[next])) + " % in " + r.Env
	if err := c.setFallthrough(r, r.Stages[next], "rollout.advance", summary); err != nil {
		return nil, err
	}
	return c.saveRollout(r, "running", next, true, false, "rollout.advance", summary)
}

// completeRollout: POST /api/rollouts/{id}/complete (flag.write): from the last stage, everyone gets it.
func completeRollout(c *Ctx) (any, error) {
	var in rolloutIn
	r, err := c.rolloutWrite(&in)
	if err != nil {
		return nil, err
	}
	if r.Status != "running" || r.Stage != len(r.Stages)-1 {
		return nil, c.badState(r, "notLastStage", "Only a running rollout at its last stage can be completed.", "Bare en kjørende utrulling på siste trinn kan fullføres.")
	}
	summary := c.User.Name + " completed the rollout of " + r.FlagKey + " in " + r.Env
	if err := c.setFallthrough(r, 100, "rollout.complete", summary); err != nil {
		return nil, err
	}
	return c.saveRollout(r, "completed", r.Stage, false, false, "rollout.complete", summary)
}

// pauseRollout: POST /api/rollouts/{id}/pause (flag.write). The exposure stays as it is.
func pauseRollout(c *Ctx) (any, error) {
	var in rolloutIn
	r, err := c.rolloutWrite(&in)
	if err != nil {
		return nil, err
	}
	if r.Status != "running" {
		return nil, c.badState(r, "notRunning", "Only a running rollout can be paused.", "Bare en kjørende utrulling kan settes på pause.")
	}
	return c.saveRollout(r, "paused", r.Stage, false, false, "rollout.pause", c.User.Name+" paused the rollout of "+r.FlagKey+" in "+r.Env)
}

// resumeRollout: POST /api/rollouts/{id}/resume (flag.write). The soak time starts again.
func resumeRollout(c *Ctx) (any, error) {
	var in rolloutIn
	r, err := c.rolloutWrite(&in)
	if err != nil {
		return nil, err
	}
	if r.Status != "paused" {
		return nil, c.badState(r, "notPaused", "Only a paused rollout can be resumed.", "Bare en utrulling på pause kan gjenopptas.")
	}
	return c.saveRollout(r, "running", r.Stage, true, false, "rollout.resume", c.User.Name+" resumed the rollout of "+r.FlagKey+" in "+r.Env)
}

// rollbackRollout: POST /api/rollouts/{id}/rollback (flag.write): back to 0 %. A draft is only cancelled.
func rollbackRollout(c *Ctx) (any, error) {
	var in rolloutIn
	r, err := c.rolloutWrite(&in)
	if err != nil {
		return nil, err
	}
	if r.ended() {
		return nil, c.badState(r, "rolloutEnded", "This rollout has ended.", "Denne utrullingen er avsluttet.")
	}
	summary := c.User.Name + " rolled back " + r.FlagKey + " in " + r.Env
	if r.active() {
		if err := c.setFallthrough(r, 0, "rollout.rollback", summary); err != nil {
			return nil, err
		}
	}
	return c.saveRollout(r, "rolledBack", r.Stage, false, false, "rollout.rollback", summary)
}

// rolloutOwns is the check of the environment PUT: while a rollout runs or is paused, the
// fallthrough is its own.
func (c *Ctx) rolloutOwns(flagID int64, env string, stored, drafted flagServe) error {
	var n int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM rollouts WHERE flag_id=? AND env=? AND status IN ('running','paused')`, flagID, env).Scan(&n); err != nil || n == 0 {
		return err
	}
	a, _ := json.Marshal(stored)
	b, _ := json.Marshal(drafted)
	if string(a) == string(b) {
		return nil
	}
	return c.Fail(409, "rolloutOwnsFallthrough", "A rollout manages the fallthrough of this environment. Pause or end the rollout to change it.", "En utrulling styrer fallthrough i dette miljøet. Sett utrullingen på pause eller avslutt den for å endre den.")
}

// activeRolloutOf names the active rollout of an environment for the flag editor, 0 when there is none.
func activeRolloutOf(db DB, flagID int64, env string) (id int64, status string) {
	_ = db.QueryRow(`SELECT id,status FROM rollouts WHERE flag_id=? AND env=? AND status IN ('running','paused') ORDER BY id DESC LIMIT 1`, flagID, env).Scan(&id, &status)
	return
}
