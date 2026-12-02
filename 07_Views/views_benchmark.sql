-- =====================================================================
-- 07_Views/views_benchmark.sql -- views vs direct base-table queries
-- Run in sqlite3 shell:  sqlite3 showroom_mis.db ".read 07_Views/views_benchmark.sql"
-- Each pair returns the same result; compare "Run Time: real" values.
-- Run the file 2-3 times and use the warm-cache numbers in View_Latency_Report.pdf.
-- =====================================================================
.timer on
.headers on
.mode column

.print '--- B1 simple projection+join: VIEW ---'
SELECT COUNT(*), SUM(selling_price) FROM vw_consultant_vehicles WHERE branch_name = 'Lahore Gulberg Auto Hub' AND status = 'Available';
.print '--- B1 same query on BASE TABLES ---'
SELECT COUNT(*), SUM(v.selling_price) FROM vehicles v JOIN branches b ON v.branch_id = b.branch_id WHERE b.branch_name = 'Lahore Gulberg Auto Hub' AND v.status = 'Available';

.print '--- B2 computed margins: VIEW ---'
SELECT COUNT(*), AVG(margin_percent) FROM vw_finance_margins WHERE status = 'Sold';
.print '--- B2 BASE TABLES ---'
SELECT COUNT(*), AVG(ROUND((v.selling_price - v.purchase_cost) * 100.0 / v.selling_price, 2)) FROM vehicles v JOIN branches b ON v.branch_id = b.branch_id WHERE v.status = 'Sold';

.print '--- B3 aggregate dashboard view (correlated subquery over 100k ledger rows): VIEW ---'
SELECT * FROM vw_branch_mis_summary;
.print '--- B3 hand-written pre-aggregated equivalent (join to a grouped ledger) ---'
SELECT b.branch_id, b.branch_name, b.city, b.monthly_budget, v.total_vehicles, v.available_vehicles, v.sold_vehicles, v.reserved_vehicles, COALESCE(r.total_revenue, 0)
  FROM branches b
  LEFT JOIN (SELECT branch_id, COUNT(*) total_vehicles, SUM(status='Available') available_vehicles, SUM(status IN ('Sold','Delivered')) sold_vehicles, SUM(status='Reserved') reserved_vehicles FROM vehicles GROUP BY branch_id) v ON v.branch_id = b.branch_id
  LEFT JOIN (SELECT branch_id, SUM(amount) total_revenue FROM financial_transactions WHERE tx_type IN ('Vehicle Sale','Booking Advance','Service Billing') GROUP BY branch_id) r ON r.branch_id = b.branch_id;

.print '--- B4 sales by branch/model: VIEW ---'
SELECT * FROM vw_sales_by_branch_model WHERE branch_id = 1 ORDER BY revenue DESC LIMIT 5;
.print '--- B4 BASE TABLES ---'
SELECT b.branch_id, b.branch_name, v.make, v.model, COUNT(*), SUM(v.selling_price - k.discount_amount), ROUND(AVG(v.selling_price - k.discount_amount))
  FROM bookings k JOIN vehicles v ON v.vehicle_id = k.vehicle_id JOIN branches b ON b.branch_id = k.branch_id
 WHERE k.status = 'Completed' AND b.branch_id = 1 GROUP BY b.branch_id, v.make, v.model ORDER BY 6 DESC LIMIT 5;

.print '--- B5 monthly financial summary: VIEW ---'
SELECT * FROM vw_financial_summary WHERE month = '2026-06';
.print '--- B5 BASE TABLES ---'
SELECT b.branch_name, strftime('%Y-%m', ft.tx_timestamp) month, ft.tx_type, COUNT(*), SUM(ft.amount)
  FROM financial_transactions ft JOIN branches b ON b.branch_id = ft.branch_id
 WHERE strftime('%Y-%m', ft.tx_timestamp) = '2026-06' GROUP BY b.branch_name, month, ft.tx_type;

.print '--- B6 stock ageing report: VIEW ---'
SELECT age_bucket, COUNT(*) FROM vw_stock_ageing GROUP BY age_bucket;
.print '--- B6 BASE TABLES ---'
SELECT CASE WHEN julianday('now')-julianday(arrival_date) <= 30 THEN '0-30' WHEN julianday('now')-julianday(arrival_date) <= 60 THEN '31-60' WHEN julianday('now')-julianday(arrival_date) <= 90 THEN '61-90' ELSE '90+' END b, COUNT(*)
  FROM vehicles WHERE status = 'Available' GROUP BY b;

.print '--- B7 lead response summary: VIEW ---'
SELECT * FROM vw_lead_response_summary;
.print '--- B7 BASE TABLES ---'
SELECT b.branch_name, i.priority, COUNT(*), ROUND(AVG((julianday(i.first_contacted_at)-julianday(i.created_at))*1440),1)
  FROM inquiries i JOIN branches b ON b.branch_id = i.branch_id WHERE i.first_contacted_at IS NOT NULL GROUP BY b.branch_name, i.priority;

.print '--- B8 security: what a consultant can see via the view (no purchase_cost column) ---'
SELECT * FROM vw_consultant_vehicles LIMIT 3;
.print '--- B8 sensitive customer data masked ---'
SELECT * FROM vw_customer_masked LIMIT 3;
.timer off
