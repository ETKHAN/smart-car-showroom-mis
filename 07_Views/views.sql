-- =====================================================================
-- Smart Car Showroom MIS  |  07_Views/views.sql   (SQLite 3)
-- Section 1  Role-specific / security views (column hiding, masking)
-- Section 2  Operational views
-- Section 3  MIS reporting views (dashboard / drill-down sources)
-- =====================================================================

-- ======================= 1. SECURITY / RBAC VIEWS ====================

-- 1.1 Sales Consultant: vehicles WITHOUT purchase_cost / margin
CREATE VIEW vw_consultant_vehicles AS
SELECT v.vehicle_id, v.vin_chassis, v.make, v.model, v.variant, v.color, v.condition_type,
       v.selling_price, v.status, v.arrival_date, b.branch_name, b.city
  FROM vehicles v
  JOIN branches b ON v.branch_id = b.branch_id;

-- 1.2 Finance / Inventory / Admin: cost, margin and margin %
CREATE VIEW vw_finance_margins AS
SELECT v.vehicle_id, v.vin_chassis, v.make || ' ' || v.model AS car_name, b.branch_name,
       v.purchase_cost, v.selling_price,
       (v.selling_price - v.purchase_cost) AS gross_margin,
       ROUND((v.selling_price - v.purchase_cost) * 100.0 / v.selling_price, 2) AS margin_percent,
       v.status
  FROM vehicles v
  JOIN branches b ON v.branch_id = b.branch_id;

-- 1.3 Masked customer directory (CNIC / phone / email partially hidden) for non-finance roles
CREATE VIEW vw_customer_masked AS
SELECT customer_id, full_name,
       substr(cnic, 1, 5) || '-*******-' || substr(cnic, -1)           AS cnic_masked,
       substr(phone, 1, 4) || '-***' || substr(phone, -4)               AS phone_masked,
       CASE WHEN email IS NULL THEN NULL ELSE substr(email, 1, 2) || '***' || substr(email, instr(email, '@')) END AS email_masked
  FROM customers;

-- 1.4 Consultant lead worklist (masked contact details, no cost data)
CREATE VIEW vw_consultant_leads AS
SELECT i.inquiry_id, i.consultant_id, i.branch_id, c.full_name AS customer_name,
       substr(c.phone, 1, 4) || '-***' || substr(c.phone, -4) AS phone_masked,
       i.inquiry_type, i.interested_model, i.priority, i.status, i.created_at
  FROM inquiries i
  JOIN customers c ON c.customer_id = i.customer_id
 WHERE i.status NOT IN ('Delivered', 'Lost');

-- 1.5 Workshop Manager: jobs without customer PII or pricing beyond estimate
CREATE VIEW vw_workshop_jobs AS
SELECT sj.job_id, b.branch_name, sj.vehicle_reg_no, sj.job_type, sj.status, sj.estimated_cost,
       sj.created_at, sj.completed_at,
       ROUND((julianday('now') - julianday(sj.created_at)) * 24, 1) AS hours_open
  FROM service_jobs sj
  JOIN workshops w ON w.workshop_id = sj.workshop_id
  JOIN branches b  ON b.branch_id = w.branch_id;

-- ======================= 2. OPERATIONAL VIEWS ========================

-- 2.1 Available consultants for dynamic lead assignment
CREATE VIEW vw_assignment_candidates AS
SELECT sc.consultant_id, u.full_name, u.branch_id, sc.specialization, sc.status, sc.total_sales_count
  FROM sales_consultants sc
  JOIN users u ON u.user_id = sc.user_id
 WHERE sc.status = 'Available';

-- 2.2 Hot / ready-to-buy lead prioritisation
CREATE VIEW vw_hot_leads AS
SELECT i.inquiry_id, i.branch_id, b.branch_name, c.full_name AS customer_name, i.interested_model,
       i.priority, i.status, i.consultant_id, i.created_at
  FROM inquiries i
  JOIN customers c ON c.customer_id = i.customer_id
  JOIN branches b  ON b.branch_id = i.branch_id
 WHERE i.priority IN ('Hot Lead', 'High') AND i.status IN ('New', 'Contacted', 'Test Drive', 'Negotiation');

-- 2.3 Consultant performance history
CREATE VIEW vw_consultant_performance AS
SELECT sc.consultant_id, u.full_name, u.branch_id, sc.specialization, sc.status, sc.total_sales_count,
       (SELECT COUNT(*) FROM inquiries i WHERE i.consultant_id = sc.consultant_id)                     AS leads_handled,
       (SELECT COUNT(*) FROM inquiries i WHERE i.consultant_id = sc.consultant_id AND i.status IN ('Booked','Delivered')) AS leads_converted,
       (SELECT COUNT(*) FROM bookings k WHERE k.consultant_id = sc.consultant_id AND k.status = 'Completed') AS completed_bookings
  FROM sales_consultants sc
  JOIN users u ON u.user_id = sc.user_id;

