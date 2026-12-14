package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"sort"
	"strings"
	"time"
)

// seedService is one row of the demo company's catalogue (plan 3.4, "The company"). deps reads
// "key>mode" with a "!" after the mode for a critical edge; small marks the 15 services of the small seed.
type seedService struct {
	key, name, kind string
	tier            int
	team, language  string
	small           bool
	tags            string // comma separated, besides the language
	status          string // anything but operational is a placeholder until the evaluator of S11 derives it
	deps            string
	description     string
}

// The order is the id order. A dependency always names a service that is listed, and the graph has
// no cycle (TestServiceSeed walks it).
var seedServices = []seedService{
	{"storefront-web", "Storefront web", "service", 1, "storefront", "typescript", false, "customer-facing,frontend", "", "api-gateway>sync!,image-proxy>sync,recommendations>sync", "The shop as customers see it: pages, product lists and the basket."},
	{"api-gateway", "API gateway", "service", 1, "platform", "go", true, "customer-facing,edge", "", "auth>sync!,checkout>sync!,cart>sync!,catalog>sync!,search>sync!,accounts>sync", "Single entry for web and app traffic: routing, rate limits, sessions."},
	{"checkout", "Checkout", "service", 1, "checkout", "kotlin", true, "customer-facing,pci", "", "orders>sync!,cart>sync!,payments>sync!,pricing>sync,inventory>sync", "Turns a basket into an order: address, delivery, payment."},
	{"cart", "Cart", "service", 1, "checkout", "kotlin", false, "customer-facing", "", "pricing>sync!,catalog>sync,redis-cache>sync!", "Holds the basket for visitors and signed-in customers."},
	{"catalog", "Catalogue", "service", 2, "storefront", "java", false, "customer-facing", "", "catalog-db>sync!", "Products, variants, images and categories."},
	{"search", "Search", "service", 1, "storefront", "java", true, "customer-facing", "", "search-index>sync!,catalog-db>sync", "Free-text and faceted product search."},
	{"pricing", "Pricing", "service", 2, "storefront", "go", false, "", "", "redis-cache>sync", "Prices, campaigns and discount rules."},
	{"inventory", "Inventory", "service", 2, "fulfilment", "go", false, "", "", "catalog-db>sync,event-bus>async", "Stock levels per warehouse and reservations."},
	{"orders", "Orders", "service", 1, "checkout", "kotlin", true, "customer-facing,pii", "", "orders-db>sync!,event-bus>async,inventory>sync", "The order book: placement, changes, status."},
	{"payments", "Payments", "service", 1, "payments", "kotlin", true, "customer-facing,pci,pii,revenue", "", "card-acquirer>sync!,fraud-scoring>sync!,ledger-sync>async,bankid-gateway>sync,event-bus>async", "Card and invoice payments through the acquirer."},
	{"fraud-scoring", "Fraud scoring", "service", 2, "payments", "python", false, "pci", "", "redis-cache>sync", "Scores each payment attempt before it goes to the acquirer."},
	{"ledger-sync", "Ledger sync", "service", 2, "payments", "java", false, "finance,pci", "", "event-bus>async,orders-db>sync", "Copies settled payments into the finance ledger."},
	{"invoicing", "Invoicing", "service", 2, "payments", "java", true, "finance,pii", "", "orders-db>sync!,ledger-sync>async,email-worker>async", "Invoices and credit notes for business customers."},
	{"notifications", "Notifications", "service", 2, "platform", "typescript", false, "pii", "", "event-bus>async!,email-worker>async,sms-gateway>async", "Chooses who is told what, and by which channel."},
	{"email-worker", "Email worker", "service", 3, "platform", "go", false, "", "", "task-queue>async!", "Renders and sends transactional email."},
	{"sms-gateway", "SMS gateway", "service", 3, "platform", "go", false, "pii", "", "task-queue>async", "Sends text messages through the carrier."},
	{"auth", "Auth", "service", 1, "platform", "go", false, "pii,security", "", "accounts>sync!,redis-cache>sync,bankid-gateway>sync", "Sign-in, sessions and tokens for customers and staff."},
	{"accounts", "Accounts", "service", 2, "platform", "kotlin", false, "pii", "", "redis-cache>sync", "Customer profiles and addresses."},
	{"recommendations", "Recommendations", "service", 3, "data", "python", false, "ml", "", "catalog>sync,search-index>sync", "Related and personal product suggestions."},
	{"image-proxy", "Image proxy", "service", 3, "storefront", "go", true, "", "degraded", "object-store>sync!", "Resizes and caches product images."},
	{"shipping", "Shipping", "service", 2, "fulfilment", "java", true, "pii", "degraded", "orders>sync,event-bus>async,webhooks>async", "Carrier selection, labels and tracking."},
	{"webhooks", "Webhooks", "service", 3, "platform", "typescript", false, "", "", "task-queue>async", "Delivers events to partners that subscribed."},
	{"legacy-batch", "Legacy batch", "service", 3, "data", "", true, "", "outage", "orders-db>sync", ""},
	{"orders-db", "Orders database", "datastore", 2, "checkout", "", true, "pii,stateful", "", "", "Primary store of orders; one writer, two replicas."},
	{"catalog-db", "Catalogue database", "datastore", 2, "storefront", "", true, "stateful", "maintenance", "", "Primary store of products."},
	{"redis-cache", "Redis cache", "datastore", 2, "platform", "", false, "stateful", "", "", "Shared cache for sessions, baskets and prices."},
	{"search-index", "Search index", "datastore", 2, "storefront", "", false, "stateful", "", "", "The inverted index behind search."},
	{"object-store", "Object store", "datastore", 2, "platform", "", false, "stateful", "", "", "Product images and exported files."},
	{"event-bus", "Event bus", "queue", 2, "platform", "", true, "stateful", "", "", "Publish and subscribe between services."},
	{"task-queue", "Task queue", "queue", 2, "platform", "", true, "stateful", "maintenance", "", "Background jobs with retries."},
	{"bankid-gateway", "BankID gateway", "external", 2, "platform", "", true, "security,third-party", "outage", "", "Strong customer sign-in through the national BankID service."},
	{"card-acquirer", "Card acquirer", "external", 2, "payments", "", true, "pci,revenue,third-party", "", "", "The bank that settles card payments."},
}

