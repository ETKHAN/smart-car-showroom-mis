-- =====================================================================
-- 06_Triggers/triggers_demo.sql  -  use cases with BEFORE / AFTER output
-- Run on a FRESH database (ddl -> dml -> triggers -> views -> indexes):
--     sqlite3 showroom_mis.db ".read 06_Triggers/triggers_demo.sql"
-- Lines marked EXPECTED FAILURE must print a "BUSINESS RULE / APPROVAL /
-- AUTHORISATION" error; the surrounding ROLLBACK leaves data unchanged.
-- Screenshot each use case for Triggers_Report.pdf.
-- =====================================================================
PRAGMA foreign_keys = ON;

-- UC-1  trg_prevent_double_booking, trg_after_booking_insert, trg_vehicle_status_audit
SELECT '--- UC-1 BEFORE ---' AS step;
SELECT vehicle_id, status FROM vehicles WHERE vehicle_id = 6;
SELECT consultant_id, status FROM sales_consultants WHERE consultant_id = 1;
BEGIN;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode)
VALUES (12, 6, 1, 1, 800000, 0, 'Full Cash');
COMMIT;
SELECT '--- UC-1 AFTER (vehicle Reserved, consultant Busy, audit + stock ledger written) ---' AS step;
SELECT vehicle_id, status FROM vehicles WHERE vehicle_id = 6;
SELECT consultant_id, status FROM sales_consultants WHERE consultant_id = 1;
SELECT action, details FROM audit_logs ORDER BY log_id DESC LIMIT 3;
SELECT movement_type, branch_id, reference FROM stock_movements WHERE item_type = 'Vehicle' AND item_id = 6;
SELECT '--- UC-1b second customer, same chassis (EXPECTED FAILURE) ---' AS step;
BEGIN;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode)
VALUES (3, 6, 1, 1, 800000, 0, 'Bank Leasing');
ROLLBACK;

-- UC-2  trg_booking_cancelled : cancellation releases vehicle + consultant, re-opens lead
SELECT '--- UC-2 cancel booking ---' AS step;
BEGIN;
UPDATE bookings SET status = 'Cancelled' WHERE vehicle_id = 6 AND status = 'Confirmed';
COMMIT;
SELECT vehicle_id, status FROM vehicles WHERE vehicle_id = 6;
SELECT consultant_id, status FROM sales_consultants WHERE consultant_id = 1;
SELECT '--- UC-2b cancelled booking cannot be revived (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE bookings SET status = 'Confirmed' WHERE vehicle_id = 6 AND status = 'Cancelled';
ROLLBACK;
SELECT '--- UC-2c the released vehicle can be booked again ---' AS step;
BEGIN;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode)
VALUES (3, 6, 1, 1, 800000, 0, 'Bank Leasing');
COMMIT;
SELECT vehicle_id, status FROM vehicles WHERE vehicle_id = 6;

-- UC-3  trg_booking_discount_limit
SELECT '--- UC-3 discount above consultant limit as Confirmed (EXPECTED FAILURE) ---' AS step;
BEGIN;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
VALUES (5, 2, 1, 1, 900000, 250000, 'Full Cash', 'Confirmed');
ROLLBACK;

-- UC-4  trg_fin_prevent_invalid_sale / trg_after_vehicle_sale / trg_after_financial_tx
SELECT '--- UC-4a sale against a Cancelled booking (EXPECTED FAILURE) ---' AS step;
BEGIN;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (3, 5, 'Vehicle Sale', 1000, 'TEST-BAD-1', 5);   -- booking 5 is Cancelled
ROLLBACK;
SELECT '--- UC-4b valid sale BEFORE ---' AS step;
SELECT v.status AS vehicle, k.status AS booking, sc.status AS consultant, sc.total_sales_count
  FROM bookings k JOIN vehicles v ON v.vehicle_id = k.vehicle_id JOIN sales_consultants sc ON sc.consultant_id = k.consultant_id
 WHERE k.vehicle_id = 6 AND k.status = 'Confirmed';
BEGIN;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, (SELECT booking_id FROM bookings WHERE vehicle_id = 6 AND status = 'Confirmed'), 'Vehicle Sale', 4750000, 'INV-UC4', 5);
COMMIT;
SELECT '--- UC-4b valid sale AFTER ---' AS step;
SELECT v.status AS vehicle, k.status AS booking, sc.status AS consultant, sc.total_sales_count
  FROM bookings k JOIN vehicles v ON v.vehicle_id = k.vehicle_id JOIN sales_consultants sc ON sc.consultant_id = k.consultant_id
 WHERE k.vehicle_id = 6 AND k.status = 'Completed';
SELECT action, details FROM audit_logs ORDER BY log_id DESC LIMIT 2;

-- UC-5  trg_booking_delivery_guard / trg_booking_delivered
SELECT '--- UC-5a deliver a vehicle that was never sold (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE bookings SET delivered_at = CURRENT_TIMESTAMP WHERE booking_id = 1;   -- booking 1 = Reserved Fortuner
ROLLBACK;
SELECT '--- UC-5b deliver the sold vehicle ---' AS step;
BEGIN;
UPDATE bookings SET delivered_at = CURRENT_TIMESTAMP WHERE vehicle_id = 6 AND status = 'Completed';
COMMIT;
SELECT v.status AS vehicle, sc.status AS consultant FROM vehicles v, sales_consultants sc WHERE v.vehicle_id = 6 AND sc.consultant_id = 1;

