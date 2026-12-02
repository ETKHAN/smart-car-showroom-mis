-- =====================================================================
-- 08_Indexing/indexes_benchmark.sql  -- run in the sqlite3 command-line shell:
--     sqlite3 showroom_mis.db ".read 08_Indexing/indexes_benchmark.sql"
-- (uses .timer / .eqp dot-commands). Needs the large data set from dml.sql.
-- Take screenshots of each EXPLAIN + Run Time for Indexing_Report.pdf.
-- =====================================================================
.timer on
.headers on
.mode column

.print '=== PART 1: WITH INDEXES (indexes.sql loaded) ==='
.print '--- Q1 model+branch+status lookup (composite index) ---'
EXPLAIN QUERY PLAN SELECT * FROM vehicles WHERE model='Civic' AND branch_id=1 AND status='Available';
SELECT COUNT(*) FROM vehicles WHERE model='Civic' AND branch_id=1 AND status='Available';
.print '--- Q2 ledger date range (idx_tx_timestamp) ---'
EXPLAIN QUERY PLAN SELECT SUM(amount) FROM financial_transactions WHERE tx_timestamp BETWEEN '2026-01-01' AND '2026-03-31';
SELECT SUM(amount) FROM financial_transactions WHERE tx_timestamp BETWEEN '2026-01-01' AND '2026-03-31';
.print '--- Q3 hot-lead worklist (composite) ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM inquiries WHERE branch_id=2 AND status='New' AND priority='Hot Lead';
SELECT COUNT(*) FROM inquiries WHERE branch_id=2 AND status='New' AND priority='Hot Lead';
.print '--- Q4 audit trace for one record ---'
EXPLAIN QUERY PLAN SELECT * FROM audit_logs WHERE table_affected='vehicles' AND record_id=11;
SELECT COUNT(*) FROM audit_logs WHERE table_affected='vehicles' AND record_id=11;
.print '--- Q5 low-cardinality filter (idx_vehicles_status: expected small / no gain) ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM vehicles WHERE status='Available';
SELECT COUNT(*) FROM vehicles WHERE status='Available';
.print '--- Q6 join through FK index (bookings.customer_id) ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM bookings WHERE customer_id=500;
SELECT COUNT(*) FROM bookings WHERE customer_id=500;

.print '--- Q7 outstanding-receivables style anti-join (queries.sql E8) ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM bookings k WHERE k.status='Confirmed' AND k.booking_id BETWEEN 6 AND 305 AND NOT EXISTS (SELECT 1 FROM financial_transactions ft WHERE ft.reference_id=k.booking_id AND ft.tx_type='Vehicle Sale');
SELECT COUNT(*) FROM bookings k WHERE k.status='Confirmed' AND k.booking_id BETWEEN 6 AND 305 AND NOT EXISTS (SELECT 1 FROM financial_transactions ft WHERE ft.reference_id=k.booking_id AND ft.tx_type='Vehicle Sale');

.print '=== PART 2: DROP all benchmark indexes (FULL TABLE SCANS expected) ==='
DROP INDEX idx_vehicles_branch;
DROP INDEX idx_vehicles_status;
DROP INDEX idx_vehicles_make;
DROP INDEX idx_vehicles_arrival;
DROP INDEX idx_tx_timestamp;
DROP INDEX idx_inquiries_status;
DROP INDEX idx_inquiries_created;
DROP INDEX idx_parts_branch;
DROP INDEX idx_audit_logged;
DROP INDEX idx_vehicles_model_branch_status;
DROP INDEX idx_vehicles_make_model;
DROP INDEX idx_inquiries_branch_status_prio;
DROP INDEX idx_inquiries_consultant_status;
DROP INDEX idx_tx_branch_type_ts;
DROP INDEX idx_parts_category_branch;
DROP INDEX idx_bookings_branch_status;
DROP INDEX idx_bookings_customer;
DROP INDEX idx_bookings_consultant;
DROP INDEX idx_jobs_workshop_status;
DROP INDEX idx_approvals_status_type;
DROP INDEX idx_audit_table_record;
DROP INDEX idx_movements_item;
DROP INDEX idx_alerts_part_status;
DROP INDEX idx_vehicles_available;
DROP INDEX idx_tx_reference;

