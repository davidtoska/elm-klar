package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"math/rand/v2"
	"strconv"
	"strings"
	"time"
)

// Demo sign-in personas. The passwords are documented in README.md; only these users can sign in.
var demoUsers = []struct{ Name, Email, Role, Team, Password string }{
	{"Ada Admin", "ada@northwind.test", roleAdmin, "Platform", "admin-demo-pass"},
	{"Ivar Admin", "ivar@northwind.test", roleAdmin, "Platform", "admin-demo-pass"},
	{"Rita Responder", "rita@northwind.test", roleResponder, "Payments", "responder-demo-pass"},
	{"Ola Responder", "ola@northwind.test", roleResponder, "Storefront", "responder-demo-pass"},
	{"Vera Viewer", "vera@northwind.test", roleViewer, "Support", "viewer-demo-pass"},
}

var otherResponders = []struct{ Name, Team string }{
	{"Kari Nordmann", "Platform"}, {"Lars Moen", "Payments"}, {"Marte Dahl", "Storefront"}, {"Nils Foss", "Search"},
	{"Oda Berg", "Platform"}, {"Per Haugen", "Payments"}, {"Tora Lund", "Storefront"}, {"Sindre Vik", "Search"},
}

type serviceSeed struct {
	Key, Name, Team, About string
	Tier                   int
	Weight                 int // share of the log lines
	Load                   float64
}

var serviceSeeds = []serviceSeed{
	{"gateway", "API Gateway", "Platform", "Edge routing, rate limits and TLS.", 1, 30, 1.0},
	{"checkout", "Checkout", "Storefront", "Cart, order placement and totals.", 1, 14, 0.7},
	{"payments", "Payments", "Payments", "Card and invoice payment processing.", 1, 10, 0.5},
	{"search", "Search", "Search", "Product search and suggestions.", 2, 16, 0.9},
	{"catalog", "Catalog", "Storefront", "Products, prices and stock.", 2, 12, 0.8},
	{"auth", "Authentication", "Platform", "Sign-in, sessions and tokens.", 1, 8, 0.6},
	{"notifications", "Notifications", "Platform", "E-mail and push delivery.", 3, 6, 0.3},
	{"reports", "Reports", "Platform", "Batch reports and exports.", 3, 4, 0.2},
}

type metricSeed struct {
	Name, Unit string
	Base, Amp  float64
}

var metricSeeds = []metricSeed{
	{"cpu_percent", "%", 38, 18},
	{"memory_percent", "%", 55, 8},
	{"latency_p95_ms", "ms", 240, 90},
	{"requests_per_sec", "req/s", 420, 260},
	{"error_rate_percent", "%", 0.6, 0.4},
}

var logLevels = []string{"debug", "info", "warn", "error", "fatal"}

var infoMessages = []string{
	"request completed", "cache hit for key", "session refreshed", "order placed", "payment authorised", "index segment merged",
	"config reloaded", "health check passed", "job finished", "email queued", "token issued", "stock level updated",
}
var warnMessages = []string{
	"slow query detected", "retrying upstream call", "cache miss ratio above target", "queue depth rising", "certificate expires soon",
	"connection pool nearly exhausted", "deprecated endpoint used",
}
var errorMessages = []string{
	"upstream timeout", "payment declined by issuer", "database connection reset", "failed to render template", "invalid signature on webhook",
	"unhandled exception in handler", "deadline exceeded while reading body", "disk quota exceeded for export",
}
var fatalMessages = []string{"out of memory, restarting worker", "lost leadership, shutting down", "cannot open database file"}
var debugMessages = []string{"entering handler", "leaving handler", "decoded request body", "sql statement prepared", "feature flag evaluated", "span started"}
var paths = []string{"/api/cart", "/api/orders", "/api/search", "/api/products", "/api/login", "/api/pay", "/api/export", "/healthz", "/api/notify", "/api/stock"}
var statusPool = []int{200, 200, 200, 200, 200, 201, 204, 301, 304, 400, 401, 404, 429}

type seedConfig struct {
	Logs   int
	Days   int // days of metric samples (7 in the demo)
	Anchor time.Time
}

// fullSeed is the demo: one million log lines for the week up to now.
func fullSeed() seedConfig {
	return seedConfig{Logs: 1_000_000, Days: 7, Anchor: time.Now().UTC().Truncate(time.Hour)}
}

