package main

import "fmt"

// seedAudit writes the audit trail of the recent past from the rows themselves, the
// notifications of the two dispatchers and the three saved views of Dana.
func (sd *seeder) seedAudit() {
	days := 60
	if sd.spec.name == "small" {
		days = 14
	}
	cut := addDays(sd.today, -days)
	who := "JOIN users u ON u.email=CASE WHEN d.code IN ('OSL','KRS') THEN 'dana@fleet.test' ELSE 'bjorn@fleet.test' END"
	sd.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
		SELECT r.published_at,u.id,u.name,'route.publish','route',r.id,'Published route '||r.code,'{}','' FROM routes r JOIN depots d ON d.id=r.depot_id `+who+`
		WHERE r.planned_on>=? AND r.published_at IS NOT NULL`, cut)
	sd.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
		SELECT o.created_at,u.id,u.name,'order.create','order',o.id,'Created order '||o.number,'{}','' FROM orders o JOIN depots d ON d.id=o.depot_id `+who+`
		WHERE o.due_on>=? AND o.status<>'cancelled'`, cut)
	sd.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
		SELECT e.resolved_at,u.id,u.name,'exception.resolve','exception',e.id,'Resolved '||e.number||' as '||e.resolution,'{"resolution":"'||e.resolution||'"}','' FROM exceptions e JOIN depots d ON d.id=e.depot_id `+who+`
		WHERE e.status='resolved' AND e.opened_at>=?`, stamp(localInstant(cut, 0)))
	sd.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
		SELECT s.starts_at,u.id,u.name,'shift.confirm','shift',s.id,'Confirmed shift of '||dr.name,'{}','' FROM shifts s JOIN drivers dr ON dr.id=s.driver_id JOIN depots d ON d.id=s.depot_id `+who+`
		WHERE s.status='confirmed' AND s.starts_at>=?`, stamp(localInstant(cut, 0)))

	// Notifications: open and acknowledged exceptions are unread, older ones read.
	limit := 12
	if sd.spec.name == "full" {
		limit = 150
	}
	for _, p := range []struct{ email, depots string }{{"dana@fleet.test", "('OSL','KRS')"}, {"bjorn@fleet.test", "('BGO','SVG')"}} {
		sd.exec(fmt.Sprintf(`INSERT INTO notifications(user_id,kind,entity,entity_id,title,body,at,read_at)
			SELECT u.id,'exception','exception',e.id,e.number||' '||e.kind,COALESCE(o.number,r.code,''),e.opened_at,
			CASE WHEN e.status='resolved' THEN strftime('%%Y-%%m-%%dT%%H:%%M:%%SZ',e.opened_at,'+2 hours') END
			FROM exceptions e JOIN depots d ON d.id=e.depot_id JOIN users u ON u.email=? LEFT JOIN orders o ON o.id=e.order_id LEFT JOIN routes r ON r.id=e.route_id
			WHERE d.code IN %s ORDER BY (e.status<>'resolved') DESC, e.id DESC LIMIT %d`, p.depots, limit), p.email)
	}
	sd.exec(`INSERT INTO notifications(user_id,kind,entity,entity_id,title,body,at,read_at)
		SELECT u.id,'route','route',r.id,'Route '||r.code||' needs a driver','Draft with no driver',?,NULL FROM routes r JOIN users u ON u.email='dana@fleet.test'
		WHERE r.planned_on=? AND r.driver_id IS NULL AND r.depot_id=?`, stamp(localInstant(sd.today, 540)), sd.today, sd.depots[0].id)

	views := map[string]string{
		"orders":     `{"name":"Unplanned for tomorrow","query":{"status":"new","from":"%[1]s","to":"%[1]s","depot":"OSL"},"sort":"dueOn","layout":{"columns":["number","customer","city","window","weight","status"],"density":"compact"}}`,
		"routes":     `{"name":"Drafts with violations","query":{"status":"draft","violations":"yes"},"sort":"day","layout":{"columns":["code","day","driver","vehicle","stops","km","status"],"density":"normal"}}`,
		"exceptions": `{"name":"High severity, my depots","query":{"severity":"high","status":"open"},"sort":"dueAt","layout":{"columns":["number","kind","severity","due"],"density":"normal"}}`,
	}
	for list, js := range views {
		sd.exec("INSERT INTO saved_views(user_id,list,json,updated_at) SELECT id,?,?,? FROM users WHERE email='dana@fleet.test'",
			list, fmt.Sprintf(js, addDays(sd.today, 1)), stamp(localInstant(sd.today, 480)))
	}
}