-- 2.4 Workshop load balancing (free bays / utilisation / queue per branch)
CREATE VIEW vw_workshop_load AS
SELECT w.workshop_id, b.branch_id, b.branch_name, w.total_bays, w.occupied_bays,
       w.total_bays - w.occupied_bays AS free_bays,
       ROUND(w.occupied_bays * 100.0 / w.total_bays, 1) AS utilization_pct,
       (SELECT COUNT(*) FROM service_jobs sj WHERE sj.workshop_id = w.workshop_id AND sj.status = 'Queued')    AS queued_jobs,
       (SELECT COUNT(*) FROM service_jobs sj WHERE sj.workshop_id = w.workshop_id AND sj.status = 'Escalated') AS escalated_jobs
  FROM workshops w
  JOIN branches b ON b.branch_id = w.branch_id;

-- 2.5 Escalation: urgent jobs or jobs open > 48h
CREATE VIEW vw_overdue_jobs AS
SELECT sj.job_id, b.branch_name, sj.vehicle_reg_no, sj.job_type, sj.status, sj.created_at,
       ROUND((julianday('now') - julianday(sj.created_at)) * 24, 1) AS hours_open
  FROM service_jobs sj
  JOIN workshops w ON w.workshop_id = sj.workshop_id
  JOIN branches b  ON b.branch_id = w.branch_id
 WHERE sj.status IN ('Queued', 'In-Progress', 'Escalated')
   AND (sj.job_type = 'Urgent Repair' OR (julianday('now') - julianday(sj.created_at)) * 24 > 48);

-- 2.6 Low-stock parts (open threshold alerts)
CREATE VIEW vw_low_stock_parts AS
SELECT p.part_id, p.part_code, p.part_name, p.category, b.branch_name, p.stock_qty, p.min_threshold,
       p.min_threshold - p.stock_qty AS shortfall
  FROM parts_inventory p
  JOIN branches b ON b.branch_id = p.branch_id
 WHERE p.stock_qty <= p.min_threshold;

-- 2.7 Low stock of popular vehicle models (<=1 Available unit in a branch for a model sold >= 3 times)
CREATE VIEW vw_low_stock_models AS
SELECT v.branch_id, b.branch_name, v.make, v.model,
       SUM(CASE WHEN v.status = 'Available' THEN 1 ELSE 0 END)                 AS available_units,
       SUM(CASE WHEN v.status IN ('Sold', 'Delivered') THEN 1 ELSE 0 END)       AS units_sold
  FROM vehicles v
  JOIN branches b ON b.branch_id = v.branch_id
 GROUP BY v.branch_id, v.make, v.model
HAVING units_sold >= 3 AND available_units <= 1;

-- 2.8 Parts issued vs consumed (ledger based)
CREATE VIEW vw_parts_issued_vs_consumed AS
SELECT p.part_id, p.part_code, p.part_name, b.branch_name,
       COALESCE(SUM(CASE WHEN m.movement_type = 'Issue'   THEN m.qty END), 0) AS qty_issued,
       COALESCE(SUM(CASE WHEN m.movement_type = 'Consume' THEN m.qty END), 0) AS qty_consumed,
       COALESCE(SUM(CASE WHEN m.movement_type = 'Issue'   THEN m.qty END), 0)
     - COALESCE(SUM(CASE WHEN m.movement_type = 'Consume' THEN m.qty END), 0) AS qty_outstanding
  FROM parts_inventory p
  JOIN branches b ON b.branch_id = p.branch_id
  LEFT JOIN stock_movements m ON m.item_type = 'Part' AND m.item_id = p.part_id
 GROUP BY p.part_id;

-- 2.9 Vehicles allocated (reserved / in transit) vs sold / delivered per branch
CREATE VIEW vw_vehicle_allocation AS
SELECT b.branch_id, b.branch_name,
       SUM(CASE WHEN v.status = 'Available'  THEN 1 ELSE 0 END) AS available,
       SUM(CASE WHEN v.status = 'Reserved'   THEN 1 ELSE 0 END) AS reserved,
       SUM(CASE WHEN v.status = 'In-Transit' THEN 1 ELSE 0 END) AS in_transit,
       SUM(CASE WHEN v.status = 'Sold'       THEN 1 ELSE 0 END) AS sold,
       SUM(CASE WHEN v.status = 'Delivered'  THEN 1 ELSE 0 END) AS delivered
  FROM branches b
  LEFT JOIN vehicles v ON v.branch_id = b.branch_id
 GROUP BY b.branch_id;

