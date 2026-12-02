-- =====================================================================
-- Smart Car Showroom MIS  |  06_Triggers/triggers.sql   (SQLite 3)
-- Run AFTER ddl.sql / dml.sql.  Grouped by workflow:
--   A. Lead & consultant      B. Booking lifecycle     C. Vehicle inventory
--   D. Parts inventory        E. Finance               F. Approval workflow
--   G. Inter-branch transfer  H. Service workshop
-- Business rules use RAISE(ABORT) so an offending statement rolls back
-- the whole enclosing transaction regardless of which client issued it.
-- =====================================================================

-- =====================  A. LEADS & CONSULTANTS  ======================

-- A1: Lead status must move forward (New>Contacted>Test Drive>Negotiation>Booked>Delivered); Lost allowed anytime;
--     Delivered/Lost are final; Booked may fall back to Negotiation when a booking is cancelled.
CREATE TRIGGER trg_inquiry_status_progression
BEFORE UPDATE OF status ON inquiries
FOR EACH ROW WHEN OLD.status <> NEW.status
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Delivered/Lost leads are closed and cannot change status.')
    WHERE OLD.status IN ('Delivered', 'Lost');
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Lead may only be marked Delivered from Booked.')
    WHERE NEW.status = 'Delivered' AND OLD.status <> 'Booked';
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Lead status cannot move backwards.')
    WHERE NEW.status <> 'Lost'
      AND NOT (OLD.status = 'Booked' AND NEW.status = 'Negotiation')
      AND (CASE NEW.status WHEN 'New' THEN 1 WHEN 'Contacted' THEN 2 WHEN 'Test Drive' THEN 3
                           WHEN 'Negotiation' THEN 4 WHEN 'Booked' THEN 5 ELSE 6 END)
        < (CASE OLD.status WHEN 'New' THEN 1 WHEN 'Contacted' THEN 2 WHEN 'Test Drive' THEN 3
                           WHEN 'Negotiation' THEN 4 WHEN 'Booked' THEN 5 ELSE 6 END);
END;

-- A2: Stamp response time + timestamps and write consultant history on every status change
CREATE TRIGGER trg_inquiry_status_after
AFTER UPDATE OF status ON inquiries
FOR EACH ROW WHEN OLD.status <> NEW.status
BEGIN
    UPDATE inquiries
       SET updated_at = CURRENT_TIMESTAMP,
           first_contacted_at = CASE WHEN NEW.status <> 'New' THEN COALESCE(first_contacted_at, CURRENT_TIMESTAMP)
                                     ELSE first_contacted_at END
     WHERE inquiry_id = NEW.inquiry_id;
    INSERT INTO consultant_activity_log (consultant_id, inquiry_id, activity, old_status, new_status)
    SELECT NEW.consultant_id, NEW.inquiry_id, 'LEAD_STATUS_CHANGE', OLD.status, NEW.status
    WHERE NEW.consultant_id IS NOT NULL;
END;

-- A3: Dynamic assignment: lead without consultant -> best Available consultant of the SAME branch
--     (Hot Leads go to the top performer, other leads to the least experienced = load spreading)
CREATE TRIGGER trg_auto_assign_consultant
AFTER INSERT ON inquiries
FOR EACH ROW WHEN NEW.consultant_id IS NULL
BEGIN
    UPDATE inquiries
       SET consultant_id = (
            SELECT sc.consultant_id
              FROM sales_consultants sc JOIN users u ON u.user_id = sc.user_id
             WHERE u.branch_id = NEW.branch_id AND sc.status = 'Available'
             ORDER BY CASE WHEN NEW.priority = 'Hot Lead' THEN -sc.total_sales_count
                           ELSE sc.total_sales_count END, sc.consultant_id
             LIMIT 1)
     WHERE inquiry_id = NEW.inquiry_id;
END;

-- A4: Consultant Available -> Assigned when a lead is assigned (insert or re-assignment)
CREATE TRIGGER trg_consultant_assigned_insert
AFTER INSERT ON inquiries
FOR EACH ROW WHEN NEW.consultant_id IS NOT NULL
BEGIN
    UPDATE sales_consultants SET status = 'Assigned'
     WHERE consultant_id = NEW.consultant_id AND status = 'Available';
    INSERT INTO consultant_activity_log (consultant_id, inquiry_id, activity, new_status)
    VALUES (NEW.consultant_id, NEW.inquiry_id, 'LEAD_ASSIGNED', NEW.status);
