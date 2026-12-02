-- =====================================================================
-- Smart Car Showroom MIS  |  05_Transactions/transactions.sql   (SQLite 3)
--
-- HOW TO RUN (on a FRESH copy of the database built from
--   ddl.sql -> dml.sql -> triggers.sql -> views.sql -> indexes.sql):
--       sqlite3 showroom_mis.db ".read 05_Transactions/transactions.sql"
--   The sqlite3 shell keeps going after an error, which is what we want:
--   every "EXPECTED FAILURE" below is followed by an explicit ROLLBACK.
--   Take a screenshot of each block for Transactions_Report.pdf.
--
-- ISOLATION LEVEL
--   SQLite is always SERIALIZABLE: only one writer at a time and readers see
--   a consistent snapshot. BEGIN IMMEDIATE takes the write (RESERVED) lock at
--   the start of the transaction, so two bookings for the same chassis can
--   never interleave their read-check-write steps (no lost update / race).
--   A competing writer waits for the busy timeout (15 s in app.py) and then
--   either succeeds or hits the business-rule trigger. Durability: the
--   journal is fsynced at COMMIT. Atomicity: ROLLBACK undoes every statement
--   *including those executed by triggers*.
--   The concurrent two-connection test is in concurrent_booking_test.py.
-- =====================================================================
PRAGMA foreign_keys = ON;

SELECT '=== BASELINE ===' AS step;
SELECT vehicle_id, vin_chassis, status FROM vehicles WHERE vehicle_id IN (1, 2, 3, 7);
SELECT consultant_id, status, total_sales_count FROM sales_consultants WHERE consultant_id = 1;

-- ---------------------------------------------------------------------
-- TX-1  ASSIGN A CONSULTANT + UPDATE AVAILABILITY   (COMMIT)
-- New hot lead in Islamabad: trigger picks the best Available consultant
-- of that branch and flips Available -> Assigned; history row is written.
-- ---------------------------------------------------------------------
SELECT '=== TX-1: lead + consultant assignment (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO inquiries (customer_id, branch_id, inquiry_type, interested_model, priority)
VALUES (11, 1, 'Purchase', 'Honda Civic RS Turbo', 'Hot Lead');
SELECT inquiry_id, consultant_id, status, priority FROM inquiries
 WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo' ORDER BY inquiry_id DESC LIMIT 1;
SELECT consultant_id, status AS consultant_status_inside_tx FROM sales_consultants WHERE consultant_id = 1;
COMMIT;
SELECT consultant_id, status AS consultant_status_after_commit FROM sales_consultants WHERE consultant_id = 1;
SELECT * FROM consultant_activity_log WHERE consultant_id = 1 ORDER BY activity_id DESC LIMIT 2;

-- Lead moves through the pipeline (first_contacted_at is stamped by trigger)
BEGIN IMMEDIATE;
UPDATE inquiries SET status = 'Contacted'
 WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo' AND consultant_id = 1;
UPDATE inquiries SET status = 'Test Drive'
 WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo' AND consultant_id = 1;
UPDATE inquiries SET status = 'Negotiation'
 WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo' AND consultant_id = 1;
COMMIT;
SELECT inquiry_id, status, created_at, first_contacted_at FROM inquiries
 WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo';

-- EXPECTED FAILURE: a lead cannot move backwards
SELECT '=== TX-1b: backwards lead status (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
UPDATE inquiries SET status = 'New'
 WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo' AND consultant_id = 1;
ROLLBACK;

-- ---------------------------------------------------------------------
-- TX-2  BOOK A VEHICLE + RESERVE STOCK + BOOKING ADVANCE + INVOICE (COMMIT)
-- ---------------------------------------------------------------------
SELECT '=== TX-2: booking + reservation + advance invoice (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO bookings (inquiry_id, customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
VALUES ((SELECT inquiry_id FROM inquiries WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo' ORDER BY inquiry_id DESC LIMIT 1),
        11, 1, 1, 1, 1500000.00, 0, 'Full Cash', 'Confirmed');
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, (SELECT booking_id FROM bookings WHERE vehicle_id = 1 AND status = 'Confirmed'),
        'Booking Advance', 1500000.00, 'INV-2026-DEMO1', 5);