-- ======================= 3. MIS REPORTING VIEWS ======================

-- 3.1 Executive branch summary (column names kept for the dashboard; 'sold' now = Sold + Delivered)
CREATE VIEW vw_branch_mis_summary AS
SELECT b.branch_id, b.branch_name, b.city, b.monthly_budget,
       COUNT(v.vehicle_id)                                                   AS total_vehicles,
       SUM(CASE WHEN v.status = 'Available' THEN 1 ELSE 0 END)               AS available_vehicles,
       SUM(CASE WHEN v.status IN ('Sold', 'Delivered') THEN 1 ELSE 0 END)    AS sold_vehicles,
       SUM(CASE WHEN v.status = 'Reserved' THEN 1 ELSE 0 END)                AS reserved_vehicles,
       COALESCE((SELECT SUM(amount) FROM financial_transactions ft
                  WHERE ft.branch_id = b.branch_id
                    AND ft.tx_type IN ('Vehicle Sale', 'Booking Advance', 'Service Billing')), 0) AS total_revenue
  FROM branches b
  LEFT JOIN vehicles v ON b.branch_id = v.branch_id
 GROUP BY b.branch_id;

-- 3.2 Sales by branch / model (drill-down: branch -> make -> model)
CREATE VIEW vw_sales_by_branch_model AS
SELECT b.branch_id, b.branch_name, v.make, v.model,
       COUNT(*)                                       AS units_sold,
       SUM(v.selling_price - k.discount_amount)       AS revenue,
       ROUND(AVG(v.selling_price - k.discount_amount)) AS avg_sale_price
  FROM bookings k
  JOIN vehicles v ON v.vehicle_id = k.vehicle_id
  JOIN branches b ON b.branch_id = k.branch_id
 WHERE k.status = 'Completed'
 GROUP BY b.branch_id, v.make, v.model;

-- 3.3 Inventory utilisation (% of stock moving)
CREATE VIEW vw_inventory_utilization AS
SELECT b.branch_id, b.branch_name,
       COUNT(v.vehicle_id) AS total_vehicles,
       SUM(CASE WHEN v.status <> 'Available' THEN 1 ELSE 0 END) AS utilised_vehicles,
       ROUND(SUM(CASE WHEN v.status <> 'Available' THEN 1 ELSE 0 END) * 100.0 / NULLIF(COUNT(v.vehicle_id), 0), 1) AS utilization_pct,
       (SELECT COUNT(*) FROM parts_inventory p WHERE p.branch_id = b.branch_id) AS part_lines,
       (SELECT COALESCE(SUM(p.stock_qty * p.unit_cost), 0) FROM parts_inventory p WHERE p.branch_id = b.branch_id) AS parts_stock_value
  FROM branches b
  LEFT JOIN vehicles v ON v.branch_id = b.branch_id
 GROUP BY b.branch_id;

-- 3.4 Stock ageing of unsold vehicles
CREATE VIEW vw_stock_ageing AS
SELECT v.vehicle_id, v.vin_chassis, v.make, v.model, b.branch_name, v.selling_price,
       CAST(julianday('now') - julianday(v.arrival_date) AS INTEGER) AS age_days,
       CASE WHEN julianday('now') - julianday(v.arrival_date) <= 30 THEN '0-30'
            WHEN julianday('now') - julianday(v.arrival_date) <= 60 THEN '31-60'
            WHEN julianday('now') - julianday(v.arrival_date) <= 90 THEN '61-90'
            ELSE '90+' END AS age_bucket
  FROM vehicles v
  JOIN branches b ON b.branch_id = v.branch_id
 WHERE v.status = 'Available';

-- 3.5 Lead response time (minutes from inquiry to first contact) per lead
CREATE VIEW vw_lead_response_time AS
SELECT i.inquiry_id, i.branch_id, i.priority, i.status, i.created_at, i.first_contacted_at,
       ROUND((julianday(i.first_contacted_at) - julianday(i.created_at)) * 1440, 1) AS response_minutes
  FROM inquiries i
 WHERE i.first_contacted_at IS NOT NULL;

