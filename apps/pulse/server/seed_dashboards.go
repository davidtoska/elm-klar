package main

import (
	"database/sql"
	"math/rand/v2"
	"time"
)

type seedPanel struct {
	title, kind, metric, agg, scope, group string
	span                                   int
}

type seedDashboard struct {
	title, description, team string
	panels                   []seedPanel
}

func scopeIs(field, value string) string {
	return ruleNodeJSON(groupNode("all", condNode(field, "is", value)))
}

func scopeAny(field string, values ...string) string {
	return ruleNodeJSON(groupNode("all", condNode(field, "anyOf", values...)))
}

func scopeOneOf(keys ...string) string {
	nodes := make([]map[string]any, len(keys))
	for i, k := range keys {
		nodes[i] = condNode("service", "is", k)
	}
	return ruleNodeJSON(groupNode("any", nodes...))
}

const noScope = "null"

// seedDashboardRows are the seven dashboards of plan 27. "Platform overview" draws every kind of panel.
func seedDashboardRows() []seedDashboard {
	stores, queues := scopeIs("kind", "datastore"), scopeIs("kind", "queue")
	money, funnel := scopeIs("team", "payments"), scopeOneOf("storefront-web", "cart", "checkout", "payments", "orders")
	first := scopeIs("tier", "1")
	return []seedDashboard{
		{"Platform overview", "The whole platform at a glance: traffic, errors, response time and load.", "platform", []seedPanel{
			{"Requests per minute", "stat", "requests", "sum", noScope, "none", 1},
			{"Error rate", "stat", "error_rate", "avg", noScope, "none", 1},
			{"Highest saturation", "gauge", "saturation", "max", noScope, "none", 1},
			{"Requests by team", "area", "requests", "sum", noScope, "team", 2},
			{"Slowest services", "top", "latency_p95", "avg", noScope, "service", 1},
			{"Response time (p95) of tier 1", "line", "latency_p95", "avg", first, "service", 3},
			{"Errors by team", "bar", "errors", "sum", noScope, "team", 1},
			{"Error rate by service", "heatmap", "error_rate", "avg", noScope, "service", 2},
		}},
		{"Golden signals", "Traffic, errors, latency and saturation of the tier 1 services.", "platform", []seedPanel{
			{"Traffic", "line", "requests", "sum", first, "service", 2},
			{"Errors", "line", "error_rate", "avg", first, "service", 1},
			{"Latency (p95)", "line", "latency_p95", "avg", first, "service", 2},
			{"Saturation", "line", "saturation", "max", first, "service", 1},
		}},
		{"Checkout funnel", "From the storefront to the paid order.", "checkout", []seedPanel{
			{"Requests", "area", "requests", "sum", funnel, "service", 2},
			{"Error rate", "stat", "error_rate", "avg", funnel, "none", 1},
			{"Response time (p95)", "line", "latency_p95", "avg", funnel, "service", 3},
		}},
		{"Databases", "Load and response time of the datastores.", "platform", []seedPanel{
			{"CPU", "line", "cpu", "avg", stores, "service", 2},
			{"Memory", "gauge", "memory", "max", stores, "none", 1},
			{"Response time (p95)", "line", "latency_p95", "avg", stores, "service", 3},
		}},
		{"Queues", "Throughput and saturation of the queues.", "platform", []seedPanel{
			{"Messages per minute", "bar", "requests", "sum", queues, "service", 2},
			{"Saturation", "gauge", "saturation", "max", queues, "none", 1},
		}},
		{"Payments", "What the Payments team watches during a release.", "payments", []seedPanel{
			{"Error rate", "line", "error_rate", "avg", money, "service", 2},
			{"Errors per minute", "stat", "errors", "sum", money, "none", 1},
			{"Response time (p95)", "line", "latency_p95", "avg", money, "service", 2},
			{"Busiest services", "top", "requests", "avg", money, "service", 1},
		}},
		{"Capacity", "Where the next limit is.", "platform", []seedPanel{
			{"Saturation by service", "heatmap", "saturation", "avg", scopeAny("tier", "1", "2"), "service", 3},
			{"Highest CPU", "top", "cpu", "avg", noScope, "service", 1},
			{"Memory by kind", "line", "memory", "avg", noScope, "kind", 2},
		}},
	}
}

func seedDashboards(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	for _, d := range seedDashboardRows() {
		var team, owner int64
		if err := tx.QueryRow(`SELECT id FROM teams WHERE key=?`, d.team).Scan(&team); err != nil {
			if err != sql.ErrNoRows {
				return err
			}
			if err = tx.QueryRow(`SELECT id FROM teams ORDER BY id LIMIT 1`).Scan(&team); err != nil {
				return err
			}
		}
		if err := tx.QueryRow(`SELECT COALESCE((SELECT u.id FROM users u JOIN team_members m ON m.user_id=u.id WHERE m.team_id=? AND u.role IN('lead','engineer') ORDER BY u.id LIMIT 1),(SELECT MIN(id) FROM users))`, team).Scan(&owner); err != nil {
			return err
		}
		res, err := tx.Exec(`INSERT INTO dashboards(title,description,team_id,owner_id) VALUES(?,?,?,?)`, d.title, d.description, team, owner)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		for i, p := range d.panels {
			if _, err = tx.Exec(`INSERT INTO panels(dashboard_id,position,title,kind,metric,agg,scope_json,group_by,span) VALUES(?,?,?,?,?,?,?,?,?)`,
				id, i, p.title, p.kind, p.metric, p.agg, p.scope, p.group, p.span); err != nil {
				return err
			}
		}
	}
	return nil
}
