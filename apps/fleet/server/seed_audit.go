package main

import "fmt"

// publishedAt is 15:00 the day before the route, or this morning for a route after today.
func (sd *seeder) publishedAt(day string) string {
	if day > sd.today {
		return stamp(localInstant(sd.today, 480))
	}
	return stamp(localInstant(addDays(day, -1), 900))
}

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
		SELECT MIN(s.starts_at,?),u.id,u.name,'shift.confirm','shift',s.id,'Confirmed shift of '||dr.name,'{}','' FROM shifts s JOIN drivers dr ON dr.id=s.driver_id JOIN depots d ON d.id=s.depot_id `+who+`
		WHERE s.status='confirmed' AND s.starts_at>=?`, stamp(localInstant(addDays(sd.today, -1), 900)), stamp(localInstant(cut, 0)))

	// Notifications: open and acknowledged exceptions are unread, older ones read, and Dana is told of
	// the drafts without a driver. The rows are written from the oldest on, since the id is the order of
	// the inbox.
	limit := 12
	if sd.spec.name == "full" {
		limit = 150
	}
	told := func(depots string) string {
		return fmt.Sprintf(`SELECT * FROM (SELECT u.id,e.opened_at AS at,'exception' AS kind,json_object('number',e.number,'code',e.kind,'ref',COALESCE(o.number,r.code,'')),'exception',e.id AS entity_id,
			CASE WHEN e.status='resolved' THEN strftime('%%Y-%%m-%%dT%%H:%%M:%%SZ',e.opened_at,'+2 hours') END
			FROM exceptions e JOIN depots d ON d.id=e.depot_id JOIN users u ON u.email=? LEFT JOIN orders o ON o.id=e.order_id LEFT JOIN routes r ON r.id=e.route_id
			WHERE d.code IN %s ORDER BY (e.status<>'resolved') DESC, e.id DESC LIMIT %d)`, depots, limit)
	}
	sd.exec(`INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at) `+told("('OSL','KRS')")+` UNION ALL `+told("('BGO','SVG')")+` UNION ALL
		SELECT u.id,?,'route',json_object('route',r.code,'state','needsDriver'),'route',r.id,NULL FROM routes r JOIN users u ON u.email='dana@fleet.test'
		WHERE r.planned_on=? AND r.driver_id IS NULL AND r.depot_id=? ORDER BY at,kind,entity_id`,
		"dana@fleet.test", "bjorn@fleet.test", stamp(localInstant(sd.today, 540)), sd.today, sd.depots[0].id)

	// Each list's views are the array the client's SavedViews.encode writes (F22).
	views := map[string]string{
		"orders":     `[{"v":1,"name":"Unplanned orders","rule":{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"is","values":["new"]}]},"note":"New orders that no route has taken yet","default":false,"shared":false,"query":{"v":1,"search":"","sort":[{"column":"dueOn","descending":false}],"filters":[],"page":1,"pageSize":25},"key":null,"locked":false,"layout":{"v":1,"visibility":{"depot":false,"weight":false},"order":[],"widths":{},"density":"compact"}}]`,
		"routes":     `[{"v":1,"name":"Drafts","rule":{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"is","values":["draft"]}]},"note":"Draft routes","default":false,"shared":false,"query":{"v":1,"search":"","sort":[{"column":"day","descending":true}],"filters":[],"page":1,"pageSize":25},"key":null,"locked":false,"layout":null}]`,
		"exceptions": `[{"v":1,"name":"Open exceptions","rule":{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"is","values":["open"]}]},"note":"Exceptions nobody has resolved","default":false,"shared":false,"query":{"v":1,"search":"","sort":[{"column":"dueAt","descending":false}],"filters":[],"page":1,"pageSize":25},"key":null,"locked":false,"layout":null}]`,
	}
	for list, js := range views {
		sd.exec("INSERT INTO klar_saved_views(user_id,list,views) SELECT id,?,? FROM users WHERE email='dana@fleet.test'", list, js)
	}
}
