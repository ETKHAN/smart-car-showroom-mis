-- =====================================================================
-- Smart Car Showroom MIS  |  04_SQL/ddl.sql   (SQLite 3)
-- RUN ORDER: ddl.sql -> dml.sql -> triggers.sql -> views.sql -> indexes.sql
-- The core 13 tables keep the ERD structure. Additions are marked [NEW].
-- =====================================================================
PRAGMA foreign_keys = ON;

-- 1. Branches
CREATE TABLE branches (
    branch_id       INTEGER PRIMARY KEY AUTOINCREMENT,
    branch_name     VARCHAR(100) NOT NULL,
    city            VARCHAR(50)  NOT NULL,
    address         TEXT         NOT NULL,
    monthly_budget  DECIMAL(15,2) NOT NULL DEFAULT 5000000.00 CHECK(monthly_budget >= 0)
);

-- 2. Users & RBAC
CREATE TABLE users (
    user_id        INTEGER PRIMARY KEY AUTOINCREMENT,
    username       VARCHAR(50)  UNIQUE NOT NULL,
    password_hash  VARCHAR(255) NOT NULL,
    full_name      VARCHAR(100) NOT NULL,
    role           VARCHAR(30)  NOT NULL
                   CHECK(role IN ('Administrator','Sales Consultant','Workshop Manager','Inventory Manager','Finance Officer')),
    branch_id      INTEGER,
    FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
);

-- 3. Sales Consultants
CREATE TABLE sales_consultants (
    consultant_id      INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id            INTEGER UNIQUE NOT NULL,
    specialization     VARCHAR(50) NOT NULL
                       CHECK(specialization IN ('New Cars','Used Cars','Commercial Vehicles','Car Financing')),
    status             VARCHAR(20) DEFAULT 'Available'
                       CHECK(status IN ('Available','Assigned','Busy','Completed')),
    total_sales_count  INTEGER DEFAULT 0 CHECK(total_sales_count >= 0),
    discount_limit     DECIMAL(15,2) NOT NULL DEFAULT 100000.00,       -- [NEW] per-consultant discount limit
    FOREIGN KEY (user_id) REFERENCES users(user_id)
);

-- 4. Customers
CREATE TABLE customers (
    customer_id  INTEGER PRIMARY KEY AUTOINCREMENT,
    full_name    VARCHAR(100) NOT NULL,
    cnic         VARCHAR(15)  UNIQUE NOT NULL,
    phone        VARCHAR(20)  NOT NULL,
    email        VARCHAR(100)
);

-- 5. Vehicles Inventory
CREATE TABLE vehicles (
    vehicle_id      INTEGER PRIMARY KEY AUTOINCREMENT,
    vin_chassis     VARCHAR(50) UNIQUE NOT NULL,
    make            VARCHAR(50) NOT NULL,
    model           VARCHAR(50) NOT NULL,
    variant         VARCHAR(50) NOT NULL,
    color           VARCHAR(30) NOT NULL,
    condition_type  VARCHAR(20) DEFAULT 'New' CHECK(condition_type IN ('New','Used','Trade-In')),
    purchase_cost   DECIMAL(15,2) NOT NULL CHECK(purchase_cost > 0),
    selling_price   DECIMAL(15,2) NOT NULL CHECK(selling_price > 0),
    status          VARCHAR(20) DEFAULT 'Available'
                    CHECK(status IN ('Available','Reserved','Sold','Delivered','In-Transit')),
    branch_id       INTEGER NOT NULL,
    arrival_date    DATE DEFAULT CURRENT_DATE,
    FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
);

-- 6. Spare Parts & Accessories
CREATE TABLE parts_inventory (
    part_id        INTEGER PRIMARY KEY AUTOINCREMENT,
    part_code      VARCHAR(30)  UNIQUE NOT NULL,
    part_name      VARCHAR(100) NOT NULL,
    category       VARCHAR(20)  NOT NULL CHECK(category IN ('Spare Part','Accessory')),
    unit_cost      DECIMAL(10,2) NOT NULL CHECK(unit_cost >= 0),
    retail_price   DECIMAL(10,2) NOT NULL CHECK(retail_price >= 0),
    stock_qty      INTEGER NOT NULL DEFAULT 0 CHECK(stock_qty >= 0),
    min_threshold  INTEGER NOT NULL DEFAULT 5,
    branch_id      INTEGER NOT NULL,
    FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
);

