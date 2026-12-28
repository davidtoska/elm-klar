package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Area 11 of the seed (plan 3.4): postmortems of the resolved SEV1-2 incidents, newest first and at most
// 180. The newest resolved incident has none, so there is one to start. The two newest documents are a
// review waiting for Marcus Lindqvist and a draft of Aisha Rahman; the others are published. The first
// action item in the list was due yesterday.

const maxSeedPostmortems = 180

type postmortemStory struct{ summary, root, trigger, resolution, well, badly string }

// writtenStories are the hand-written ones, by incident title.
var writtenStories = map[string]postmortemStory{
	"Orders database saturated, checkout slow": {
		"The orders database ran at full CPU and checkout became slow. Customers could still pay, but one in eight gave up waiting.",
		"A report query without an index ran every minute and read the whole order table. It was harmless until the table no longer fitted in memory.",
		"The nightly archive job was paused for a week, and the table grew past the memory of the primary.",
		"We stopped the report, added the index it needed, and started the archive job again.",
		"The alert came before the first support ticket. The runbook had the right query to find the slow statement.",
		"Nobody was told that the archive job was paused. We spent ten minutes on the wrong database."},
	"Checkout takes over ten seconds to respond": {
		"Checkout answered in more than ten seconds because every request waited for the pricing service.",
		"The client of the pricing service had no limit on waiting requests. One slow instance held all of its connections.",
		"A pricing instance came back from a restart with a cold cache.",
		"We took the slow instance out and set a two second limit on the pricing call, with the last known price as the fallback.",
		"The trace showed the waiting call at once.",
		"The fallback existed in the code but had never been switched on in production."},
	"Storefront returns the maintenance page": {
		"Every visitor saw the maintenance page. The shop itself was healthy all the time.",
		"The gateway reads the maintenance switch from the shared configuration. A change for the test environment was written to production.",
		"A configuration change was applied by hand with the wrong profile selected.",
		"We set the switch back and restarted the gateway, which reads it only at start.",
		"The status page was updated within four minutes.",
		"The health check of the gateway was green, because the maintenance page answers 200."},
	"Customers cannot sign in with BankID": {
		"Sign-in with BankID failed for all customers. Those already signed in were not affected.",
		"The certificate we use towards the provider expired. The renewal had been ordered but never installed.",
		"The certificate passed its last valid day at midnight UTC.",
		"We installed the renewed certificate and restarted the gateway one instance at a time.",
		"Support had a prepared answer that sent customers to sign-in by email.",
		"The reminder went to a person who had left the team."},
	"Card payments failing with acquirer timeouts": {
		"Card payments failed for nine hours in waves. About one payment in five had to be tried again.",
		"The acquirer moved traffic to a data centre that could not take the load. We had no second route for card payments.",
		"Planned work at the acquirer that we had not been told about.",
		"The acquirer moved the traffic back. We retried the payments that had timed out, and none were charged twice.",
		"The idempotency key did its job: no customer paid twice.",
		"We had no agreed contact at the acquirer outside office hours."},
}

var storyVariants = []postmortemStory{
	{"Requests to %s failed after a release and recovered when it was rolled back.", "The new version read a field that older records do not have.", "The release went to all instances at once.", "We rolled the release back and shipped a fix the next day.", "The rollback took under two minutes.", "The tests had only new records."},
	{"%s ran out of capacity during the evening peak.", "The limit on instances was set for last year's traffic.", "A campaign started without notice to the team.", "We raised the limit and added two instances.", "Autoscaling worked up to the limit.", "Nobody watched the distance to the limit."},
	{"%s was slow because a service behind it was slow.", "Calls to the dependency had no time limit, so the queue grew.", "The dependency lost one of three instances.", "The instance was replaced and the queue emptied.", "The dependency tree pointed at the right team.", "Two teams looked at the same graph without talking."},
	{"%s lost its connection to a supplier.", "The supplier had an outage. We depend on them without a fallback.", "An outage at the supplier.", "The supplier fixed it. We replayed the failed calls.", "The replay tool was ready.", "The supplier's status page was green the whole time."},
	{"%s rejected valid requests for a while.", "A setting was changed in one environment and copied to the wrong one.", "A configuration change without review.", "We set the old value back.", "The audit log showed the change right away.", "Settings can still be changed without a review."},
	{"Memory in %s grew until the instances restarted.", "A cache had no upper size.", "A new kind of request filled the cache with unique keys.", "We gave the cache a limit.", "Restarts were spread out, so some instances always answered.", "The memory graph had been climbing for days."},
	{"Background jobs of %s stood still.", "One poisoned message was retried for ever at the head of the queue.", "A message with an empty address.", "We moved the message aside and the queue ran again.", "No message was lost.", "The alert watched the number of workers, not the age of the oldest job."},
	{"%s answered with old data.", "The job that refreshes the read copy had stopped without an error.", "The job's host was replaced.", "We started the job by hand and moved it to the scheduler.", "The data itself was correct at the source.", "Customers noticed before we did."},
	{"%s could not reach its database for a short while.", "The failover worked, but the service kept its old connections.", "The database moved to its standby.", "A restart made new connections.", "The failover itself took eleven seconds.", "The service should do this by itself."},
	{"%s logged errors for one customer group.", "Names with an apostrophe broke a query.", "A batch import with such names.", "We escaped the value and ran the import again.", "The error group had one clear stack trace.", "The input was never tested with such names."},
	{"%s was overloaded by its own retries.", "Every failed call was tried five times at once, with no pause.", "A few seconds of network loss.", "We turned retries off, waited, and turned them on again with a pause.", "The switch for retries existed.", "The retries made a short fault long."},
	{"Certificates of %s were not accepted by some clients.", "The new chain missed an intermediate certificate.", "The yearly renewal.", "We installed the full chain.", "The old certificate was still valid, so we could go back.", "Nobody checked with an older client."},
}