END;

CREATE TRIGGER trg_consultant_assigned_update
AFTER UPDATE OF consultant_id ON inquiries
FOR EACH ROW WHEN NEW.consultant_id IS NOT NULL AND IFNULL(OLD.consultant_id, 0) <> NEW.consultant_id
BEGIN
    UPDATE sales_consultants SET status = 'Assigned'
     WHERE consultant_id = NEW.consultant_id AND status = 'Available';
    INSERT INTO consultant_activity_log (consultant_id, inquiry_id, activity, new_status)
    VALUES (NEW.consultant_id, NEW.inquiry_id, 'LEAD_ASSIGNED', NEW.status);
END;

-- A5: Historical tracking of consultant availability changes
CREATE TRIGGER trg_consultant_status_log
AFTER UPDATE OF status ON sales_consultants
FOR EACH ROW WHEN OLD.status <> NEW.status
BEGIN
    INSERT INTO consultant_activity_log (consultant_id, activity, old_status, new_status)
    VALUES (NEW.consultant_id, 'AVAILABILITY_CHANGE', OLD.status, NEW.status);
END;

-- =====================  B. BOOKING LIFECYCLE  ========================

-- B1: Prevent booking a vehicle that is Reserved / Sold / Delivered / In-Transit
CREATE TRIGGER trg_prevent_double_booking
BEFORE INSERT ON bookings
FOR EACH ROW
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Vehicle is already Reserved, Sold, or Unavailable!')
    WHERE (SELECT status FROM vehicles WHERE vehicle_id = NEW.vehicle_id) <> 'Available';
END;

-- B2: A discount above the consultant's own limit cannot be Confirmed without approval
CREATE TRIGGER trg_booking_discount_limit
BEFORE INSERT ON bookings
FOR EACH ROW
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Discount exceeds consultant limit - booking must be Pending Approval.')
    WHERE NEW.status = 'Confirmed'
      AND NEW.discount_amount > (SELECT discount_limit FROM sales_consultants WHERE consultant_id = NEW.consultant_id);
END;

-- B3: Booking -> vehicle Reserved, consultant Busy, lead Booked, stock ledger + audit (via vehicle/consultant triggers)
CREATE TRIGGER trg_after_booking_insert
AFTER INSERT ON bookings
FOR EACH ROW
BEGIN
    UPDATE vehicles SET status = 'Reserved' WHERE vehicle_id = NEW.vehicle_id;
    UPDATE sales_consultants SET status = 'Busy' WHERE consultant_id = NEW.consultant_id;
    UPDATE inquiries SET status = 'Booked'
     WHERE inquiry_id = NEW.inquiry_id AND status NOT IN ('Booked', 'Delivered', 'Lost');
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('BOOKING_CREATED', 'bookings', NEW.booking_id,
            'Vehicle ' || NEW.vehicle_id || ' reserved for customer ' || NEW.customer_id ||
            ' | status ' || NEW.status || ' | advance PKR ' || NEW.booking_amount);
END;

-- B4: Cancelled / Completed bookings are final
CREATE TRIGGER trg_booking_status_guard
BEFORE UPDATE OF status ON bookings
FOR EACH ROW WHEN OLD.status IN ('Cancelled', 'Completed') AND NEW.status <> OLD.status
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Cancelled/Completed bookings cannot change status.');
END;

-- B5: Cancellation releases the vehicle and the consultant, and re-opens the lead
CREATE TRIGGER trg_booking_cancelled
AFTER UPDATE OF status ON bookings
FOR EACH ROW WHEN NEW.status = 'Cancelled' AND OLD.status <> 'Cancelled'
BEGIN
    UPDATE vehicles SET status = 'Available' WHERE vehicle_id = NEW.vehicle_id AND status = 'Reserved';
    UPDATE sales_consultants
       SET status = CASE WHEN EXISTS (SELECT 1 FROM bookings
                                       WHERE consultant_id = NEW.consultant_id
                                         AND status IN ('Pending Approval', 'Confirmed'))
                         THEN 'Busy' ELSE 'Available' END
     WHERE consultant_id = NEW.consultant_id AND status IN ('Busy', 'Assigned');
    UPDATE inquiries SET status = 'Negotiation' WHERE inquiry_id = NEW.inquiry_id AND status = 'Booked';
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('BOOKING_CANCELLED', 'bookings', NEW.booking_id, 'Vehicle ' || NEW.vehicle_id || ' released');
END;

