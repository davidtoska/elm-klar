package main

// migration19 moves what each person keeps into klar-go's tables: the preferences somebody can
// read, and the notices of everyone with an account. The id is the order of the bell, so they are
// inserted oldest first. Notices to an employee without an account stay behind under a new name
// and are delivered with the account (deliverWaiting).
const migration19 = `
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at,dismissed_at)
  SELECT u.id,n.created_at,n.kind,n.params,n.entity,n.entity_id,n.read_at,n.dismissed_at
  FROM notifications n JOIN users u ON u.employee_id=n.employee_id ORDER BY n.created_at,n.id;
DELETE FROM notifications WHERE employee_id IN (SELECT employee_id FROM users);
ALTER TABLE notifications RENAME TO notifications_waiting;`
