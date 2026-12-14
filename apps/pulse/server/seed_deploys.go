package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"sort"
	"time"
)

type seedDeploy struct {
	service    string
	at         time.Time
	author     int64
	rolledBack bool
	note       string
	sha        string
}

var deployNotes = []string{"", "", "", "Config change only", "Bump of a shared library", "Fixes the retry loop", "Behind a feature flag, off by default",
	"Schema change, backwards compatible", "Cache warm-up added", "Reverts the timeout change of last week", "Dependency security update"}

// scriptedDeploys are the four deploys the last 24 hours of the demo hang on (plan 3.4): each is
// followed within minutes by the episode that the telemetry slice seeds for that service.
var scriptedDeploys = []struct {
	service string
	before  time.Duration
	note    string
}{
	{"search", 5*time.Hour + 35*time.Minute, "Index rebuild now runs on the hour"},
	{"invoicing", 3*time.Hour + 8*time.Minute, "New PDF renderer"},
	{"image-proxy", 52 * time.Minute, "Switch to the new resize library"},
	{"shipping", 37 * time.Minute, "Carrier rates fetched in parallel"},
}

// seedDeploys writes size.deploys deploys, working hours only and fewer on Fridays and weekends, in
// time order so that ids follow time. Version tags count up per service.
func seedDeploys(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize, services []seedService, ids map[string]int64) error {
	teamOf := map[string]string{}
	for _, s := range services {
		teamOf[s.key] = s.team
	}
	byTeam := map[string][]int64{}
	var anyone []int64
	rows, err := tx.Query(`SELECT t.key,u.id FROM users u JOIN team_members m ON m.user_id=u.id JOIN teams t ON t.id=m.team_id
 WHERE u.active=1 AND u.role IN('admin','lead','engineer') ORDER BY t.key,u.id`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var k string
		var id int64
		if err = rows.Scan(&k, &id); err != nil {
			rows.Close()
			return err
		}
		byTeam[k] = append(byTeam[k], id)
	}
	rows.Close()
	rows, err = tx.Query(`SELECT id FROM users WHERE active=1 AND role IN('admin','lead','engineer') ORDER BY id`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		anyone = append(anyone, id)
	}
	rows.Close()
	author := func(service string) int64 {
		pool := byTeam[teamOf[service]]
		if len(pool) == 0 {
			pool = anyone
		}
		return pool[rng.IntN(len(pool))]
	}

	// Deploys go to services that ship code; third parties do not deploy through us.
	var targets []string
	var cum []int
	total := 0
	for _, s := range services {
		w := 0
		switch {
		case s.kind == "external":
		case s.kind != "service":
			w = 2
		case s.tier == 1:
			w = 6
		case s.tier == 2:
			w = 4
		default:
			w = 2
		}
		if w > 0 {
			total += w
			targets = append(targets, s.key)
			cum = append(cum, total)
		}
	}
	days := 730
	if size.name != "full" {
		days = 30
	}
	var all []seedDeploy
	for _, d := range scriptedDeploys {
		if _, ok := ids[d.service]; ok {
			all = append(all, seedDeploy{service: d.service, at: now.Add(-d.before), author: author(d.service), note: d.note, sha: fmt.Sprintf("%07x", rng.Uint64()>>36)})
		}
	}
	midnight := now.Truncate(24 * time.Hour)
	for len(all) < size.deploys {
		day := midnight.AddDate(0, 0, -rng.IntN(days))
		switch day.Weekday() {
		case time.Saturday, time.Sunday:
			if rng.IntN(100) >= 4 {
				continue
			}
		case time.Friday:
			if rng.IntN(100) >= 55 {
				continue
			}
		}
		at := day.Add(time.Duration(7+rng.IntN(9))*time.Hour + time.Duration(rng.IntN(60))*time.Minute + time.Duration(rng.IntN(60))*time.Second)
		if !at.Before(now) {
			continue
		}
		pick := rng.IntN(total)
		svc := targets[sort.SearchInts(cum, pick+1)]
		all = append(all, seedDeploy{service: svc, at: at, author: author(svc), note: deployNotes[rng.IntN(len(deployNotes))], sha: fmt.Sprintf("%07x", rng.Uint64()>>36)})
	}
	sort.SliceStable(all, func(i, j int) bool { return all[i].at.Before(all[j].at) })

	type counter struct{ major, minor, patch int }
	versions := map[string]*counter{}
	for i, s := range services {
		versions[s.key] = &counter{1 + i%3, 10 + (i*7)%20, 0}
	}
	stmt, err := tx.Prepare(`INSERT INTO deploys(id,service_id,version_tag,commit_sha,author_id,at,status,note,rolled_back_at,rolled_back_by) VALUES(?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for i, d := range all {
		v := versions[d.service]
		if rng.IntN(10) < 2 {
			v.minor, v.patch = v.minor+1, 0
		} else {
			v.patch++
		}
		status := "succeeded"
		var rbAt, rbBy any
		isScripted := false
		for _, sd := range scriptedDeploys {
			if sd.service == d.service && d.at.Equal(now.Add(-sd.before)) {
				isScripted = true
			}
		}
		if i%29 == 7 && !isScripted {
			status = "rolled_back"
			end := d.at.Add(time.Duration(10+rng.IntN(60)) * time.Minute)
			if end.After(now) {
				end = now
			}
			rbAt, rbBy = stamp(end), author(d.service)
		}
		if _, err = stmt.Exec(i+1, ids[d.service], fmt.Sprintf("v%d.%d.%d", v.major, v.minor, v.patch), d.sha, d.author, stamp(d.at), status, d.note, rbAt, rbBy); err != nil {
			return err
		}
	}
	return nil
}