COMMIT;
SELECT vehicle_id, status AS vehicle_status FROM vehicles WHERE vehicle_id = 1;
SELECT consultant_id, status AS consultant_status FROM sales_consultants WHERE consultant_id = 1;
SELECT inquiry_id, status AS lead_status FROM inquiries WHERE customer_id = 11 AND interested_model = 'Honda Civic RS Turbo';
SELECT tx_id, tx_type, amount, invoice_number FROM financial_transactions WHERE invoice_number = 'INV-2026-DEMO1';
SELECT action, details FROM audit_logs ORDER BY log_id DESC LIMIT 4;

-- ---------------------------------------------------------------------
-- TX-3  ATOMICITY: failure in the SECOND step undoes the FIRST step (ROLLBACK)
-- The booking would reserve vehicle 2, but the payment reuses an existing
-- invoice number -> UNIQUE violation -> everything (incl. trigger effects) rolls back.
-- ---------------------------------------------------------------------
SELECT '=== TX-3: booking OK but payment fails (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
VALUES (2, 2, 1, 1, 900000.00, 0, 'Bank Leasing', 'Confirmed');
SELECT vehicle_id, status AS vehicle_status_inside_tx FROM vehicles WHERE vehicle_id = 2;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, (SELECT booking_id FROM bookings WHERE vehicle_id = 2 AND status = 'Confirmed'), 'Booking Advance', 900000.00, 'INV-2026-DEMO1', 5);
ROLLBACK;
SELECT vehicle_id, status AS vehicle_status_after_rollback FROM vehicles WHERE vehicle_id = 2;
SELECT COUNT(*) AS bookings_for_vehicle_2 FROM bookings WHERE vehicle_id = 2;

-- ---------------------------------------------------------------------
-- TX-4  DOUBLE-BOOKING ON THE SAME CHASSIS (EXPECTED FAILURE -> ROLLBACK)
-- Vehicle 1 is Reserved by TX-2. A second customer tries the same chassis.
-- Layer 1: trigger trg_prevent_double_booking.  Layer 2: partial UNIQUE
-- index uq_bookings_active_vehicle.  Layer 3: BEGIN IMMEDIATE serialises writers.
-- ---------------------------------------------------------------------
SELECT '=== TX-4: double booking VIN-PK-9001 (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
VALUES (2, 1, 1, 1, 1500000.00, 0, 'Bank Leasing', 'Confirmed');
ROLLBACK;
SELECT COUNT(*) AS active_bookings_for_vehicle_1 FROM bookings WHERE vehicle_id = 1 AND status IN ('Pending Approval', 'Confirmed', 'Completed');

-- ---------------------------------------------------------------------
-- TX-5  RECORD PAYMENT + GENERATE INVOICE (COMMIT)
-- Final sale payment: trigger marks vehicle Sold, booking Completed,
-- consultant Completed and increments total_sales_count; audit row written.
-- ---------------------------------------------------------------------
SELECT '=== TX-5: sale payment + invoice (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, (SELECT booking_id FROM bookings WHERE vehicle_id = 1 AND status = 'Confirmed'),
        'Vehicle Sale', 8350000.00, 'INV-2026-DEMO2', 5);
COMMIT;
SELECT vehicle_id, status AS vehicle_status FROM vehicles WHERE vehicle_id = 1;
SELECT booking_id, status AS booking_status FROM bookings WHERE vehicle_id = 1;
SELECT consultant_id, status, total_sales_count FROM sales_consultants WHERE consultant_id = 1;
SELECT action, details FROM audit_logs ORDER BY log_id DESC LIMIT 3;

SELECT '=== TX-5b: selling the same vehicle twice (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, (SELECT booking_id FROM bookings WHERE vehicle_id = 1 AND status = 'Completed'), 'Vehicle Sale', 8350000.00, 'INV-2026-DEMO3', 5);
ROLLBACK;