-- 7. Inquiries & Leads
CREATE TABLE inquiries (
    inquiry_id          INTEGER PRIMARY KEY AUTOINCREMENT,
    customer_id         INTEGER NOT NULL,
    branch_id           INTEGER NOT NULL,
    consultant_id       INTEGER,
    inquiry_type        VARCHAR(30) NOT NULL
                        CHECK(inquiry_type IN ('Test Drive','Purchase','Trade-In','Service Appointment')),
    interested_model    VARCHAR(100) NOT NULL,
    priority            VARCHAR(20) DEFAULT 'Normal' CHECK(priority IN ('Normal','High','Hot Lead')),
    status              VARCHAR(20) DEFAULT 'New'
                        CHECK(status IN ('New','Contacted','Test Drive','Negotiation','Booked','Delivered','Lost')),
    created_at          DATETIME DEFAULT CURRENT_TIMESTAMP,
    first_contacted_at  DATETIME,                                       -- [NEW] lead response-time analytics
    updated_at          DATETIME DEFAULT CURRENT_TIMESTAMP,             -- [NEW]
    FOREIGN KEY (customer_id)   REFERENCES customers(customer_id),
    FOREIGN KEY (branch_id)     REFERENCES branches(branch_id),
    FOREIGN KEY (consultant_id) REFERENCES sales_consultants(consultant_id)
);

-- 8. Vehicle Bookings
-- FIX: vehicle_id is no longer UNIQUE (a cancelled booking used to lock a car forever).
-- Double-booking is now prevented by a PARTIAL UNIQUE INDEX on active bookings.
CREATE TABLE bookings (
    booking_id       INTEGER PRIMARY KEY AUTOINCREMENT,
    inquiry_id       INTEGER,
    customer_id      INTEGER NOT NULL,
    vehicle_id       INTEGER NOT NULL,
    consultant_id    INTEGER NOT NULL,
    branch_id        INTEGER NOT NULL,
    booking_amount   DECIMAL(15,2) NOT NULL CHECK(booking_amount > 0),
    discount_amount  DECIMAL(15,2) DEFAULT 0.00 CHECK(discount_amount >= 0),
    payment_mode     VARCHAR(30) NOT NULL CHECK(payment_mode IN ('Full Cash','Bank Leasing','Installments')),
    status           VARCHAR(20) DEFAULT 'Confirmed'
                     CHECK(status IN ('Pending Approval','Confirmed','Completed','Cancelled')),
    booked_at        DATETIME DEFAULT CURRENT_TIMESTAMP,
    delivered_at     DATETIME,                                          -- [NEW] delivery-time analytics
    FOREIGN KEY (inquiry_id)    REFERENCES inquiries(inquiry_id),
    FOREIGN KEY (customer_id)   REFERENCES customers(customer_id),
    FOREIGN KEY (vehicle_id)    REFERENCES vehicles(vehicle_id),
    FOREIGN KEY (consultant_id) REFERENCES sales_consultants(consultant_id),
    FOREIGN KEY (branch_id)     REFERENCES branches(branch_id)
);
CREATE UNIQUE INDEX uq_bookings_active_vehicle
    ON bookings(vehicle_id) WHERE status IN ('Pending Approval','Confirmed','Completed');

-- 9. Service Workshops & Jobs
CREATE TABLE workshops (
    workshop_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    branch_id      INTEGER UNIQUE NOT NULL,
    total_bays     INTEGER NOT NULL DEFAULT 6 CHECK(total_bays > 0),
    occupied_bays  INTEGER NOT NULL DEFAULT 0,
    CHECK(occupied_bays >= 0 AND occupied_bays <= total_bays),
    FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
);

CREATE TABLE service_jobs (
    job_id          INTEGER PRIMARY KEY AUTOINCREMENT,
    workshop_id     INTEGER NOT NULL,
    customer_id     INTEGER NOT NULL,
    vehicle_reg_no  VARCHAR(30) NOT NULL,
    job_type        VARCHAR(30) NOT NULL CHECK(job_type IN ('Routine Service','Warranty Repair','Urgent Repair')),
    estimated_cost  DECIMAL(12,2) NOT NULL CHECK(estimated_cost >= 0),
    status          VARCHAR(20) DEFAULT 'In-Progress' CHECK(status IN ('Queued','In-Progress','Escalated','Completed')),
    created_at      DATETIME DEFAULT CURRENT_TIMESTAMP,
    completed_at    DATETIME,                                           -- [NEW]
    FOREIGN KEY (workshop_id) REFERENCES workshops(workshop_id),
    FOREIGN KEY (customer_id) REFERENCES customers(customer_id)
);

