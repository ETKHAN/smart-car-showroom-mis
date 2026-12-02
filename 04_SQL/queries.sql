-- =====================================================================
-- Smart Car Showroom MIS  |  04_SQL/queries.sql   (SQLite 3)
-- Read-only analytical / operational queries (run after the full build).
-- Sections: A Inquiries  B Bookings & Sales  C Inventory  D Workshops
--           E Finance  F Approvals & Audit  G Operational helpers
-- =====================================================================

-- ============================ A. INQUIRIES ===========================

-- A1. Lead pipeline: count per status per branch
SELECT b.branch_name, i.status, COUNT(*) AS leads
  FROM inquiries i JOIN branches b ON b.branch_id = i.branch_id
 GROUP BY b.branch_name, i.status
 ORDER BY b.branch_name, leads DESC;

-- A2. Hot / ready-to-buy leads still open, newest first (prioritisation)
SELECT i.inquiry_id, c.full_name, i.interested_model, i.priority, i.status, i.created_at
  FROM inquiries i JOIN customers c ON c.customer_id = i.customer_id
 WHERE i.priority = 'Hot Lead' AND i.status IN ('New', 'Contacted', 'Test Drive', 'Negotiation')
 ORDER BY i.created_at DESC
 LIMIT 20;

-- A3. Inquiry inflow per day for the last 14 days of data (high-frequency inserts)
SELECT date(created_at) AS day, COUNT(*) AS inquiries
  FROM inquiries
 WHERE created_at >= date((SELECT MAX(created_at) FROM inquiries), '-14 days')
 GROUP BY day ORDER BY day;

-- A4. Conversion rate by inquiry type (Booked + Delivered over all leads)
SELECT inquiry_type, COUNT(*) AS leads,
       SUM(CASE WHEN status IN ('Booked', 'Delivered') THEN 1 ELSE 0 END) AS converted,
       ROUND(SUM(CASE WHEN status IN ('Booked', 'Delivered') THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 2) AS conversion_pct
  FROM inquiries GROUP BY inquiry_type;

-- A5. Average lead response time (minutes) by branch and priority
SELECT * FROM vw_lead_response_summary ORDER BY branch_name, avg_response_minutes;

-- A6. Leads waiting for first contact for more than 24 hours (SLA breach candidates)
SELECT i.inquiry_id, b.branch_name, i.priority, i.created_at,
       ROUND((julianday('now') - julianday(i.created_at)) * 24) AS hours_waiting
  FROM inquiries i JOIN branches b ON b.branch_id = i.branch_id
 WHERE i.status = 'New' AND i.first_contacted_at IS NULL
 ORDER BY hours_waiting DESC LIMIT 10;

-- A7. Customers with more than one inquiry (repeat customers) - subquery + HAVING
SELECT c.customer_id, c.full_name, COUNT(*) AS inquiry_count
  FROM customers c JOIN inquiries i ON i.customer_id = c.customer_id
 GROUP BY c.customer_id HAVING COUNT(*) > 5
 ORDER BY inquiry_count DESC LIMIT 10;

-- ======================= B. BOOKINGS & SALES =========================

-- B1. Sales statistics by branch and model (top 10 by revenue)
SELECT * FROM vw_sales_by_branch_model ORDER BY revenue DESC LIMIT 10;

-- B2. Booking status breakdown per branch
SELECT b.branch_name, k.status, COUNT(*) AS bookings, SUM(k.booking_amount) AS advance_total
  FROM bookings k JOIN branches b ON b.branch_id = k.branch_id
 GROUP BY b.branch_name, k.status ORDER BY b.branch_name;

-- B3. Payment mode mix of completed sales
SELECT payment_mode, COUNT(*) AS sales, ROUND(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM bookings WHERE status = 'Completed'), 1) AS pct
  FROM bookings WHERE status = 'Completed' GROUP BY payment_mode;

-- B4. Consultant leaderboard (sales + conversion)
SELECT * FROM vw_consultant_performance ORDER BY total_sales_count DESC;

-- B5. Bookings still waiting for approval (discount above consultant limit)
SELECT k.booking_id, c.full_name AS customer, v.make || ' ' || v.model AS car, k.discount_amount, sc.discount_limit
  FROM bookings k
  JOIN customers c ON c.customer_id = k.customer_id
  JOIN vehicles v ON v.vehicle_id = k.vehicle_id
  JOIN sales_consultants sc ON sc.consultant_id = k.consultant_id
 WHERE k.status = 'Pending Approval';

-- B6. Delivery-time analytics (booking -> delivery, days) by branch
SELECT branch_name, SUM(deliveries) AS deliveries, ROUND(AVG(avg_delivery_days), 1) AS avg_days
  FROM vw_delivery_time GROUP BY branch_name;