type seedEdge struct {
	from, to string
	mode     string
	critical bool
}

func parseDeps(from, deps string) []seedEdge {
	var out []seedEdge
	for _, part := range strings.Split(deps, ",") {
		if part == "" {
			continue
		}
		to, mode, _ := strings.Cut(part, ">")
		critical := strings.HasSuffix(mode, "!")
		out = append(out, seedEdge{from, to, strings.TrimSuffix(mode, "!"), critical})
	}
	return out
}

// hostCounts gives each service its hosts: by kind and tier first, then, when the seed names a
// total, one more each round starting with the most important services until the total is met.
func hostCounts(services []seedService, total int) map[string]int {
	counts := map[string]int{}
	var eligible []seedService
	sum := 0
	for _, s := range services {
		n := 0
		switch {
		case s.kind == "external":
			n = 0
		case s.kind == "datastore":
			n = 4
		case s.kind == "queue":
			n = 3
		case s.tier == 1:
			n = 6
		case s.tier == 2:
			n = 4
		default:
			n = 3
		}
		counts[s.key] = n
		sum += n
		if n > 0 {
			eligible = append(eligible, s)
		}
	}
	sort.SliceStable(eligible, func(i, j int) bool { return eligible[i].tier < eligible[j].tier })
	for i := 0; total > 0 && sum < total; i++ {
		counts[eligible[i%len(eligible)].key]++
		sum++
	}
	return counts
}

func seedCatalogue(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	teamIDs := map[string]int64{}
	rows, err := tx.Query(`SELECT key,id FROM teams`)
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
		teamIDs[k] = id
	}
	rows.Close()

	var services []seedService
	for _, s := range seedServices {
		if size.name == "full" || s.small {
			services = append(services, s)
		}
	}
	ids := map[string]int64{}
	for i, s := range services {
		id := int64(i + 1)
		ids[s.key] = id
		runbook, repo := "https://runbooks.brygga.example/"+s.key, "https://git.brygga.example/"+s.key
		if s.key == "legacy-batch" {
			runbook, repo = "", "" // every optional field empty (the edge case of plan 3.4)
		} else if s.kind != "service" {
			repo = ""
		}
		if _, err = tx.Exec(`INSERT INTO services(id,key,name,kind,tier,team_id,description,runbook_url,repo,language) VALUES(?,?,?,?,?,?,?,?,?,?)`,
			id, s.key, s.name, s.kind, s.tier, teamIDs[s.team], s.description, runbook, repo, s.language); err != nil {
			return err
		}
		tags := map[string]bool{}
		for _, t := range strings.Split(s.tags, ",") {
			if t != "" {
				tags[t] = true
			}
		}
		if s.language != "" {
			tags[s.language] = true
		}
		names := make([]string, 0, len(tags))
		for t := range tags {
			names = append(names, t)
		}
		sort.Strings(names)
		for _, t := range names {
			if _, err = tx.Exec(`INSERT INTO service_tags(service_id,tag) VALUES(?,?)`, id, t); err != nil {
				return err
			}
		}
		status, since := s.status, now.Add(-time.Duration(24*(1+rng.IntN(60)))*time.Hour)
		if status == "" {
			status = "operational"
		} else {
			since = now.Add(-time.Duration(25+rng.IntN(30)) * time.Minute)
		}
		if _, err = tx.Exec(`INSERT INTO service_status(service_id,status,since) VALUES(?,?,?)`, id, status, stamp(since)); err != nil {
			return err
		}
	}
	for _, s := range services {
		for _, e := range parseDeps(s.key, s.deps) {
			to, ok := ids[e.to]
			if !ok {
				continue // the small seed leaves out some services; their edges go with them
			}
			if _, err = tx.Exec(`INSERT INTO service_dependencies(service_id,depends_on_id,mode,critical) VALUES(?,?,?,?)`, ids[e.from], to, e.mode, e.critical); err != nil {
				return err
			}
		}
	}
	counts := hostCounts(services, size.hosts)
	hostID := int64(0)
	for _, s := range services {
		for n := 1; n <= counts[s.key]; n++ {
			hostID++
			region := "eu-north-1"
			if n%4 == 0 {
				region = "eu-west-1"
			}
			zone := region + string(rune('a'+(n-1)%3))
			if _, err = tx.Exec(`INSERT INTO hosts(id,name,service_id,region,zone) VALUES(?,?,?,?,?)`, hostID, fmt.Sprintf("%s-%d", s.key, n), ids[s.key], region, zone); err != nil {
				return err
			}
		}
	}
	return seedDeploys(tx, rng, now, size, services, ids)
}
