package main

import "strings"

// The words of seeded incidents (plan 3.4): 40 title patterns by fault kind and 60 timeline notes by
// phase. {service} stands for the service's name. Synthetic text for a fictional company.

type titlePattern struct{ kind, text string }

var incidentTitlePatterns = []titlePattern{
	{"errors", "Card payments failing with acquirer timeouts"},
	{"errors", "{service} returns 500 for a share of requests"},
	{"errors", "Checkout orders rejected after a bad release"},
	{"errors", "Search results stale after index rebuild"},
	{"errors", "Customers cannot sign in with BankID"},
	{"errors", "Order confirmation emails not sent"},
	{"errors", "Webhook deliveries to partners failing"},
	{"errors", "Invoice PDFs fail to render"},
	{"errors", "Basket totals wrong for discounted items"},
	{"errors", "{service} rejects requests with 429 after limit change"},
	{"latency", "Product pages slow for all customers"},
	{"latency", "{service} p95 latency above budget"},
	{"latency", "Checkout takes over ten seconds to respond"},
	{"latency", "Slow image loading on the storefront"},
	{"latency", "Order history loads slowly in the app"},
	{"latency", "Search suggestions lag behind typing"},
	{"latency", "Payment authorisation slower than usual"},
	{"latency", "Delayed stock updates in the catalogue"},
	{"latency", "{service} queue delay growing"},
	{"latency", "API gateway adds latency on every route"},
	{"outage", "{service} unreachable from the storefront"},
	{"outage", "Storefront returns the maintenance page"},
	{"outage", "Complete outage of order intake"},
	{"outage", "Payments unavailable for all customers"},
	{"outage", "Login unavailable after certificate expiry"},
	{"outage", "{service} down after failed node pool upgrade"},
	{"outage", "Search is down; category pages empty"},
	{"outage", "Image service not responding"},
	{"outage", "Notifications stopped sending entirely"},
	{"outage", "Shipping labels cannot be created"},
	{"saturation", "Orders database saturated, checkout slow"},
	{"saturation", "Catalogue database running out of connections"},
	{"saturation", "{service} CPU saturated after traffic spike"},
	{"saturation", "Event bus backlog growing without bound"},
	{"saturation", "Task queue workers at capacity"},
	{"saturation", "Redis memory at the limit, evictions rising"},
	{"saturation", "Disk nearly full on the search index nodes"},
	{"saturation", "Connection pool exhausted in {service}"},
	{"saturation", "Replica lag climbing on the orders database"},
	{"saturation", "Thread pool starvation in {service}"},
}

type notePhase struct{ phase, text string }

var incidentNotePool = []notePhase{
	{"hypothesis", "Error rate rose right after the last deploy of {service}; suspecting the release."},
	{"hypothesis", "Looks like the upstream provider is timing out, not us."},
	{"hypothesis", "Database connections are piling up; could be a slow query."},
	{"hypothesis", "Traffic is 40 % above the usual level for this hour. Possible campaign."},
	{"hypothesis", "The retry loop added last week may be amplifying the failure."},
	{"hypothesis", "Cache hit rate dropped to near zero; the cache was probably flushed."},
	{"hypothesis", "Only one availability zone is affected, which points at the network."},
	{"hypothesis", "Latency started climbing at the same minute as the schedule job."},
	{"hypothesis", "Certificate for the internal endpoint may have rotated incorrectly."},
	{"hypothesis", "Disk I/O on the primary looks saturated; checking the vacuum job."},
	{"hypothesis", "A feature flag was switched on for everyone at 14:02. Checking its code path."},
	{"hypothesis", "Memory use grows steadily since the deploy, a leak is likely."},
	{"hypothesis", "Dependency health checks pass, so the fault is inside {service}."},
	{"hypothesis", "Thread dumps show workers blocked on the same lock."},
	{"hypothesis", "The error is only seen for customers in the new market. Checking configuration."},
	{"hypothesis", "Queue depth rose before errors did, so consumers are the bottleneck."},
	{"hypothesis", "Support reports match the timeline: card payments over 500 NOK fail."},
	{"hypothesis", "Rate limiting at the gateway is rejecting valid traffic."},
	{"hypothesis", "Index rebuild is competing with live queries for I/O."},
	{"hypothesis", "Clock skew on one host could explain the token errors."},
	{"action", "Rolled back the latest version of {service}."},
	{"action", "Scaled {service} from 6 to 12 instances."},
	{"action", "Failing over the database to the replica."},
	{"action", "Disabled the new feature flag for all customers."},
	{"action", "Restarted the stuck workers one host at a time."},
	{"action", "Raised the connection pool limit to 200 as a stop-gap."},
	{"action", "Flushed and warmed the cache from the nightly snapshot."},
	{"action", "Switched traffic away from the affected zone."},
	{"action", "Paused the batch job that was competing for I/O."},
	{"action", "Reverted the rate limit change at the gateway."},
	{"action", "Opened a ticket with the card acquirer and shared our trace ids."},
	{"action", "Drained the dead-letter queue and replayed the messages."},
	{"action", "Rotated the certificate and reloaded the proxies."},
	{"action", "Added a temporary index on the orders table."},
	{"action", "Put the status page into maintenance mode for the affected component."},
	{"action", "Killed the long-running query that held the lock."},
	{"action", "Increased the timeout towards the provider from 3 to 6 seconds."},
	{"action", "Deployed a hotfix that skips the failing lookup."},
	{"action", "Moved the nightly job to 03:00 to keep it away from peak hours."},
	{"action", "Added two hosts to the search cluster and rebalanced shards."},
	{"verification", "Rolled back, error rate falling in {service}."},
	{"verification", "Error rate is back under 0.5 % for ten minutes."},
	{"verification", "p95 latency is back to its normal level."},
	{"verification", "Replica lag is down to 2 seconds and falling."},
	{"verification", "Queue depth is draining at about 800 messages a minute."},
	{"verification", "Test orders go through end to end."},
	{"verification", "Support confirms no new reports in the last 15 minutes."},
	{"verification", "All alerts for {service} have recovered."},
	{"verification", "Cache hit rate is back above 90 %."},
	{"verification", "Synthetic checks green from all three regions."},
	{"verification", "Memory use is flat after the restart."},
	{"verification", "Card payments succeed again: 98 % over the last 20 minutes."},
	{"verification", "Invoices render again; backlog of 140 invoices regenerated."},
	{"verification", "Disk usage down to 61 % after the cleanup."},
	{"verification", "Login works for BankID and for email in all browsers we tried."},
	{"verification", "Webhook backlog delivered; partner confirms receipt."},
	{"verification", "No errors in the logs for the last 30 minutes."},
	{"verification", "Saturation is down to 55 % on both nodes."},
	{"verification", "Status page updated: monitoring, then resolved."},
	{"verification", "Customer-facing impact ended; keeping the incident open until the follow-up."},
}

func fillService(text, service string) string { return strings.ReplaceAll(text, "{service}", service) }

// notesOf returns the pool's notes of one phase.
func notesOf(phase string) []string {
	var out []string
	for _, n := range incidentNotePool {
		if n.phase == phase {
			out = append(out, n.text)
		}
	}
	return out
}

// titlesOf returns the title patterns of one fault kind.
func titlesOf(kind string) []string {
	var out []string
	for _, t := range incidentTitlePatterns {
		if t.kind == kind {
			out = append(out, t.text)
		}
	}
	return out
}