func rfc(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// seed fills an empty database with a deterministic platform team. The same configuration
// always produces the same rows.
func (s *Store) seed(cfg seedConfig) error {
	var n int
	if err := s.db.QueryRow(`SELECT count(*) FROM services`).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return nil
	}
	rng := rand.New(rand.NewPCG(20261214, 13))
	anchor := cfg.Anchor
	// The bulk load runs without fsync (the pool has one connection, so the pragma holds for the
	// whole seed) and builds the log indexes once at the end instead of updating them per row.
	if _, err := s.db.Exec(`PRAGMA synchronous=OFF`); err != nil {
		return err
	}
	defer s.db.Exec(`PRAGMA synchronous=NORMAL`)
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, name := range logIndexes {
		if _, err = tx.Exec(`DROP INDEX IF EXISTS ` + name[0]); err != nil {
			return err
		}
	}
	exec := func(q string, args ...any) int64 {
		if err != nil {
			return 0
		}
		var res sql.Result
		res, err = tx.Exec(q, args...)
		if err != nil {
			err = fmt.Errorf("%s: %w", q[:min(len(q), 40)], err)
			return 0
		}
		id, _ := res.LastInsertId()
		return id
	}
	stamp := rfc(anchor)

	// Users
	userIDs := map[string]int64{}
	var people []int64
	for _, u := range demoUsers {
		salt := newSalt()
		id := exec(`INSERT INTO users(email,name,role,team,salt,password_hash) VALUES(?,?,?,?,?,?)`, u.Email, u.Name, u.Role, u.Team, salt, hashPassword(u.Password, salt))
		userIDs[u.Email] = id
		if u.Role != roleViewer {
			people = append(people, id)
		}
	}
	for i, u := range otherResponders {
		id := exec(`INSERT INTO users(email,name,role,team) VALUES(?,?,?,?)`, "oncall"+strconv.Itoa(i+1)+"@northwind.test", u.Name, roleResponder, u.Team)
		people = append(people, id)
	}
	ada := userIDs["ada@northwind.test"]

	// Services, series and samples
	serviceIDs := map[string]int64{}
	var serviceList []int64
	for _, sv := range serviceSeeds {
		id := exec(`INSERT INTO services(key,name,tier,team,description) VALUES(?,?,?,?,?)`, sv.Key, sv.Name, sv.Tier, sv.Team, sv.About)
		serviceIDs[sv.Key] = id
		serviceList = append(serviceList, id)
	}
	const sampleBatch = 1000
	sample, err2 := tx.Prepare(`INSERT INTO metric_samples(series,ts,value) VALUES ` + strings.TrimSuffix(strings.Repeat("(?,?,?),", sampleBatch), ","))
	if err2 != nil {
		return err2
	}
	defer sample.Close()
	sampleArgs := make([]any, 0, sampleBatch*3)
	const step = 300
	days := max(cfg.Days, 1)
	points := days * 24 * 3600 / step
	for si, sv := range serviceSeeds {
		for mi, m := range metricSeeds {
			series := exec(`INSERT INTO metric_series(service,name,unit) VALUES(?,?,?)`, serviceIDs[sv.Key], m.Name, m.Unit)
			if err != nil {
				return err
			}
			phase := float64(si*7+mi) * 0.4
			for p := 0; p < points; p++ {
				ts := anchor.Unix() - int64(points-1-p)*step
				day := 2 * math.Pi * float64(ts%86400) / 86400
				week := 2 * math.Pi * float64(ts%604800) / 604800
				v := m.Base*(0.6+0.4*sv.Load) + m.Amp*sv.Load*(0.6*math.Sin(day-phase)+0.25*math.Sin(week)+0.3*(rng.Float64()-0.5))
				// A degraded afternoon for checkout, a day ago: latency and errors up.
				if sv.Key == "checkout" && ts > anchor.Unix()-30*3600 && ts < anchor.Unix()-27*3600 {
					switch m.Name {
					case "latency_p95_ms":
						v *= 3.2
					case "error_rate_percent":
						v *= 6
					}
				}
				if v < 0 {
					v = 0
				}
				if m.Unit == "%" && m.Name != "error_rate_percent" && v > 100 {
					v = 100
				}
				sampleArgs = append(sampleArgs, series, ts, math.Round(v*100)/100)
				if len(sampleArgs) == sampleBatch*3 && err == nil {
					_, err = sample.Exec(sampleArgs...)
					sampleArgs = sampleArgs[:0]
				}
			}
			if len(sampleArgs) > 0 && err == nil {
				_, err = tx.Exec(`INSERT INTO metric_samples(series,ts,value) VALUES `+strings.TrimSuffix(strings.Repeat("(?,?,?),", len(sampleArgs)/3), ","), sampleArgs...)
				sampleArgs = sampleArgs[:0]
			}
		}
	}
	if err != nil {
		return err
	}

	// Log lines, in one transaction with multi-row inserts. Ids grow with the time.
	if err = seedLogs(tx, rng, cfg, serviceIDs); err != nil {
		return err
	}

	// Alert rules
	rules := []struct {
		Name, Desc, Severity, Rule string
		Window                     int
		Enabled                    bool
	}{
		{"Checkout latency high", "p95 latency of checkout above 800 ms.", "critical", ruleJSON("all", cond("service", "is", "checkout"), cond("metric", "is", "latency_p95_ms"), cond("value", "gt", "800")), 5, true},
		{"Error rate above 2 percent", "Any tier 1 service with more than 2 percent errors.", "critical", ruleJSON("all", cond("metric", "is", "error_rate_percent"), cond("value", "gt", "2"), cond("tier", "is", "1")), 10, true},
		{"CPU saturated", "CPU above 90 percent.", "warning", ruleJSON("all", cond("metric", "is", "cpu_percent"), cond("value", "gte", "90")), 15, true},
		{"Memory pressure", "Memory above 85 percent on a tier 1 or tier 2 service.", "warning", ruleJSON("all", cond("metric", "is", "memory_percent"), cond("value", "gt", "85"), cond("tier", "lte", "2")), 15, true},
		{"Search traffic drop", "Search under 40 requests per second.", "warning", ruleJSON("all", cond("service", "is", "search"), cond("metric", "is", "requests_per_sec"), cond("value", "lt", "40")), 10, true},
		{"Payments or auth slow", "Payments or authentication above 600 ms.", "critical", ruleJSON("all", cond("service", "anyOf", "payments", "auth"), cond("metric", "is", "latency_p95_ms"), cond("value", "gt", "600")), 5, true},
		{"Reports error spike", "Reports with errors over 5 percent.", "info", ruleJSON("all", cond("service", "is", "reports"), cond("metric", "is", "error_rate_percent"), cond("value", "gt", "5")), 30, false},
		{"Notification latency", "Notifications slower than 2 seconds.", "info", ruleJSON("all", cond("service", "is", "notifications"), cond("metric", "is", "latency_p95_ms"), cond("value", "gt", "2000")), 30, true},
	}
	ruleIDs := map[string]int64{}
	for _, r := range rules {
		ruleIDs[r.Name] = exec(`INSERT INTO alert_rules(name,description,severity,rule,window_minutes,enabled,created_by,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)`,
			r.Name, r.Desc, r.Severity, r.Rule, r.Window, r.Enabled, ada, rfc(anchor.AddDate(0, 0, -30)), stamp)
	}

	// Incidents with timelines
	incidentTitles := []string{"Checkout latency", "Payment declines", "Search returns stale results", "Gateway 502 spike", "Login failures", "Notification backlog", "Report export timeouts", "Catalog price mismatch", "Database failover", "Certificate expiry"}
	statuses := []string{"investigating", "identified", "monitoring", "resolved"}
	for i := 0; i < 24; i++ {
		sv := serviceSeeds[rng.IntN(len(serviceSeeds))]
		started := anchor.Add(-time.Duration(2+i*29+rng.IntN(20)) * time.Hour)
		status := "resolved"
		if i < 3 {
			status = statuses[i%3]
		}
		sev := []string{"sev1", "sev2", "sev2", "sev3", "sev3", "sev3", "sev4"}[rng.IntN(7)]
		commander := people[rng.IntN(len(people))]
		resolved := ""
		last := started.Add(time.Duration(30+rng.IntN(240)) * time.Minute)
		if status == "resolved" {
			resolved = rfc(last)
		} else {
			last = started.Add(40 * time.Minute)
		}
		title := incidentTitles[i%len(incidentTitles)] + " (" + sv.Name + ")"
		alert := any(nil)
		if i%4 == 0 {
			alert = ruleIDs["Checkout latency high"]
		}
		id := exec(`INSERT INTO incidents(title,summary,severity,status,service,commander,alert_rule,started_at,resolved_at,created_by,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
			title, "Customers reported problems with "+strings.ToLower(sv.Name)+".", sev, status, serviceIDs[sv.Key], commander, alert, rfc(started), resolved, commander, rfc(last))
		ev := func(at time.Time, actor int64, kind, body, oldV, newV string) {
			exec(`INSERT INTO incident_events(incident,at,actor,kind,body,old_value,new_value) VALUES(?,?,?,?,?,?,?)`, id, rfc(at), actor, kind, body, oldV, newV)
		}
		ev(started, commander, "opened", "Incident opened at severity "+sev+".", "", sev)
		ev(started.Add(4*time.Minute), commander, "note", "Looking at the dashboards and recent deploys.", "", "")
		ev(started.Add(12*time.Minute), commander, "status", "", "investigating", "identified")
		ev(started.Add(25*time.Minute), people[rng.IntN(len(people))], "note", "Cause found: a slow dependency. Rolling back the last change.", "", "")
		if status == "resolved" {
			ev(last, commander, "resolved", "Service is back to normal.", "monitoring", "resolved")
		}
	}

	// On-call: a primary and a secondary shift every day for three weeks before and after.
	day0 := time.Date(anchor.Year(), anchor.Month(), anchor.Day(), 8, 0, 0, 0, time.UTC).AddDate(0, 0, -21)
	for d := 0; d < 42; d++ {
		start := day0.AddDate(0, 0, d)
		exec(`INSERT INTO oncall_shifts(user,layer,start_at,end_at,created_at) VALUES(?,?,?,?,?)`, people[(d/7)%len(people)], "primary", rfc(start), rfc(start.AddDate(0, 0, 1)), stamp)
		exec(`INSERT INTO oncall_shifts(user,layer,start_at,end_at,created_at) VALUES(?,?,?,?,?)`, people[(d/7+3)%len(people)], "secondary", rfc(start), rfc(start.AddDate(0, 0, 1)), stamp)
	}

	// Status page
	exec(`INSERT INTO status_page(id,title,intro,support_url,published,updated_at) VALUES(1,?,?,?,1,?)`, "Northwind Status", "Live status of the Northwind platform.", "https://support.northwind.test", stamp)
	groups := map[string]string{"gateway": "Platform", "auth": "Platform", "notifications": "Platform", "reports": "Platform", "checkout": "Storefront", "catalog": "Storefront", "search": "Storefront", "payments": "Payments"}
	for i, sv := range serviceSeeds {
		status := "operational"
		if sv.Key == "search" {
			status = "degraded"
		}
		exec(`INSERT INTO status_components(name,grp,description,status,service,position,updated_at) VALUES(?,?,?,?,?,?,?)`, sv.Name, groups[sv.Key], sv.About, status, serviceIDs[sv.Key], i, stamp)
	}
	exec(`INSERT INTO status_posts(kind,title,body,published,starts_at,ends_at,created_by,created_at,updated_at) VALUES('maintenance','Database maintenance window','Short read-only period for the catalog database.',1,?,?,?,?,?)`,
		rfc(anchor.AddDate(0, 0, 2)), rfc(anchor.AddDate(0, 0, 2).Add(time.Hour)), ada, stamp, stamp)
	exec(`INSERT INTO status_posts(kind,title,body,published,created_by,created_at,updated_at) VALUES('incident','Search results may be stale','We are re-indexing the catalog. Results can be a few minutes old.',1,?,?,?)`, ada, stamp, stamp)
	exec(`INSERT INTO status_posts(kind,title,body,published,created_by,created_at,updated_at) VALUES('notice','New status page','This is a draft announcement.',0,?,?,?)`, ada, stamp, stamp)

	// Saved log views
	exec(`INSERT INTO saved_views(user,scope,name,query,created_at) VALUES(?,?,?,?,?)`, ada, "logs", "Errors in checkout",
		`{"rule":`+ruleJSON("all", cond("service", "is", "checkout"), cond("level", "anyOf", "error", "fatal"))+`}`, stamp)
	if err != nil {
		return err
	}
	for _, name := range logIndexes {
		if _, err = tx.Exec(`CREATE INDEX ` + name[0] + ` ON log_lines(` + name[1] + `)`); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// logIndexes are the indexes of log_lines (as migration 3 creates them), rebuilt after the seed.
var logIndexes = [][2]string{{"log_lines_ts", "ts"}, {"log_lines_service", "service,ts"}, {"log_lines_level", "level,ts"}}

func cond(field, op string, values ...string) string {
	b, _ := json.Marshal(map[string]any{"type": "condition", "field": field, "operator": op, "values": values})
	return string(b)
}

func ruleJSON(combinator string, conds ...string) string {
	return `{"type":"group","combinator":"` + combinator + `","not":false,"children":[` + strings.Join(conds, ",") + `]}`
}

const logBatch = 500

func seedLogs(tx *sql.Tx, rng *rand.Rand, cfg seedConfig, serviceIDs map[string]int64) error {
	one := "(?,?,?,?,?,?,?,?)"
	stmt, err := tx.Prepare(`INSERT INTO log_lines(ts,service,level,host,message,trace_id,status,duration_ms) VALUES ` + strings.TrimSuffix(strings.Repeat(one+",", logBatch), ","))
	if err != nil {
		return err
	}
	defer stmt.Close()
	single, err := tx.Prepare(`INSERT INTO log_lines(ts,service,level,host,message,trace_id,status,duration_ms) VALUES ` + one)
	if err != nil {
		return err
	}
	defer single.Close()

	// weighted service table and hosts
	var table []int
	total := 0
	for _, sv := range serviceSeeds {
		total += sv.Weight
	}
	for i, sv := range serviceSeeds {
		for k := 0; k < sv.Weight*100/total+1; k++ {
			table = append(table, i)
		}
	}
	hosts := make([][]string, len(serviceSeeds))
	for i, sv := range serviceSeeds {
		for h := 1; h <= 4; h++ {
			hosts[i] = append(hosts[i], sv.Key+"-"+strconv.Itoa(h)+".northwind.test")
		}
	}
	const hex = "0123456789abcdef"
	start := cfg.Anchor.Unix() - 7*24*3600
	span := float64(7 * 24 * 3600)
	args := make([]any, 0, logBatch*8)
	pending := 0
	flush := func() error {
		var e error
		if pending == logBatch {
			_, e = stmt.Exec(args...)
		} else {
			for i := 0; i < pending && e == nil; i++ {
				_, e = single.Exec(args[i*8 : i*8+8]...)
			}
		}
		args = args[:0]
		pending = 0
		return e
	}
	trace := make([]byte, 16)
	for i := 0; i < cfg.Logs; i++ {
		ts := start + int64(float64(i)*span/float64(cfg.Logs))
		si := table[rng.IntN(len(table))]
		r := rng.IntN(1000)
		var level, msg string
		status, duration := 0, 0
		switch {
		case r < 200:
			level, msg = "debug", debugMessages[rng.IntN(len(debugMessages))]
		case r < 820:
			level, msg = "info", infoMessages[rng.IntN(len(infoMessages))]
		case r < 940:
			level, msg = "warn", warnMessages[rng.IntN(len(warnMessages))]
		case r < 995:
			level, msg = "error", errorMessages[rng.IntN(len(errorMessages))]
		default:
			level, msg = "fatal", fatalMessages[rng.IntN(len(fatalMessages))]
		}
		path := paths[rng.IntN(len(paths))]
		switch level {
		case "info", "debug":
			status = statusPool[rng.IntN(len(statusPool))]
			duration = 5 + int(rng.ExpFloat64()*80)
		case "warn":
			status = []int{200, 429, 408, 499}[rng.IntN(4)]
			duration = 300 + int(rng.ExpFloat64()*600)
		default:
			status = []int{500, 502, 503, 504}[rng.IntN(4)]
			duration = 800 + int(rng.ExpFloat64()*2500)
		}
		// the checkout incident of a day ago
		if serviceSeeds[si].Key == "checkout" && ts > cfg.Anchor.Unix()-30*3600 && ts < cfg.Anchor.Unix()-27*3600 && r%3 == 0 {
			level, msg, status, duration = "error", "upstream timeout", 504, 3000+rng.IntN(4000)
		}
		msg = msg + " " + path + " user=" + strconv.Itoa(1000+rng.IntN(9000))
		x := rng.Uint64()
		for k := 0; k < 16; k++ {
			trace[k] = hex[x&15]
			x >>= 4
			if k == 7 {
				x = rng.Uint64()
			}
		}
		args = append(args, ts, serviceIDs[serviceSeeds[si].Key], level, hosts[si][rng.IntN(4)], msg, string(trace), status, duration)
		pending++
		if pending == logBatch {
			if err = flush(); err != nil {
				return err
			}
		}
	}
	return flush()
}