-- Delivery: vehicle Delivered, lead Delivered, consultant freed
SELECT '=== TX-5c: delivery (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
UPDATE bookings SET delivered_at = CURRENT_TIMESTAMP WHERE vehicle_id = 1 AND status = 'Completed';
COMMIT;
SELECT vehicle_id, status AS vehicle_status FROM vehicles WHERE vehicle_id = 1;
SELECT consultant_id, status FROM sales_consultants WHERE consultant_id = 1;

-- ---------------------------------------------------------------------
-- TX-6  PARTS: negative stock blocked (ROLLBACK) / issue + low-stock alert (COMMIT)
-- ---------------------------------------------------------------------
SELECT '=== TX-6a: issue more parts than in stock (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
UPDATE parts_inventory SET stock_qty = stock_qty - 99 WHERE part_code = 'PRT-002';
ROLLBACK;
SELECT part_code, stock_qty FROM parts_inventory WHERE part_code = 'PRT-002';

SELECT '=== TX-6b: valid issue crossing the threshold (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
UPDATE parts_inventory SET stock_qty = stock_qty - 11 WHERE part_code = 'ACC-101';
COMMIT;
SELECT part_code, stock_qty, min_threshold FROM parts_inventory WHERE part_code = 'ACC-101';
SELECT * FROM stock_alerts WHERE part_id = (SELECT part_id FROM parts_inventory WHERE part_code = 'ACC-101');
SELECT item_type, movement_type, qty, reference FROM stock_movements WHERE item_type = 'Part' ORDER BY movement_id DESC LIMIT 1;

-- ---------------------------------------------------------------------
-- TX-7  APPROVAL WORKFLOW: discount above limit (COMMIT after approval)
-- ---------------------------------------------------------------------
SELECT '=== TX-7a: discount above consultant limit as Confirmed (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
VALUES (3, 3, 1, 1, 1000000.00, 150000, 'Installments', 'Confirmed');
ROLLBACK;

SELECT '=== TX-7b: same booking stored as Pending Approval + approval request (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
VALUES (3, 3, 1, 1, 1000000.00, 150000, 'Installments', 'Pending Approval');
INSERT INTO approval_requests (request_type, target_id, details, requested_by)
VALUES ('High Discount', (SELECT booking_id FROM bookings WHERE vehicle_id = 3 AND status = 'Pending Approval'),
        'Discount of PKR 150,000 requested on Tucson booking', 2);
COMMIT;
SELECT booking_id, status FROM bookings WHERE vehicle_id = 3;

SELECT '=== TX-7c: requester approves own request (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
UPDATE approval_requests SET status = 'Approved', approved_by = 2
 WHERE request_type = 'High Discount' AND status = 'Pending' AND requested_by = 2
   AND target_id = (SELECT booking_id FROM bookings WHERE vehicle_id = 3);
ROLLBACK;

SELECT '=== TX-7d: Finance Officer approves -> booking Confirmed automatically (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
UPDATE approval_requests SET status = 'Approved', approved_by = 5
 WHERE request_type = 'High Discount' AND status = 'Pending' AND requested_by = 2
   AND target_id = (SELECT booking_id FROM bookings WHERE vehicle_id = 3);
COMMIT;
SELECT booking_id, status AS booking_status FROM bookings WHERE vehicle_id = 3;
SELECT request_id, status, approved_by, resolved_at FROM approval_requests WHERE request_type = 'High Discount' AND requested_by = 2 ORDER BY request_id DESC LIMIT 1;

-- ---------------------------------------------------------------------
-- TX-8  REFUND: needs approval, then posts the refund and releases the car
-- ---------------------------------------------------------------------
SELECT '=== TX-8a: manual refund without approval (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
VALUES (1, (SELECT booking_id FROM bookings WHERE vehicle_id = 3), 'Refund', 1000000, 'REF-MANUAL', 5);
ROLLBACK;