-- 10. Financial Transactions   ('Trade-In' type added for trade-in valuations)
CREATE TABLE financial_transactions (
    tx_id           INTEGER PRIMARY KEY AUTOINCREMENT,
    branch_id       INTEGER NOT NULL,
    reference_id    INTEGER,
    tx_type         VARCHAR(30) NOT NULL
                    CHECK(tx_type IN ('Vehicle Sale','Booking Advance','Service Billing','Procurement','Expense','Refund','Trade-In')),
    amount          DECIMAL(15,2) NOT NULL CHECK(amount > 0),
    invoice_number  VARCHAR(50) UNIQUE NOT NULL,
    recorded_by     INTEGER NOT NULL,
    tx_timestamp    DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (branch_id)   REFERENCES branches(branch_id),
    FOREIGN KEY (recorded_by) REFERENCES users(user_id)
);

-- 11. Approval Requests Workflow
CREATE TABLE approval_requests (
    request_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    request_type  VARCHAR(40) NOT NULL
                  CHECK(request_type IN ('High Discount','Inter-Branch Transfer','Booking Refund','Large Procurement')),
    target_id     INTEGER NOT NULL,
    details       TEXT NOT NULL,
    requested_by  INTEGER NOT NULL,
    approved_by   INTEGER,
    status        VARCHAR(20) DEFAULT 'Pending' CHECK(status IN ('Pending','Approved','Rejected')),
    created_at    DATETIME DEFAULT CURRENT_TIMESTAMP,
    resolved_at   DATETIME,
    FOREIGN KEY (requested_by) REFERENCES users(user_id),
    FOREIGN KEY (approved_by)  REFERENCES users(user_id)
);

-- 12. Audit Logs
CREATE TABLE audit_logs (
    log_id          INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id         INTEGER,
    action          VARCHAR(100) NOT NULL,
    table_affected  VARCHAR(50)  NOT NULL,
    record_id       INTEGER,
    details         TEXT,
    logged_at       DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- =========================  [NEW] TABLES  ===========================
-- 13. Inter-branch vehicle transfers (request -> approve -> in transit -> received)
CREATE TABLE inter_branch_transfers (
    transfer_id     INTEGER PRIMARY KEY AUTOINCREMENT,
    vehicle_id      INTEGER NOT NULL,
    from_branch_id  INTEGER NOT NULL,
    to_branch_id    INTEGER NOT NULL,
    requested_by    INTEGER NOT NULL,
    status          VARCHAR(20) NOT NULL DEFAULT 'Pending Approval'
                    CHECK(status IN ('Pending Approval','Approved','In-Transit','Completed','Rejected','Cancelled')),
    requested_at    DATETIME DEFAULT CURRENT_TIMESTAMP,
    completed_at    DATETIME,
    CHECK(from_branch_id <> to_branch_id),
    FOREIGN KEY (vehicle_id)     REFERENCES vehicles(vehicle_id),
    FOREIGN KEY (from_branch_id) REFERENCES branches(branch_id),
    FOREIGN KEY (to_branch_id)   REFERENCES branches(branch_id),
    FOREIGN KEY (requested_by)   REFERENCES users(user_id)
);

-- 14. Stock movement ledger (allocated vs sold/delivered vehicles, issued vs consumed parts)
CREATE TABLE stock_movements (
    movement_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    item_type      VARCHAR(10) NOT NULL CHECK(item_type IN ('Vehicle','Part')),
    item_id        INTEGER NOT NULL,
    branch_id      INTEGER NOT NULL,
    movement_type  VARCHAR(20) NOT NULL
                   CHECK(movement_type IN ('Reserved','Released','Sold','Delivered','Transfer-Out','Transfer-In','Issue','Receive','Consume')),
    qty            INTEGER NOT NULL DEFAULT 1 CHECK(qty > 0),
    reference      TEXT,
    logged_at      DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
);

-- 15. Low-stock threshold alerts
CREATE TABLE stock_alerts (
    alert_id       INTEGER PRIMARY KEY AUTOINCREMENT,
    part_id        INTEGER NOT NULL,
    branch_id      INTEGER NOT NULL,
    stock_qty      INTEGER NOT NULL,
    min_threshold  INTEGER NOT NULL,
    status         VARCHAR(10) NOT NULL DEFAULT 'Open' CHECK(status IN ('Open','Resolved')),
    created_at     DATETIME DEFAULT CURRENT_TIMESTAMP,
    resolved_at    DATETIME,
    FOREIGN KEY (part_id)   REFERENCES parts_inventory(part_id),
    FOREIGN KEY (branch_id) REFERENCES branches(branch_id)
);

-- 16. Consultant activity history
CREATE TABLE consultant_activity_log (
    activity_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    consultant_id  INTEGER NOT NULL,
    inquiry_id     INTEGER,
    activity       VARCHAR(50) NOT NULL,
    old_status     VARCHAR(20),
    new_status     VARCHAR(20),
    logged_at      DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (consultant_id) REFERENCES sales_consultants(consultant_id)
);