-- B6: Delivery only for a vehicle that has been Sold
CREATE TRIGGER trg_booking_delivery_guard
BEFORE UPDATE OF delivered_at ON bookings
FOR EACH ROW WHEN NEW.delivered_at IS NOT NULL AND OLD.delivered_at IS NULL
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Only a Sold vehicle can be delivered.')
    WHERE (SELECT status FROM vehicles WHERE vehicle_id = NEW.vehicle_id) <> 'Sold';
END;

-- B7: Delivery -> vehicle Delivered, lead Delivered, consultant freed
CREATE TRIGGER trg_booking_delivered
AFTER UPDATE OF delivered_at ON bookings
FOR EACH ROW WHEN NEW.delivered_at IS NOT NULL AND OLD.delivered_at IS NULL
BEGIN
    UPDATE vehicles SET status = 'Delivered' WHERE vehicle_id = NEW.vehicle_id;
    UPDATE inquiries SET status = 'Delivered' WHERE inquiry_id = NEW.inquiry_id AND status = 'Booked';
    UPDATE sales_consultants
       SET status = CASE WHEN EXISTS (SELECT 1 FROM bookings
                                       WHERE consultant_id = NEW.consultant_id
                                         AND status IN ('Pending Approval', 'Confirmed'))
                         THEN 'Busy' ELSE 'Available' END
     WHERE consultant_id = NEW.consultant_id AND status IN ('Busy', 'Assigned', 'Completed');
END;

-- =====================  C. VEHICLE INVENTORY  ========================

-- C1: Legal vehicle lifecycle only: Available>Reserved>Sold>Delivered, Available<>In-Transit, Reserved>Available
CREATE TRIGGER trg_vehicle_status_guard
BEFORE UPDATE OF status ON vehicles
FOR EACH ROW WHEN OLD.status <> NEW.status
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Illegal vehicle status transition.')
    WHERE NOT (   (OLD.status = 'Available'  AND NEW.status IN ('Reserved', 'In-Transit'))
               OR (OLD.status = 'Reserved'   AND NEW.status IN ('Available', 'Sold'))
               OR (OLD.status = 'Sold'       AND NEW.status = 'Delivered')
               OR (OLD.status = 'In-Transit' AND NEW.status = 'Available'));
END;

-- C2: Every vehicle status change -> audit log + stock-movement ledger
CREATE TRIGGER trg_vehicle_status_audit
AFTER UPDATE OF status ON vehicles
FOR EACH ROW WHEN OLD.status <> NEW.status
BEGIN
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('VEHICLE_' || UPPER(NEW.status), 'vehicles', NEW.vehicle_id,
            NEW.vin_chassis || ': ' || OLD.status || ' -> ' || NEW.status);
    INSERT INTO stock_movements (item_type, item_id, branch_id, movement_type, qty, reference)
    VALUES ('Vehicle', NEW.vehicle_id, NEW.branch_id,
            CASE WHEN NEW.status = 'Reserved'   THEN 'Reserved'
                 WHEN NEW.status = 'Sold'       THEN 'Sold'
                 WHEN NEW.status = 'Delivered'  THEN 'Delivered'
                 WHEN NEW.status = 'In-Transit' THEN 'Transfer-Out'
                 WHEN OLD.status = 'In-Transit' THEN 'Transfer-In'
                 ELSE 'Released' END,
            1, NEW.vin_chassis);
END;

-- C3: Price / cost changes are audited
CREATE TRIGGER trg_vehicle_price_audit
AFTER UPDATE OF selling_price, purchase_cost ON vehicles
FOR EACH ROW WHEN OLD.selling_price <> NEW.selling_price OR OLD.purchase_cost <> NEW.purchase_cost
BEGIN
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('VEHICLE_PRICE_CHANGE', 'vehicles', NEW.vehicle_id,
            'Selling ' || OLD.selling_price || '->' || NEW.selling_price ||
            ' | Cost ' || OLD.purchase_cost || '->' || NEW.purchase_cost);
END;

-- =====================  D. PARTS INVENTORY  ==========================

-- D1: Never allow negative parts stock
CREATE TRIGGER trg_prevent_negative_stock
BEFORE UPDATE OF stock_qty ON parts_inventory
FOR EACH ROW
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Insufficient spare parts stock!')
    WHERE NEW.stock_qty < 0;
END;

