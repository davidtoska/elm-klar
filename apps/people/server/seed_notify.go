package main

// seedNotifications gives the bell of every demo user something to show: the answers to their
// newest decided requests (at most 2 000 in the full seed, 20 in the small), and the newest
// pending requests of the people they manage (half as many). One in three of the answers is
// still unread. They are made from the requests, so a title that names a request always has one.
// The id is the order of the bell, so all of them are inserted together, oldest first.
func seedNotifications(tx *seedTx, employees int) error {
	target := 30
	if employees > 60 {
		target = 3000
	}
	_, err := tx.Exec(`INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at)
		SELECT user_id,at,kind,params,'leave',id,read_at FROM (
			SELECT * FROM (
				SELECT u.id AS user_id,r.decided_at AS at,'leave.'||r.status AS kind,
					json_object('type',r.kind,'startDate',r.start_date,'endDate',r.end_date,'by',COALESCE(b.first_name||' '||b.last_name,'')) AS params,
					r.id AS id,CASE WHEN r.id%3=0 THEN NULL ELSE r.decided_at END AS read_at
				FROM leave_requests r JOIN users u ON u.employee_id=r.employee_id LEFT JOIN employees b ON b.id=r.decided_by
				WHERE r.status IN ('approved','rejected') AND r.decided_at<>'' AND r.decided_by IS NOT NULL
				ORDER BY r.decided_at DESC,r.id DESC LIMIT ?1)
			UNION ALL
			SELECT * FROM (
				SELECT u.id,r.created_at,'leave.waiting',
					json_object('type',r.kind,'startDate',r.start_date,'endDate',r.end_date,'by',e.first_name||' '||e.last_name),
					r.id,NULL
				FROM leave_requests r JOIN employees e ON e.id=r.employee_id JOIN users u ON u.employee_id=e.manager_id
				WHERE r.status='pending'
				ORDER BY r.created_at DESC,r.id DESC LIMIT ?2))
		ORDER BY at,id`, target*2/3, target/3)
	return err
}