-- B7. Customers who bought more than one vehicle (should be few) - nested subquery
SELECT full_name, cnic FROM customers
 WHERE customer_id IN (SELECT customer_id FROM bookings WHERE status = 'Completed' GROUP BY customer_id HAVING COUNT(*) > 1)
 LIMIT 10;

-- ========================= C. INVENTORY ==============================

-- C1. Live stock availability per branch and model (what the dashboard shows)
SELECT b.branch_name, v.make, v.model, COUNT(*) AS available_units
  FROM vehicles v JOIN branches b ON b.branch_id = v.branch_id
 WHERE v.status = 'Available'
 GROUP BY b.branch_name, v.make, v.model
 ORDER BY b.branch_name, available_units DESC LIMIT 15;

-- C2. Vehicle allocation: available vs reserved vs in-transit vs sold vs delivered
SELECT * FROM vw_vehicle_allocation;

-- C3. Inventory utilisation per branch (vehicles + parts value)
SELECT * FROM vw_inventory_utilization;

-- C4. Stock ageing buckets per branch
SELECT branch_name, age_bucket, COUNT(*) AS vehicles, SUM(selling_price) AS capital_locked
  FROM vw_stock_ageing GROUP BY branch_name, age_bucket ORDER BY branch_name, age_bucket;

-- C5. Oldest unsold vehicles (candidates for discount campaigns)
SELECT vin_chassis, make, model, branch_name, age_days FROM vw_stock_ageing ORDER BY age_days DESC LIMIT 10;

-- C6. Threshold alerts: parts below minimum stock
SELECT part_code, part_name, branch_name, stock_qty, min_threshold, shortfall
  FROM vw_low_stock_parts ORDER BY shortfall DESC LIMIT 15;

-- C7. Open stock alerts with part details
SELECT sa.alert_id, p.part_code, p.part_name, sa.stock_qty, sa.min_threshold, sa.created_at
  FROM stock_alerts sa JOIN parts_inventory p ON p.part_id = sa.part_id
 WHERE sa.status = 'Open' ORDER BY sa.created_at DESC LIMIT 10;

-- C8. Parts issued vs consumed (ledger)
SELECT * FROM vw_parts_issued_vs_consumed WHERE qty_issued > 0;

-- C9. Pending / in-progress inter-branch transfers
SELECT t.transfer_id, v.vin_chassis, v.model, bf.branch_name AS from_branch, bt.branch_name AS to_branch, t.status, t.requested_at
  FROM inter_branch_transfers t
  JOIN vehicles v ON v.vehicle_id = t.vehicle_id
  JOIN branches bf ON bf.branch_id = t.from_branch_id
  JOIN branches bt ON bt.branch_id = t.to_branch_id
 WHERE t.status IN ('Pending Approval', 'Approved', 'In-Transit');

-- C10. Stock ledger for one vehicle (traceability)
SELECT movement_id, movement_type, branch_id, reference, logged_at FROM stock_movements WHERE item_type = 'Vehicle' AND item_id = 13 ORDER BY movement_id;

-- ========================= D. WORKSHOPS ==============================

-- D1. Bay utilisation and queue per workshop
SELECT * FROM vw_workshop_load;

-- D2. Jobs needing escalation (urgent or open > 48h)
SELECT * FROM vw_overdue_jobs ORDER BY hours_open DESC LIMIT 10;

-- D3. Jobs by type and status per branch
SELECT b.branch_name, sj.job_type, sj.status, COUNT(*) AS jobs, ROUND(AVG(sj.estimated_cost)) AS avg_estimate
  FROM service_jobs sj JOIN workshops w ON w.workshop_id = sj.workshop_id JOIN branches b ON b.branch_id = w.branch_id
 GROUP BY b.branch_name, sj.job_type, sj.status ORDER BY b.branch_name, jobs DESC;

-- D4. Average turnaround (hours) of completed jobs per branch
SELECT b.branch_name, ROUND(AVG((julianday(sj.completed_at) - julianday(sj.created_at)) * 24), 1) AS avg_turnaround_hours
  FROM service_jobs sj JOIN workshops w ON w.workshop_id = sj.workshop_id JOIN branches b ON b.branch_id = w.branch_id
 WHERE sj.status = 'Completed' GROUP BY b.branch_name;

-- D5. Load balancing: branch with the most free bays (where to route a new job)
SELECT branch_name, free_bays, utilization_pct FROM vw_workshop_load ORDER BY free_bays DESC LIMIT 1;

-- D6. Customers with repeat service visits (top 10)
SELECT c.full_name, COUNT(*) AS visits, SUM(sj.estimated_cost) AS total_estimated
  FROM service_jobs sj JOIN customers c ON c.customer_id = sj.customer_id
 GROUP BY c.customer_id ORDER BY visits DESC, total_estimated DESC LIMIT 10;