-- D2: Every stock change is written to the movement ledger (Issue / Receive)
CREATE TRIGGER trg_part_stock_movement
AFTER UPDATE OF stock_qty ON parts_inventory
FOR EACH ROW WHEN NEW.stock_qty <> OLD.stock_qty
BEGIN
    INSERT INTO stock_movements (item_type, item_id, branch_id, movement_type, qty, reference)
    VALUES ('Part', NEW.part_id, NEW.branch_id,
            CASE WHEN NEW.stock_qty > OLD.stock_qty THEN 'Receive' ELSE 'Issue' END,
            ABS(NEW.stock_qty - OLD.stock_qty), NEW.part_code || ': ' || OLD.stock_qty || ' -> ' || NEW.stock_qty);
END;

-- D3: Low-stock threshold alert (opened once, resolved automatically after restock)
CREATE TRIGGER trg_low_stock_alert
AFTER UPDATE OF stock_qty ON parts_inventory
FOR EACH ROW WHEN NEW.stock_qty <= NEW.min_threshold
 AND NOT EXISTS (SELECT 1 FROM stock_alerts WHERE part_id = NEW.part_id AND status = 'Open')
BEGIN
    INSERT INTO stock_alerts (part_id, branch_id, stock_qty, min_threshold)
    VALUES (NEW.part_id, NEW.branch_id, NEW.stock_qty, NEW.min_threshold);
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('LOW_STOCK_ALERT', 'parts_inventory', NEW.part_id,
            NEW.part_code || ' at ' || NEW.stock_qty || ' (threshold ' || NEW.min_threshold || ')');
END;

CREATE TRIGGER trg_low_stock_resolve
AFTER UPDATE OF stock_qty ON parts_inventory
FOR EACH ROW WHEN NEW.stock_qty > NEW.min_threshold
BEGIN
    UPDATE stock_alerts SET status = 'Resolved', resolved_at = CURRENT_TIMESTAMP
     WHERE part_id = NEW.part_id AND status = 'Open';
END;

-- =====================  E. FINANCE  ==================================

-- E1: A Vehicle Sale must be tied to a booking
CREATE TRIGGER trg_fin_sale_requires_booking
BEFORE INSERT ON financial_transactions
FOR EACH ROW WHEN NEW.tx_type = 'Vehicle Sale'
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: A Vehicle Sale must reference an existing booking.')
    WHERE NOT EXISTS (SELECT 1 FROM bookings WHERE booking_id = NEW.reference_id);
END;

-- E2: No sale of an already Sold / Delivered / unreserved vehicle or of an unconfirmed booking
CREATE TRIGGER trg_fin_prevent_invalid_sale
BEFORE INSERT ON financial_transactions
FOR EACH ROW WHEN NEW.tx_type = 'Vehicle Sale'
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Vehicle is already Sold or Delivered!')
    WHERE EXISTS (SELECT 1 FROM bookings b JOIN vehicles v ON v.vehicle_id = b.vehicle_id
                   WHERE b.booking_id = NEW.reference_id AND v.status IN ('Sold', 'Delivered'));
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Booking is not Confirmed (pending approval or cancelled).')
    WHERE EXISTS (SELECT 1 FROM bookings WHERE booking_id = NEW.reference_id AND status <> 'Confirmed');
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Vehicle must be Reserved before it can be sold.')
    WHERE EXISTS (SELECT 1 FROM bookings b JOIN vehicles v ON v.vehicle_id = b.vehicle_id
                   WHERE b.booking_id = NEW.reference_id AND v.status <> 'Reserved');
END;

-- E3: Large procurement (> PKR 2,000,000) executes only against an Approved request (reference_id = request_id)
CREATE TRIGGER trg_fin_procurement_approval
BEFORE INSERT ON financial_transactions
FOR EACH ROW WHEN NEW.tx_type = 'Procurement' AND NEW.amount > 2000000
BEGIN
    SELECT RAISE(ABORT, 'APPROVAL REQUIRED: Procurement above PKR 2,000,000 needs an Approved Large Procurement request (reference_id).')
    WHERE NOT EXISTS (SELECT 1 FROM approval_requests
                       WHERE request_id = NEW.reference_id AND request_type = 'Large Procurement' AND status = 'Approved');
END;