.print '--- Q1 WITHOUT index ---'
EXPLAIN QUERY PLAN SELECT * FROM vehicles WHERE model='Civic' AND branch_id=1 AND status='Available';
SELECT COUNT(*) FROM vehicles WHERE model='Civic' AND branch_id=1 AND status='Available';
.print '--- Q2 WITHOUT index ---'
EXPLAIN QUERY PLAN SELECT SUM(amount) FROM financial_transactions WHERE tx_timestamp BETWEEN '2026-01-01' AND '2026-03-31';
SELECT SUM(amount) FROM financial_transactions WHERE tx_timestamp BETWEEN '2026-01-01' AND '2026-03-31';
.print '--- Q3 WITHOUT index ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM inquiries WHERE branch_id=2 AND status='New' AND priority='Hot Lead';
SELECT COUNT(*) FROM inquiries WHERE branch_id=2 AND status='New' AND priority='Hot Lead';
.print '--- Q4 WITHOUT index ---'
EXPLAIN QUERY PLAN SELECT * FROM audit_logs WHERE table_affected='vehicles' AND record_id=11;
SELECT COUNT(*) FROM audit_logs WHERE table_affected='vehicles' AND record_id=11;
.print '--- Q5 WITHOUT index ---'
SELECT COUNT(*) FROM vehicles WHERE status='Available';
.print '--- Q6 WITHOUT index ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM bookings WHERE customer_id=500;
SELECT COUNT(*) FROM bookings WHERE customer_id=500;

.print '--- Q7 WITHOUT index (expect a full scan of the ledger per booking = very slow) ---'
EXPLAIN QUERY PLAN SELECT COUNT(*) FROM bookings k WHERE k.status='Confirmed' AND k.booking_id BETWEEN 6 AND 305 AND NOT EXISTS (SELECT 1 FROM financial_transactions ft WHERE ft.reference_id=k.booking_id AND ft.tx_type='Vehicle Sale');
SELECT COUNT(*) FROM bookings k WHERE k.status='Confirmed' AND k.booking_id BETWEEN 6 AND 305 AND NOT EXISTS (SELECT 1 FROM financial_transactions ft WHERE ft.reference_id=k.booking_id AND ft.tx_type='Vehicle Sale');

.print '=== PART 3: WRITE OVERHEAD (100,000 inserts, same data, with vs without 5 indexes) ==='
CREATE TABLE bench_noidx (id INTEGER PRIMARY KEY, model TEXT, make TEXT, branch_id INT, status TEXT, arrival_date TEXT);
CREATE TABLE bench_idx   (id INTEGER PRIMARY KEY, model TEXT, make TEXT, branch_id INT, status TEXT, arrival_date TEXT);
CREATE INDEX b1 ON bench_idx(branch_id);
CREATE INDEX b2 ON bench_idx(status);
CREATE INDEX b3 ON bench_idx(make);
CREATE INDEX b4 ON bench_idx(arrival_date);
CREATE INDEX b5 ON bench_idx(model, branch_id, status);
.print '--- INSERT 100k rows, NO indexes ---'
WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM s WHERE n<100000)
INSERT INTO bench_noidx SELECT n, 'M'||(n%10), 'K'||(n%5), 1+n%3, CASE n%5 WHEN 0 THEN 'Reserved' ELSE 'Available' END, date('2025-01-01','+'||(n%600)||' days') FROM s;
.print '--- INSERT 100k rows, 5 INDEXES ---'
WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM s WHERE n<100000)
INSERT INTO bench_idx SELECT n, 'M'||(n%10), 'K'||(n%5), 1+n%3, CASE n%5 WHEN 0 THEN 'Reserved' ELSE 'Available' END, date('2025-01-01','+'||(n%600)||' days') FROM s;
.print '--- UPDATE status on 20k rows, NO indexes ---'
UPDATE bench_noidx SET status='Sold' WHERE id % 5 = 0;
.print '--- UPDATE status on 20k rows, 5 INDEXES (index b2 and b5 must be maintained) ---'
UPDATE bench_idx SET status='Sold' WHERE id % 5 = 0;
DROP TABLE bench_noidx;
DROP TABLE bench_idx;

.print '=== PART 4: rebuilding the real indexes ==='
.timer off
.read 08_Indexing/indexes.sql
