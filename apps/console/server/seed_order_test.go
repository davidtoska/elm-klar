package main

import "testing"

// seedOrder is what a reader of the demo data takes for granted about two times beside each other: each query counts the
// rows that break it (console-f2-6).
var seedOrder = []struct{ what, bad string }{
	{"a key was used before it was made", `api_keys WHERE last_used_at<created_at`},
	{"a key was used after it was revoked", `api_keys WHERE last_used_at>revoked_at`},
	{"a key was used after it expired", `api_keys WHERE last_used_at>expires_at`},
	{"a key was revoked before it was made", `api_keys WHERE revoked_at<created_at`},
	{"a key expired before it was made", `api_keys WHERE expires_at<created_at`},
	{"a key is older than its organisation", `api_keys k JOIN tenants t ON t.id=k.tenant_id WHERE k.created_at<t.created_at`},
	{"a key is older than the person who made it", `api_keys k JOIN users u ON u.id=k.created_by WHERE k.created_at<u.created_at`},
	{"a request came before its key was made", `api_requests r JOIN api_keys k ON k.id=r.key_id WHERE r.at<k.created_at`},
	{"a request came after the last use of its key", `api_requests r JOIN api_keys k ON k.id=r.key_id WHERE r.status<400 AND r.at>COALESCE(k.last_used_at,'')`},
	{"a request was refused before its key ended", `api_requests r JOIN api_keys k ON k.id=r.key_id WHERE r.status=401 AND r.at<COALESCE(k.revoked_at,k.expires_at)`},
	{"a rotated key is younger than the one that replaced it", `api_keys a JOIN api_keys b ON b.id=a.rotated_to WHERE a.created_at>=b.created_at`},
	{"a person was seen before the account was made", `users WHERE last_seen_at<created_at`},
	{"a member is older than the organisation", `users u JOIN tenants t ON t.id=u.tenant_id WHERE u.created_at<t.created_at`},
	{"a session was used before it began", `klar_sessions WHERE last_seen_at<created_at`},
	{"an invitation was answered before it was sent", `invitations WHERE accepted_at<created_at OR revoked_at<created_at OR expires_at<created_at`},
	{"an invitation is older than its organisation", `invitations i JOIN tenants t ON t.id=i.tenant_id WHERE i.created_at<t.created_at`},
	{"an invitation was sent before the inviter came", `invitations i JOIN users u ON u.id=i.invited_by WHERE i.created_at<u.created_at`},
	{"an organisation was active before it was made", `tenants WHERE last_activity_at<created_at OR suspended_at<created_at OR closed_at<created_at`},
	{"a support session ended before it began", `impersonations WHERE ended_at<started_at OR ends_at<started_at`},
	{"a support session came before the member", `impersonations i JOIN users u ON u.id=i.member_id WHERE i.started_at<u.created_at`},
	{"an endpoint is older than its organisation", `webhook_endpoints e JOIN tenants t ON t.id=e.tenant_id WHERE e.created_at<t.created_at`},
	{"a delivery came before its endpoint or event", `deliveries d JOIN webhook_endpoints e ON e.id=d.endpoint_id JOIN events v ON v.id=d.event_id WHERE d.created_at<e.created_at OR d.created_at<v.created_at`},
	{"a delivery arrived before it was made", `deliveries WHERE delivered_at<created_at`},
	{"an attempt came before its delivery", `delivery_attempts a JOIN deliveries d ON d.id=a.delivery_id WHERE a.at<d.created_at`},
	{"an event is older than its organisation", `events v JOIN tenants t ON t.id=v.tenant_id WHERE v.created_at<t.created_at`},
	{"an invoice was paid before it was issued", `invoices WHERE substr(paid_at,1,10)<issued_on OR due_on<issued_on`},
	{"a payment came before its invoice", `payments p JOIN invoices i ON i.id=p.invoice_id WHERE substr(p.at,1,10)<i.issued_on`},
	{"an invoice is older than its organisation", `invoices i JOIN tenants t ON t.id=i.tenant_id WHERE i.issued_on<substr(t.created_at,1,10)`},
	{"a subscription change is older than the organisation", `subscription_changes c JOIN subscriptions s ON s.id=c.subscription_id JOIN tenants t ON t.id=s.tenant_id WHERE c.at<t.created_at`},
	{"a flag was archived before it was made", `flags WHERE archived_at<created_at`},
	{"a flag is older than its owner", `flags f JOIN users u ON u.id=f.owner_id WHERE f.created_at<u.created_at`},
	{"an override is older than its flag or organisation", `flag_overrides o JOIN flags f ON f.id=o.flag_id JOIN tenants t ON t.id=o.tenant_id WHERE o.at<f.created_at OR o.at<t.created_at`},
	{"a rollout is out of order", `rollouts r JOIN flags f ON f.id=r.flag_id WHERE r.ended_at<r.created_at OR r.stage_started_at<r.created_at OR r.created_at<f.created_at`},
	{"a notification was read before it came", `klar_notifications WHERE read_at<at`},
	{"a notification is older than its reader", `klar_notifications n JOIN users u ON u.id=n.user_id WHERE n.at<u.created_at`},
	{"a note is older than its organisation or the note it answers", `tenant_notes n JOIN tenants t ON t.id=n.tenant_id LEFT JOIN tenant_notes p ON p.id=n.parent_id WHERE n.at<t.created_at OR n.at<p.at OR n.edited_at<n.at`},
	{"a message is older than its organisation", `outbox o JOIN tenants t ON t.id=o.tenant_id WHERE o.at<t.created_at`},
	{"an audit row is older than its organisation", `klar_audit a JOIN tenants t ON t.id=a.tenant_id WHERE a.at<t.created_at`},
	{"an audit row is older than the person in it", `klar_audit a JOIN users u ON u.id=a.user_id WHERE a.at<u.created_at`},
}

func TestSeedTimesAreInOrder(t *testing.T) {
	sizes := map[string]seedSize{"small": smallSeed}
	if !testing.Short() {
		sizes["full"] = fullSeed
	}
	for name, size := range sizes {
		ts := seedFresh(t, testToday, size)
		for _, o := range seedOrder {
			if n := ts.one(`SELECT COUNT(*) FROM ` + o.bad); n > 0 {
				t.Errorf("%s seed: %s: %d rows", name, o.what, n)
			}
		}
	}
}