-- E4: Refunds only against an Approved Booking Refund request, once per booking
CREATE TRIGGER trg_fin_refund_approval
BEFORE INSERT ON financial_transactions
FOR EACH ROW WHEN NEW.tx_type = 'Refund'
BEGIN
    SELECT RAISE(ABORT, 'APPROVAL REQUIRED: Refund needs an Approved Booking Refund request for this booking.')
    WHERE NOT EXISTS (SELECT 1 FROM approval_requests
                       WHERE request_type = 'Booking Refund' AND target_id = NEW.reference_id AND status = 'Approved');
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: This booking has already been refunded.')
    WHERE EXISTS (SELECT 1 FROM financial_transactions WHERE tx_type = 'Refund' AND reference_id = NEW.reference_id);
END;

-- E5: Audit every financial transaction
CREATE TRIGGER trg_after_financial_tx
AFTER INSERT ON financial_transactions
FOR EACH ROW
BEGIN
    INSERT INTO audit_logs (user_id, action, table_affected, record_id, details)
    VALUES (NEW.recorded_by, 'FINANCIAL_TX_' || NEW.tx_type, 'financial_transactions', NEW.tx_id,
            'Invoice: ' || NEW.invoice_number || ' | Amount: PKR ' || NEW.amount || ' | Branch: ' || NEW.branch_id);
END;

-- E6: Vehicle Sale propagates: vehicle Sold, booking Completed, consultant Completed + sales count
CREATE TRIGGER trg_after_vehicle_sale
AFTER INSERT ON financial_transactions
FOR EACH ROW WHEN NEW.tx_type = 'Vehicle Sale'
BEGIN
    UPDATE vehicles SET status = 'Sold'
     WHERE vehicle_id = (SELECT vehicle_id FROM bookings WHERE booking_id = NEW.reference_id);
    UPDATE bookings SET status = 'Completed' WHERE booking_id = NEW.reference_id;
    UPDATE sales_consultants SET status = 'Completed', total_sales_count = total_sales_count + 1
     WHERE consultant_id = (SELECT consultant_id FROM bookings WHERE booking_id = NEW.reference_id);
END;

-- E7: Branch budget tracking - flag when monthly Expense + Procurement exceeds the branch budget
CREATE TRIGGER trg_budget_watch
AFTER INSERT ON financial_transactions
FOR EACH ROW WHEN NEW.tx_type IN ('Expense', 'Procurement')
 AND (SELECT SUM(amount) FROM financial_transactions
       WHERE branch_id = NEW.branch_id AND tx_type IN ('Expense', 'Procurement')
         AND strftime('%Y-%m', tx_timestamp) = strftime('%Y-%m', NEW.tx_timestamp))
     > (SELECT monthly_budget FROM branches WHERE branch_id = NEW.branch_id)
BEGIN
    INSERT INTO audit_logs (user_id, action, table_affected, record_id, details)
    VALUES (NEW.recorded_by, 'BUDGET_EXCEEDED', 'branches', NEW.branch_id,
            'Monthly spend above budget after invoice ' || NEW.invoice_number);
END;

-- =====================  F. APPROVAL WORKFLOW  ========================

-- F1: A resolved request is immutable (approval history)
CREATE TRIGGER trg_approval_immutable
BEFORE UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status <> 'Pending' AND NEW.status <> OLD.status
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Resolved approval requests cannot be changed.');
END;

-- F2: Only authorised roles may decide; nobody approves their own request; refunds need a live booking
CREATE TRIGGER trg_approval_authorise
BEFORE UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status IN ('Approved', 'Rejected')
BEGIN
    SELECT RAISE(ABORT, 'AUTHORISATION: An approver must be recorded.')
    WHERE NEW.approved_by IS NULL;
    SELECT RAISE(ABORT, 'AUTHORISATION: Requester cannot approve their own request.')
    WHERE NEW.approved_by = NEW.requested_by;
    SELECT RAISE(ABORT, 'AUTHORISATION: Your role is not allowed to decide this request type.')
    WHERE NOT EXISTS (SELECT 1 FROM users
                       WHERE user_id = NEW.approved_by
                         AND (role IN ('Administrator', 'Finance Officer')
                              OR (role = 'Inventory Manager' AND NEW.request_type = 'Inter-Branch Transfer')));
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Only Confirmed / Pending bookings can be refunded.')
    WHERE NEW.status = 'Approved' AND NEW.request_type = 'Booking Refund'
      AND NOT EXISTS (SELECT 1 FROM bookings WHERE booking_id = NEW.target_id
                         AND status IN ('Pending Approval', 'Confirmed'));