-- ========================== E. FINANCE ===============================

-- E1. Revenue by transaction category per branch
SELECT b.branch_name, ft.tx_type, COUNT(*) AS tx_count, SUM(ft.amount) AS total
  FROM financial_transactions ft JOIN branches b ON b.branch_id = ft.branch_id
 GROUP BY b.branch_name, ft.tx_type ORDER BY b.branch_name, total DESC;

-- E2. Monthly financial summary for one branch (last 6 months of data)
SELECT month, tx_type, tx_count, total_amount
  FROM vw_financial_summary
 WHERE branch_name = 'Islamabad Flagship Motors' AND month >= '2026-06' ORDER BY month, tx_type;

-- E3. Budget tracking this month (expense + procurement vs budget)
SELECT * FROM vw_branch_budget_tracking;

-- E4. Gross profit per branch (finance view)
SELECT * FROM vw_branch_profit;

-- E5. Most / least profitable models (margin %)
SELECT make || ' ' || model AS car, COUNT(*) AS units,
       ROUND(AVG((selling_price - purchase_cost) * 100.0 / selling_price), 2) AS avg_margin_pct
  FROM vehicles GROUP BY make, model ORDER BY avg_margin_pct DESC;

-- E6. Invoices for a customer (booking advance + sale), via booking reference
SELECT c.full_name, ft.invoice_number, ft.tx_type, ft.amount, ft.tx_timestamp
  FROM financial_transactions ft
  JOIN bookings k ON k.booking_id = ft.reference_id AND ft.tx_type IN ('Booking Advance', 'Vehicle Sale', 'Refund')
  JOIN customers c ON c.customer_id = k.customer_id
 WHERE c.customer_id = 4 ORDER BY ft.tx_timestamp;

-- E7. Refunds issued with their approval trail
SELECT ft.invoice_number, ft.amount, ar.request_id, ar.status, au.full_name AS approved_by
  FROM financial_transactions ft
  JOIN approval_requests ar ON ar.request_type = 'Booking Refund' AND ar.target_id = ft.reference_id
  LEFT JOIN users au ON au.user_id = ar.approved_by
 WHERE ft.tx_type = 'Refund';

-- E8. Booking advances not yet followed by a sale payment (outstanding receivables)
SELECT k.booking_id, c.full_name, k.booking_amount AS advance_paid, v.selling_price - k.discount_amount - k.booking_amount AS balance_due
  FROM bookings k
  JOIN customers c ON c.customer_id = k.customer_id
  JOIN vehicles v ON v.vehicle_id = k.vehicle_id
 WHERE k.status = 'Confirmed'
   AND NOT EXISTS (SELECT 1 FROM financial_transactions ft WHERE ft.reference_id = k.booking_id AND ft.tx_type = 'Vehicle Sale')
 ORDER BY balance_due DESC LIMIT 10;

-- ===================== F. APPROVALS & AUDIT ==========================

-- F1. Approval workflow report
SELECT * FROM vw_approval_report;

-- F2. Pending approvals with age
SELECT request_id, request_type, details, requested_by_name,
       ROUND((julianday('now') - julianday(created_at)) * 24) AS hours_pending
  FROM vw_approval_history WHERE status = 'Pending' ORDER BY created_at;

-- F3. Audit trail for one record (full traceability)
SELECT log_id, action, details, logged_at FROM audit_logs WHERE table_affected = 'bookings' AND record_id = 4 ORDER BY log_id;

-- F4. Most active actions in the audit log
SELECT action, COUNT(*) AS occurrences FROM audit_logs GROUP BY action ORDER BY occurrences DESC;

-- ===================== G. OPERATIONAL HELPERS ========================

-- G1. Best consultant for a new lead in branch 1 (same rule the auto-assign trigger uses; Hot Lead -> top performer)
SELECT consultant_id, full_name, total_sales_count FROM vw_assignment_candidates
 WHERE branch_id = 1 ORDER BY total_sales_count DESC, consultant_id LIMIT 1;

-- G2. Consultant activity history for one consultant
SELECT activity_id, activity, old_status, new_status, logged_at FROM consultant_activity_log WHERE consultant_id = 3 ORDER BY activity_id;

-- G3. Safe, parameter-style booking availability check (what the booking form runs first)
SELECT vehicle_id, vin_chassis, status FROM vehicles WHERE vin_chassis = 'VIN-PK-9001';

-- G4. Escalation script (run manually / by scheduler): flag open jobs older than 48h.
--     UPDATE service_jobs SET status = 'Escalated'
--      WHERE status = 'In-Progress' AND (julianday('now') - julianday(created_at)) * 24 > 48;