SELECT '=== TX-8b: refund request approved -> refund posted + booking cancelled + vehicle released (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO approval_requests (request_type, target_id, details, requested_by)
VALUES ('Booking Refund', (SELECT booking_id FROM bookings WHERE vehicle_id = 3), 'Customer withdrew - refund advance', 2);
UPDATE approval_requests SET status = 'Approved', approved_by = 1
 WHERE request_type = 'Booking Refund' AND status = 'Pending' AND requested_by = 2
   AND target_id = (SELECT booking_id FROM bookings WHERE vehicle_id = 3);
COMMIT;
SELECT booking_id, status FROM bookings WHERE vehicle_id = 3;
SELECT vehicle_id, status FROM vehicles WHERE vehicle_id = 3;
SELECT tx_type, amount, invoice_number FROM financial_transactions WHERE tx_type = 'Refund' ORDER BY tx_id DESC LIMIT 1;

-- ---------------------------------------------------------------------
-- TX-9  INTER-BRANCH TRANSFER: request -> approve -> dispatch -> receive
-- ---------------------------------------------------------------------
SELECT '=== TX-9a: dispatch before approval (EXPECTED FAILURE -> ROLLBACK) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO inter_branch_transfers (vehicle_id, from_branch_id, to_branch_id, requested_by)
VALUES (7, 1, 2, 4);
UPDATE inter_branch_transfers SET status = 'In-Transit' WHERE vehicle_id = 7;
ROLLBACK;

SELECT '=== TX-9b: full transfer lifecycle (each step COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO inter_branch_transfers (vehicle_id, from_branch_id, to_branch_id, requested_by)
VALUES (7, 1, 2, 4);
COMMIT;
SELECT request_id, request_type, status FROM approval_requests WHERE request_type = 'Inter-Branch Transfer' ORDER BY request_id DESC LIMIT 1;
BEGIN IMMEDIATE;
UPDATE approval_requests SET status = 'Approved', approved_by = 1
 WHERE request_type = 'Inter-Branch Transfer' AND status = 'Pending' AND target_id = (SELECT transfer_id FROM inter_branch_transfers WHERE vehicle_id = 7);
COMMIT;
SELECT transfer_id, status FROM inter_branch_transfers WHERE vehicle_id = 7;
BEGIN IMMEDIATE;
UPDATE inter_branch_transfers SET status = 'In-Transit' WHERE vehicle_id = 7;
COMMIT;
SELECT vehicle_id, status, branch_id FROM vehicles WHERE vehicle_id = 7;
BEGIN IMMEDIATE;
UPDATE inter_branch_transfers SET status = 'Completed' WHERE vehicle_id = 7;
COMMIT;
SELECT vehicle_id, status, branch_id FROM vehicles WHERE vehicle_id = 7;
SELECT movement_type, branch_id FROM stock_movements WHERE item_type = 'Vehicle' AND item_id = 7;

-- ---------------------------------------------------------------------
-- TX-10  WORKSHOP: bay capacity is protected inside the transaction
-- ---------------------------------------------------------------------
SELECT '=== TX-10: allocate bay + create job (COMMIT), complete job frees bay (COMMIT) ===' AS step;
BEGIN IMMEDIATE;
INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status)
VALUES (1, 1, 'ISB-26-555', 'Urgent Repair', 25000, 'In-Progress');
UPDATE workshops SET occupied_bays = occupied_bays + 1 WHERE workshop_id = 1;
COMMIT;
SELECT job_id, job_type, status FROM service_jobs WHERE vehicle_reg_no = 'ISB-26-555';   -- Escalated automatically
SELECT workshop_id, total_bays, occupied_bays FROM workshops WHERE workshop_id = 1;
BEGIN IMMEDIATE;
UPDATE service_jobs SET status = 'Completed' WHERE vehicle_reg_no = 'ISB-26-555';
COMMIT;
SELECT workshop_id, total_bays, occupied_bays FROM workshops WHERE workshop_id = 1;

SELECT '=== FINAL AUDIT TRAIL (latest 15) ===' AS step;
SELECT log_id, action, table_affected, record_id, details FROM audit_logs ORDER BY log_id DESC LIMIT 15;