END;

-- F3: Timestamp the decision
CREATE TRIGGER trg_approval_stamp
AFTER UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status IN ('Approved', 'Rejected')
BEGIN
    UPDATE approval_requests SET resolved_at = COALESCE(resolved_at, CURRENT_TIMESTAMP)
     WHERE request_id = NEW.request_id;
END;

-- F4: Execution ONLY after approval - high discount
CREATE TRIGGER trg_approval_discount_approved
AFTER UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status = 'Approved' AND NEW.request_type = 'High Discount'
BEGIN
    UPDATE bookings SET status = 'Confirmed' WHERE booking_id = NEW.target_id AND status = 'Pending Approval';
END;

CREATE TRIGGER trg_approval_discount_rejected
AFTER UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status = 'Rejected' AND NEW.request_type = 'High Discount'
BEGIN
    UPDATE bookings SET status = 'Cancelled' WHERE booking_id = NEW.target_id AND status = 'Pending Approval';
END;

-- F5: Approved refund -> refund transaction posted + booking cancelled (vehicle released)
CREATE TRIGGER trg_approval_refund_approved
AFTER UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status = 'Approved' AND NEW.request_type = 'Booking Refund'
BEGIN
    INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
    SELECT branch_id, booking_id, 'Refund', booking_amount, 'REF-' || NEW.request_id, NEW.approved_by
      FROM bookings WHERE booking_id = NEW.target_id;
    UPDATE bookings SET status = 'Cancelled' WHERE booking_id = NEW.target_id;
END;

-- F6: Transfer decisions flow to the transfer record
CREATE TRIGGER trg_approval_transfer_approved
AFTER UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status = 'Approved' AND NEW.request_type = 'Inter-Branch Transfer'
BEGIN
    UPDATE inter_branch_transfers SET status = 'Approved'
     WHERE transfer_id = NEW.target_id AND status = 'Pending Approval';
END;

CREATE TRIGGER trg_approval_transfer_rejected
AFTER UPDATE OF status ON approval_requests
FOR EACH ROW WHEN OLD.status = 'Pending' AND NEW.status = 'Rejected' AND NEW.request_type = 'Inter-Branch Transfer'
BEGIN
    UPDATE inter_branch_transfers SET status = 'Rejected'
     WHERE transfer_id = NEW.target_id AND status = 'Pending Approval';
END;

-- =====================  G. INTER-BRANCH TRANSFERS  ===================

-- G1: Only an Available vehicle at the source branch with no open transfer can be requested
CREATE TRIGGER trg_transfer_validate
BEFORE INSERT ON inter_branch_transfers
FOR EACH ROW
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Only an Available vehicle can be transferred.')
    WHERE (SELECT status FROM vehicles WHERE vehicle_id = NEW.vehicle_id) <> 'Available';
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Vehicle is not at the source branch.')
    WHERE (SELECT branch_id FROM vehicles WHERE vehicle_id = NEW.vehicle_id) <> NEW.from_branch_id;
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Vehicle already has an open transfer.')
    WHERE EXISTS (SELECT 1 FROM inter_branch_transfers
                   WHERE vehicle_id = NEW.vehicle_id AND status IN ('Pending Approval', 'Approved', 'In-Transit'));
END;

-- G2: A transfer request automatically opens an approval request (Pending)
CREATE TRIGGER trg_transfer_request
AFTER INSERT ON inter_branch_transfers
FOR EACH ROW
BEGIN
    INSERT INTO approval_requests (request_type, target_id, details, requested_by)
    SELECT 'Inter-Branch Transfer', NEW.transfer_id,
           'Transfer ' || v.vin_chassis || ' (' || v.make || ' ' || v.model || ') from branch ' ||
           NEW.from_branch_id || ' to branch ' || NEW.to_branch_id,
           NEW.requested_by
      FROM vehicles v WHERE v.vehicle_id = NEW.vehicle_id;
END;

-- G3: Transfer steps must be sequential; shipping needs prior approval
CREATE TRIGGER trg_transfer_status_guard
BEFORE UPDATE OF status ON inter_branch_transfers
FOR EACH ROW WHEN OLD.status <> NEW.status
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Illegal transfer status transition (approval is mandatory before dispatch).')
    WHERE NOT (   (OLD.status = 'Pending Approval' AND NEW.status IN ('Approved', 'Rejected', 'Cancelled'))
               OR (OLD.status = 'Approved'         AND NEW.status IN ('In-Transit', 'Cancelled'))
               OR (OLD.status = 'In-Transit'       AND NEW.status = 'Completed'));
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Vehicle is no longer Available for dispatch.')
    WHERE NEW.status = 'In-Transit'
      AND (SELECT status FROM vehicles WHERE vehicle_id = NEW.vehicle_id) <> 'Available';
