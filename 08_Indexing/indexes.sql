-- =====================================================================
-- Smart Car Showroom MIS  |  08_Indexing/indexes.sql   (SQLite 3)
-- Run AFTER dml.sql (building indexes after bulk load is faster).
-- Measurements: see indexes_benchmark.sql (with vs without, insert overhead)
-- =====================================================================

-- ---------- Single-column indexes ----------
CREATE INDEX idx_vehicles_branch       ON vehicles(branch_id);                 -- branch / location filter
CREATE INDEX idx_vehicles_status       ON vehicles(status);                    -- LOW cardinality (5 values): see benchmark note
CREATE INDEX idx_vehicles_make         ON vehicles(make);                      -- make search
CREATE INDEX idx_vehicles_arrival      ON vehicles(arrival_date);              -- stock ageing
CREATE INDEX idx_tx_timestamp          ON financial_transactions(tx_timestamp);-- ledger range / sorting (narrow ranges)
CREATE INDEX idx_inquiries_status      ON inquiries(status);                   -- pipeline filter
CREATE INDEX idx_inquiries_created     ON inquiries(created_at);               -- response-time / inflow reports
CREATE INDEX idx_parts_branch          ON parts_inventory(branch_id);
CREATE INDEX idx_audit_logged          ON audit_logs(logged_at);

-- ---------- Composite indexes ----------
CREATE INDEX idx_vehicles_model_branch_status ON vehicles(model, branch_id, status);   -- showroom search: model + branch + status
CREATE INDEX idx_vehicles_make_model          ON vehicles(make, model);                -- make/model drill-down
CREATE INDEX idx_inquiries_branch_status_prio ON inquiries(branch_id, status, priority); -- lead prioritisation per branch
CREATE INDEX idx_inquiries_consultant_status  ON inquiries(consultant_id, status);     -- consultant worklist
CREATE INDEX idx_tx_branch_type_ts            ON financial_transactions(branch_id, tx_type, tx_timestamp); -- branch finance reports
CREATE INDEX idx_parts_category_branch        ON parts_inventory(category, branch_id); -- inventory item type per branch
CREATE INDEX idx_bookings_branch_status       ON bookings(branch_id, status);
CREATE INDEX idx_bookings_customer            ON bookings(customer_id);                -- FK join
CREATE INDEX idx_bookings_consultant          ON bookings(consultant_id, status);      -- FK join + consultant status checks
CREATE INDEX idx_jobs_workshop_status         ON service_jobs(workshop_id, status);    -- bay / escalation queries
CREATE INDEX idx_approvals_status_type        ON approval_requests(status, request_type);
CREATE INDEX idx_audit_table_record           ON audit_logs(table_affected, record_id);-- audit trace per record
CREATE INDEX idx_movements_item               ON stock_movements(item_type, item_id);
CREATE INDEX idx_alerts_part_status           ON stock_alerts(part_id, status);
CREATE INDEX idx_tx_ts_amount                 ON financial_transactions(tx_timestamp, amount);  -- COVERING index: wide date-range SUM(amount) without table lookups
CREATE INDEX idx_tx_reference                 ON financial_transactions(reference_id, tx_type); -- booking -> payments join / NOT EXISTS (queries E6-E8)

-- ---------- Partial index (only the rows the showroom searches) ----------
CREATE INDEX idx_vehicles_available ON vehicles(branch_id, model) WHERE status = 'Available';

-- Refresh planner statistics so EXPLAIN QUERY PLAN reflects the loaded data
ANALYZE;

-- ---------- Query-plan verification ----------
EXPLAIN QUERY PLAN SELECT * FROM vehicles WHERE model = 'Civic' AND branch_id = 1 AND status = 'Available';
EXPLAIN QUERY PLAN SELECT * FROM financial_transactions WHERE tx_timestamp BETWEEN '2026-01-01' AND '2026-03-31';
EXPLAIN QUERY PLAN SELECT * FROM inquiries WHERE branch_id = 2 AND status = 'New' AND priority = 'Hot Lead';
EXPLAIN QUERY PLAN SELECT * FROM audit_logs WHERE table_affected = 'vehicles' AND record_id = 11;
