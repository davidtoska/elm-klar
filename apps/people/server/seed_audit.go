package main

import "time"

// seedAudit writes the audit rows the leave of the last 120 days would have left: one for
// the request and one for the decision, in the words of the handlers. The older years of
// the demo company have their history in the records themselves, not in the log.
func seedAudit(tx *seedTx, today time.Time) error {
	_, err := tx.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary)
SELECT at,user_id,user_name,action,'leave',id,summary FROM (
	SELECT l.created_at AS at,u.id AS user_id,e.first_name||' '||e.last_name AS user_name,'create' AS action,l.id AS id,0 AS step,
		CASE WHEN l.kind='sick' THEN 'Registered ' ELSE 'Requested ' END||printf('%g',l.amount_c/100.0)||' days of '||l.kind||' leave for '||e.first_name||' '||e.last_name||' from '||l.start_date AS summary
	FROM leave_requests l JOIN employees e ON e.id=l.employee_id LEFT JOIN users u ON u.employee_id=e.id
	WHERE l.created_at>=?1 AND l.created_at<?2
	UNION ALL
	SELECT l.decided_at,u.id,m.first_name||' '||m.last_name,CASE l.status WHEN 'rejected' THEN 'reject' ELSE 'approve' END,l.id,1,
		CASE l.status WHEN 'rejected' THEN 'Rejected the '||l.kind||' leave of '||e.first_name||' '||e.last_name||': '||l.decision_comment
			ELSE 'Approved the '||l.kind||' leave of '||e.first_name||' '||e.last_name||' from '||l.start_date END
	FROM leave_requests l JOIN employees e ON e.id=l.employee_id JOIN employees m ON m.id=l.decided_by LEFT JOIN users u ON u.employee_id=m.id
	WHERE l.status IN ('approved','rejected') AND l.kind<>'sick' AND l.decided_at>=?1 AND l.decided_at<?2
) ORDER BY at,id,step`, today.AddDate(0, 0, -120).Format(dateLayout), today.Format(dateLayout))
	return err
}