END;

CREATE TRIGGER trg_transfer_dispatched
AFTER UPDATE OF status ON inter_branch_transfers
FOR EACH ROW WHEN NEW.status = 'In-Transit' AND OLD.status <> 'In-Transit'
BEGIN
    UPDATE vehicles SET status = 'In-Transit' WHERE vehicle_id = NEW.vehicle_id;
END;

CREATE TRIGGER trg_transfer_received
AFTER UPDATE OF status ON inter_branch_transfers
FOR EACH ROW WHEN NEW.status = 'Completed' AND OLD.status <> 'Completed'
BEGIN
    UPDATE vehicles SET branch_id = NEW.to_branch_id, status = 'Available' WHERE vehicle_id = NEW.vehicle_id;
    UPDATE inter_branch_transfers SET completed_at = CURRENT_TIMESTAMP WHERE transfer_id = NEW.transfer_id;
END;

-- =====================  H. SERVICE WORKSHOP  =========================

-- H1: No job may start in a workshop whose bays are all occupied (use status 'Queued' instead)
CREATE TRIGGER trg_job_capacity_guard
BEFORE INSERT ON service_jobs
FOR EACH ROW WHEN NEW.status IN ('In-Progress', 'Escalated')
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: All service bays are occupied - queue the job or route to another branch.')
    WHERE (SELECT occupied_bays >= total_bays FROM workshops WHERE workshop_id = NEW.workshop_id);
END;

-- H2: Urgent repairs are escalated automatically
CREATE TRIGGER trg_job_escalate_urgent
AFTER INSERT ON service_jobs
FOR EACH ROW WHEN NEW.job_type = 'Urgent Repair' AND NEW.status = 'In-Progress'
BEGIN
    UPDATE service_jobs SET status = 'Escalated' WHERE job_id = NEW.job_id;
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('JOB_ESCALATED', 'service_jobs', NEW.job_id, 'Urgent repair auto-escalated on creation');
END;

-- H3: Completed jobs are final
CREATE TRIGGER trg_job_status_guard
BEFORE UPDATE OF status ON service_jobs
FOR EACH ROW WHEN OLD.status = 'Completed' AND NEW.status <> 'Completed'
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: Completed jobs cannot be re-opened.');
END;

-- H4: Starting a queued job needs a free bay and occupies it
CREATE TRIGGER trg_job_start_guard
BEFORE UPDATE OF status ON service_jobs
FOR EACH ROW WHEN OLD.status = 'Queued' AND NEW.status IN ('In-Progress', 'Escalated')
BEGIN
    SELECT RAISE(ABORT, 'BUSINESS RULE VIOLATION: No free service bay to start this job.')
    WHERE (SELECT occupied_bays >= total_bays FROM workshops WHERE workshop_id = NEW.workshop_id);
END;

CREATE TRIGGER trg_job_started
AFTER UPDATE OF status ON service_jobs
FOR EACH ROW WHEN OLD.status = 'Queued' AND NEW.status IN ('In-Progress', 'Escalated')
BEGIN
    UPDATE workshops SET occupied_bays = occupied_bays + 1 WHERE workshop_id = NEW.workshop_id;
END;

-- H5: Completing a job frees its bay and stamps completion time
CREATE TRIGGER trg_job_completed
AFTER UPDATE OF status ON service_jobs
FOR EACH ROW WHEN NEW.status = 'Completed' AND OLD.status <> 'Completed'
BEGIN
    UPDATE workshops SET occupied_bays = occupied_bays - 1
     WHERE workshop_id = NEW.workshop_id AND occupied_bays > 0 AND OLD.status IN ('In-Progress', 'Escalated');
    UPDATE service_jobs SET completed_at = CURRENT_TIMESTAMP WHERE job_id = NEW.job_id;
    INSERT INTO audit_logs (action, table_affected, record_id, details)
    VALUES ('JOB_COMPLETED', 'service_jobs', NEW.job_id, 'Bay released at workshop ' || NEW.workshop_id);
END;