var itemTitles = []string{
	"Alert on the age of the oldest job", "Add a time limit to outgoing calls", "Require review for configuration changes", "Test with records from last year",
	"Write a runbook for this failure", "Release to one instance first", "Agree on a contact with the supplier", "Add the missing index in all environments",
	"Show the distance to the instance limit on the dashboard", "Rehearse the rollback with the whole team", "Give the cache an upper size", "Renew certificates 30 days ahead",
}

type seedPM struct {
	id, author                    int64
	number                        int
	title, service, cause, opened string
	acked, mitigated, resolved    sql.NullString
	impact                        bool
}

func seedPostmortems(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	userID := func(name string) (id int64) {
		_ = tx.QueryRow(`SELECT id FROM users WHERE name=?`, name).Scan(&id)
		return
	}
	marcus, aisha, emma := userID("Marcus Lindqvist"), userID("Aisha Rahman"), userID("Emma Nygård")
	var crew []int64
	rows, err := tx.Query(`SELECT id FROM users WHERE active=1 AND role IN('engineer','lead') ORDER BY id`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		crew = append(crew, id)
	}
	rows.Close()
	if marcus == 0 || aisha == 0 || len(crew) < 2 {
		return nil // a database without the demo people
	}
	rows, err = tx.Query(`SELECT i.id,i.number,i.title,s.name,COALESCE(e.cause,''),i.opened_at,i.acked_at,i.mitigated_at,i.resolved_at,i.customer_impact,
COALESCE((SELECT m.user_id FROM team_members m JOIN users u ON u.id=m.user_id WHERE m.team_id=s.team_id AND u.active=1 AND u.role IN('engineer','lead') ORDER BY (m.user_id*7+i.number)%13,m.user_id LIMIT 1),?)
FROM incidents i JOIN services s ON s.id=i.service_id LEFT JOIN fault_episodes e ON e.id=i.episode_id
WHERE i.severity IN('sev1','sev2') AND i.status='resolved' AND i.merged_into_id IS NULL
ORDER BY i.resolved_at DESC,i.id DESC LIMIT ? OFFSET 1`, aisha, maxSeedPostmortems)
	if err != nil {
		return err
	}
	var list []seedPM
	for rows.Next() {
		var p seedPM
		if err = rows.Scan(&p.id, &p.number, &p.title, &p.service, &p.cause, &p.opened, &p.acked, &p.mitigated, &p.resolved, &p.impact, &p.author); err != nil {
			rows.Close()
			return err
		}
		list = append(list, p)
	}
	rows.Close()
	causes := map[string]string{"deploy": "deploy", "capacity": "capacity", "dependency": "dependency", "external": "external"}
	for i, p := range list {
		status, author := "published", p.author
		switch i {
		case 0:
			status, author = "in_review", aisha
		case 1:
			status, author = "draft", aisha
		}
		cause := causes[p.cause]
		if cause == "" {
			cause = []string{"config", "unknown", "deploy", "capacity"}[rng.IntN(4)]
		}
		story, ok := writtenStories[p.title]
		if !ok {
			story = storyVariants[rng.IntN(len(storyVariants))]
			story.summary = fmt.Sprintf(story.summary, p.service)
		}
		closed := parseStamp(p.resolved.String)
		done := closed.Add(time.Duration(30+rng.IntN(90)) * time.Hour)
		var published any
		if status == "published" {
			if done.After(now) {
				done = now.Add(-time.Hour)
			}
			published = stamp(done)
		}
		res, err := tx.Exec(`INSERT INTO postmortems(incident_id,status,body_md,root_cause,author_id,published_at) VALUES(?,?,?,?,?,?)`, p.id, status, seedDocument(p, story), cause, author, published)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		reviewer := crew[rng.IntN(len(crew))]
		if reviewer == author {
			reviewer = marcus
		}
		if reviewer == author {
			reviewer = aisha
		}
		switch status {
		case "in_review":
			reviewer = marcus
			if _, err = tx.Exec(`INSERT INTO postmortem_reviews(postmortem_id,user_id,decision,at) VALUES(?,?,'pending',?)`, id, marcus, stamp(now.Add(-20*time.Hour))); err != nil {
				return err
			}
			if _, err = tx.Exec(`INSERT INTO postmortem_comments(postmortem_id,author_id,body_md,at) VALUES(?,?,?,?)`, id, emma, "Can we say how many customers this touched? Support will be asked.", stamp(now.Add(-18*time.Hour))); err != nil {
				return err
			}
			// The seed's first notice: every other one is written later, at the seed's own now (an error that came back).
			if err = klar.Notify(tx, now.Add(-20*time.Hour), klar.Notification{Kind: "postmortem.review", Entity: "postmortem", EntityID: id,
				Params: map[string]any{"incident": incidentLabel(int64(p.number)), "postmortem": p.title}}, marcus); err != nil {
				return err
			}
		case "published":
			if _, err = tx.Exec(`INSERT INTO postmortem_reviews(postmortem_id,user_id,decision,at) VALUES(?,?,'approved',?)`, id, reviewer, published); err != nil {
				return err
			}
			if rng.IntN(3) == 0 {
				if _, err = tx.Exec(`INSERT INTO postmortem_comments(postmortem_id,author_id,body_md,at,resolved) VALUES(?,?,'Clear and short. I moved one line of the timeline.',?,1)`, id, reviewer, stamp(done.Add(-time.Hour))); err != nil {
					return err
				}
			}
			if _, err = tx.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary) SELECT ?,id,name,'postmortem.publish','postmortem',?,name||' published the postmortem of '||? FROM users WHERE id=?`,
				published, fmtID(id), incidentLabel(int64(p.number)), marcus); err != nil {
				return err
			}
		}
		if err = seedItems(tx, rng, now, i, id, p, crew, aisha); err != nil {
			return err
		}
	}
	return nil
}

func seedDocument(p seedPM, s postmortemStory) string {
	opened := parseStamp(p.opened)
	after := func(t sql.NullString) string {
		return spellSeconds(int64(parseStamp(t.String).Sub(opened).Seconds()), false)
	}
	var sb strings.Builder
	section := func(title, body string) { fmt.Fprintf(&sb, "## %s\n\n%s\n\n", title, body) }
	section("Summary", s.summary)
	affected := "no"
	if p.impact {
		affected = "yes"
	}
	impact := "- Duration: " + after(p.resolved)
	table := "| Time (UTC) | What happened |\n| --- | --- |\n| " + opened.Format("02.01 15:04") + " | The incident opened |\n"
	for _, step := range []struct {
		at         sql.NullString
		label, row string
	}{{p.acked, "Time to acknowledge", "Somebody took it"}, {p.mitigated, "Time to mitigate", "Customers no longer noticed it"}, {p.resolved, "", "Resolved"}} {
		if !step.at.Valid {
			continue
		}
		if step.label != "" {
			impact += "\n- " + step.label + ": " + after(step.at)
		}
		table += "| " + parseStamp(step.at.String).Format("02.01 15:04") + " | " + step.row + " |\n"
	}
	section("Impact", impact+"\n- Affected service: "+p.service+"\n- Customers affected: "+affected)
	section("Timeline", strings.TrimSpace(table))
	section("Root cause", s.root)
	section("Trigger", s.trigger)
	section("Resolution", s.resolution)
	section("What went well", s.well)
	section("What went badly", s.badly)
	return strings.TrimSpace(sb.String()) + "\n"
}

// seedItems writes two to five action items per postmortem. The newest ones hold what the screens need:
// an item due yesterday, one due in three days, one that will not be done.
func seedItems(tx *sql.Tx, rng *rand.Rand, now time.Time, i int, postmortem int64, p seedPM, crew []int64, aisha int64) error {
	day := func(n int) string { return now.AddDate(0, 0, n).Format("2006-01-02") }
	closed := parseStamp(p.resolved.String)
	first := rng.IntN(len(itemTitles))
	for n, count := 0, 2+rng.IntN(4); n < count; n++ {
		owner, due, status := crew[rng.IntN(len(crew))], closed.AddDate(0, 0, 14+rng.IntN(45)).Format("2006-01-02"), "done"
		priority := itemPriorities[rng.IntN(3)]
		var reason, done any
		switch {
		case i == 0 && n == 0:
			owner, due, status, priority = aisha, day(-1), "open", "high"
		case i == 0 && n == 1:
			owner, due, status = aisha, day(3), "open"
		case i < 6 || rng.IntN(12) == 0:
			status = "open"
			if due < day(-20) {
				due = day(rng.IntN(60) - 12)
			}
		case rng.IntN(12) == 0:
			status, reason = "wontfix", "The service is replaced this year, so the work would be thrown away."
		}
		if status != "open" {
			at := closed.Add(time.Duration(48+rng.IntN(900)) * time.Hour)
			if at.After(now) {
				at = now.Add(-2 * time.Hour)
			}
			done = stamp(at)
		}
		if _, err := tx.Exec(`INSERT INTO action_items(postmortem_id,incident_id,title,owner_id,due,priority,status,reason,done_at) VALUES(?,?,?,?,?,?,?,?,?)`,
			postmortem, p.id, itemTitles[(first+n)%len(itemTitles)], owner, due, priority, status, reason, done); err != nil {
			return err
		}
	}
	return nil
}