-- UC-6  trg_vehicle_status_guard
SELECT '--- UC-6 illegal lifecycle jump Available -> Sold (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE vehicles SET status = 'Sold' WHERE vehicle_id = 2;
ROLLBACK;

-- UC-7  parts: trg_prevent_negative_stock, trg_part_stock_movement, trg_low_stock_alert, trg_low_stock_resolve
SELECT '--- UC-7a negative stock (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE parts_inventory SET stock_qty = stock_qty - 50 WHERE part_code = 'ACC-102';
ROLLBACK;
SELECT '--- UC-7b issue crosses threshold -> alert ---' AS step;
SELECT part_code, stock_qty, min_threshold FROM parts_inventory WHERE part_code = 'PRT-006';
BEGIN;
UPDATE parts_inventory SET stock_qty = stock_qty - 25 WHERE part_code = 'PRT-006';
COMMIT;
SELECT part_code, stock_qty FROM parts_inventory WHERE part_code = 'PRT-006';
SELECT status, stock_qty, min_threshold FROM stock_alerts WHERE part_id = (SELECT part_id FROM parts_inventory WHERE part_code = 'PRT-006');
SELECT '--- UC-7c restock resolves the alert ---' AS step;
BEGIN;
UPDATE parts_inventory SET stock_qty = stock_qty + 40 WHERE part_code = 'PRT-006';
COMMIT;
SELECT status, resolved_at FROM stock_alerts WHERE part_id = (SELECT part_id FROM parts_inventory WHERE part_code = 'PRT-006');
SELECT movement_type, qty, reference FROM stock_movements WHERE item_type = 'Part' AND item_id = (SELECT part_id FROM parts_inventory WHERE part_code = 'PRT-006');

-- UC-8  finance rules: procurement approval, budget alert
SELECT '--- UC-8a procurement > 2M without approved request (EXPECTED FAILURE) ---' AS step;
BEGIN;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, NULL, 'Procurement', 3000000, 'PO-UC8A', 5);
ROLLBACK;
SELECT '--- UC-8b same order against approved request #3 ---' AS step;
BEGIN;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, 3, 'Procurement', 3000000, 'PO-UC8B', 5);
COMMIT;
SELECT action, details FROM audit_logs WHERE action IN ('BUDGET_EXCEEDED', 'FINANCIAL_TX_Procurement') ORDER BY log_id DESC LIMIT 3;

-- UC-9  lead rules: trg_auto_assign_consultant + trg_consultant_assigned_insert
SELECT '--- UC-9 Hot Lead in branch 1 is auto-assigned to the best Available consultant of that branch ---' AS step;
SELECT consultant_id, status FROM sales_consultants ORDER BY consultant_id;
BEGIN;
INSERT INTO inquiries (customer_id, branch_id, inquiry_type, interested_model, priority) VALUES (6, 1, 'Purchase', 'Toyota Corolla', 'Hot Lead');
COMMIT;
SELECT inquiry_id, consultant_id, status FROM inquiries ORDER BY inquiry_id DESC LIMIT 1;
SELECT consultant_id, status FROM sales_consultants WHERE consultant_id = 1;

-- UC-10  approvals: authorisation + immutability + execution only after approval
SELECT '--- UC-10a Sales Consultant tries to approve (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE approval_requests SET status = 'Approved', approved_by = 6 WHERE request_id = 1;
ROLLBACK;
SELECT '--- UC-10b resolved request cannot be flipped (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE approval_requests SET status = 'Rejected', approved_by = 1 WHERE request_id = 3;
ROLLBACK;
SELECT '--- UC-10c rejecting a High Discount cancels the booking and frees the car ---' AS step;
SELECT k.booking_id, k.status, v.status AS vehicle FROM bookings k JOIN vehicles v ON v.vehicle_id = k.vehicle_id WHERE k.booking_id = 4;
BEGIN;
UPDATE approval_requests SET status = 'Rejected', approved_by = 5 WHERE request_id = 1;
COMMIT;
SELECT k.booking_id, k.status, v.status AS vehicle FROM bookings k JOIN vehicles v ON v.vehicle_id = k.vehicle_id WHERE k.booking_id = 4;

-- UC-11  workshop: urgent escalation, bay guard, completion releases bay
SELECT '--- UC-11a urgent repair is auto-escalated ---' AS step;
BEGIN;
INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status) VALUES (3, 1, 'KHI-UC11', 'Urgent Repair', 50000, 'In-Progress');
UPDATE workshops SET occupied_bays = occupied_bays + 1 WHERE workshop_id = 3;
COMMIT;
SELECT job_id, status FROM service_jobs WHERE vehicle_reg_no = 'KHI-UC11';
SELECT '--- UC-11b full workshop rejects an In-Progress job (EXPECTED FAILURE) ---' AS step;
BEGIN;
UPDATE workshops SET occupied_bays = total_bays WHERE workshop_id = 3;
INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status) VALUES (3, 2, 'KHI-UC11B', 'Routine Service', 9000, 'In-Progress');
ROLLBACK;
SELECT workshop_id, total_bays, occupied_bays FROM workshops WHERE workshop_id = 3;
SELECT '--- UC-11c completing the job releases the bay ---' AS step;
BEGIN;
UPDATE service_jobs SET status = 'Completed' WHERE vehicle_reg_no = 'KHI-UC11';
COMMIT;
SELECT workshop_id, occupied_bays FROM workshops WHERE workshop_id = 3;
SELECT job_id, status, completed_at FROM service_jobs WHERE vehicle_reg_no = 'KHI-UC11';
