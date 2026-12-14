-- Rows of a database at schema version 2 (before S4), written by hand for
-- TestMigrateFromVersion2ThenEveryListAnswers200. The test creates the version 2 tables from
-- migrations 1 and 2, inserts the users (their salt and hash are computed there), then runs
-- this file, and finally opens the file with the current code so migration 3 and later run.
INSERT INTO accounts(id,code,name,kind,parent_id,postable,active,revision,created_at) VALUES
 (1,'1000','Assets','asset',NULL,0,1,1,'2025-01-01T00:00:00Z'),
 (2,'1920','Bank account','asset',1,1,1,3,'2025-01-01T00:00:00Z'),
 (3,'3000','Sales revenue','revenue',NULL,1,1,1,'2025-01-01T00:00:00Z');
INSERT INTO periods(id,label,start_date,end_date,status) VALUES
 (1,'2026-11','2026-11-01','2026-11-30','closed'),
 (2,'2026-12','2026-12-01','2026-12-31','open');
INSERT INTO customers(id,number,name,email,country,currency,vat_no,payment_days,active,revision,created_at) VALUES
 (1,'C-0001','Fjord Marine AS','post@fjord.example','NO','NOK','',30,1,2,'2025-01-01T00:00:00Z');
INSERT INTO journal_entries(id,number,entry_date,period_id,memo,currency,rate_ppm,total,base_total,line_count,status,source,created_by,created_at) VALUES
 (1,'JE-000001','2026-12-02',2,'Opening deposit','NOK',1000000,500000,500000,2,'posted','manual',1,'2026-12-02T08:00:00Z');
INSERT INTO journal_lines(entry_id,line_no,account_id,debit,credit,base_debit,base_credit,memo) VALUES
 (1,1,2,500000,0,500000,0,''),
 (1,2,3,0,500000,0,500000,'');
INSERT INTO invoices(id,number,kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,paid_amount,note,revision,created_by,created_at,updated_at) VALUES
 (1,'INV-000001','invoice',1,'2026-11-20','2026-12-05','NOK',1000000,'issued',400000,100000,500000,0,'',4,1,'2026-11-20T08:00:00Z','2026-11-20T08:00:00Z');
INSERT INTO invoice_lines(invoice_id,line_no,description,quantity,unit_price,vat_bp,net,vat) VALUES
 (1,1,'Consulting',4,100000,2500,400000,100000);
INSERT INTO bank_transactions(txn_date,description,reference,amount,currency) VALUES
 ('2026-12-03','Payment Fjord Marine','INV-000001',500000,'NOK');
INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,detail) VALUES
 ('2026-12-02T08:00:00Z',1,'Legacy Accountant','journal.post','journal',1,'JE-000001');
