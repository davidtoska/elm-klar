package main

import "database/sql"

// seedNotifications gives the bell something to show (plan 3.2: 3 000 rows in the full
// seed, 30 in the small): the answers to the newest decided requests, to their
// requesters, and the newest pending requests, to the manager who has to decide. One in
// three of the answers is still unread. They are made from the requests, so a title
// that names a request always has one.
func seedNotifications(tx *sql.Tx, employees int) error {
	target := 30
	if employees > 60 {
		target = 3000
	}
	if _, err := tx.Exec(`INSERT INTO notifications(employee_id,kind,params,entity,entity_id,created_at,read_at)
		SELECT r.employee_id,'leave.'||r.status,
			json_object('type',r.kind,'startDate',r.start_date,'endDate',r.end_date,'by',COALESCE(b.first_name||' '||b.last_name,'')),
			'leave',r.id,r.decided_at,CASE WHEN r.id%3=0 THEN NULL ELSE r.decided_at END
		FROM leave_requests r LEFT JOIN employees b ON b.id=r.decided_by
		WHERE r.status IN ('approved','rejected') AND r.decided_at<>'' AND r.decided_by IS NOT NULL
		ORDER BY r.decided_at DESC,r.id DESC LIMIT ?`, target*2/3); err != nil {
		return err
	}
	_, err := tx.Exec(`INSERT INTO notifications(employee_id,kind,params,entity,entity_id,created_at,read_at)
		SELECT e.manager_id,'leave.waiting',
			json_object('type',r.kind,'startDate',r.start_date,'endDate',r.end_date,'by',e.first_name||' '||e.last_name),
			'leave',r.id,r.created_at,NULL
		FROM leave_requests r JOIN employees e ON e.id=r.employee_id
		WHERE r.status='pending' AND e.manager_id IS NOT NULL
		ORDER BY r.created_at DESC,r.id DESC LIMIT ?`, target/3)
	return err
}