-- 3.6 Lead response summary by branch and priority
CREATE VIEW vw_lead_response_summary AS
SELECT b.branch_name, i.priority, COUNT(*) AS leads_contacted,
       ROUND(AVG((julianday(i.first_contacted_at) - julianday(i.created_at)) * 1440), 1) AS avg_response_minutes
  FROM inquiries i
  JOIN branches b ON b.branch_id = i.branch_id
 WHERE i.first_contacted_at IS NOT NULL
 GROUP BY b.branch_name, i.priority;

-- 3.7 Delivery time (booking -> delivery) by branch and model
CREATE VIEW vw_delivery_time AS
SELECT b.branch_name, v.make, v.model, COUNT(*) AS deliveries,
       ROUND(AVG(julianday(k.delivered_at) - julianday(k.booked_at)), 1) AS avg_delivery_days
  FROM bookings k
  JOIN vehicles v ON v.vehicle_id = k.vehicle_id
  JOIN branches b ON b.branch_id = k.branch_id
 WHERE k.delivered_at IS NOT NULL
 GROUP BY b.branch_name, v.make, v.model;

-- 3.8 Financial summary per branch / month / transaction type (categorised)
CREATE VIEW vw_financial_summary AS
SELECT b.branch_name, strftime('%Y-%m', ft.tx_timestamp) AS month, ft.tx_type,
       COUNT(*) AS tx_count, SUM(ft.amount) AS total_amount
  FROM financial_transactions ft
  JOIN branches b ON b.branch_id = ft.branch_id
 GROUP BY b.branch_name, month, ft.tx_type;

-- 3.9 Budget tracking: current-month spend vs branch budget
CREATE VIEW vw_branch_budget_tracking AS
SELECT b.branch_id, b.branch_name, b.monthly_budget,
       COALESCE((SELECT SUM(amount) FROM financial_transactions ft
                  WHERE ft.branch_id = b.branch_id AND ft.tx_type IN ('Expense', 'Procurement')
                    AND strftime('%Y-%m', ft.tx_timestamp) = strftime('%Y-%m', 'now')), 0) AS spent_this_month,
       b.monthly_budget - COALESCE((SELECT SUM(amount) FROM financial_transactions ft
                  WHERE ft.branch_id = b.branch_id AND ft.tx_type IN ('Expense', 'Procurement')
                    AND strftime('%Y-%m', ft.tx_timestamp) = strftime('%Y-%m', 'now')), 0) AS remaining_budget
  FROM branches b;

-- 3.10 Gross profit per branch (finance only: uses purchase cost)
CREATE VIEW vw_branch_profit AS
SELECT b.branch_id, b.branch_name,
       COUNT(*) AS vehicles_sold,
       SUM(v.selling_price - k.discount_amount)                    AS sales_revenue,
       SUM(v.purchase_cost)                                        AS cost_of_vehicles,
       SUM(v.selling_price - k.discount_amount - v.purchase_cost)  AS gross_profit
  FROM bookings k
  JOIN vehicles v ON v.vehicle_id = k.vehicle_id
  JOIN branches b ON b.branch_id = k.branch_id
 WHERE k.status = 'Completed'
 GROUP BY b.branch_id;

-- 3.11 Approval workflow report (volume, decisions, resolution time)
CREATE VIEW vw_approval_report AS
SELECT request_type,
       COUNT(*)                                                  AS total_requests,
       SUM(CASE WHEN status = 'Pending'  THEN 1 ELSE 0 END)      AS pending,
       SUM(CASE WHEN status = 'Approved' THEN 1 ELSE 0 END)      AS approved,
       SUM(CASE WHEN status = 'Rejected' THEN 1 ELSE 0 END)      AS rejected,
       ROUND(AVG(CASE WHEN resolved_at IS NOT NULL
                      THEN (julianday(resolved_at) - julianday(created_at)) * 24 END), 1) AS avg_hours_to_decide
  FROM approval_requests
 GROUP BY request_type;

-- 3.12 Approval history with names (traceability)
CREATE VIEW vw_approval_history AS
SELECT ar.request_id, ar.request_type, ar.target_id, ar.details, ar.status,
       ru.full_name AS requested_by_name, au.full_name AS decided_by_name,
       ar.created_at, ar.resolved_at
  FROM approval_requests ar
  JOIN users ru ON ru.user_id = ar.requested_by
  LEFT JOIN users au ON au.user_id = ar.approved_by;

-- 3.13 Lead funnel (pipeline counts by branch)
CREATE VIEW vw_lead_funnel AS
SELECT b.branch_name, i.status, COUNT(*) AS leads
  FROM inquiries i
  JOIN branches b ON b.branch_id = i.branch_id
 GROUP BY b.branch_name, i.status;
