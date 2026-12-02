-- =====================================================================
-- Smart Car Showroom MIS  |  04_SQL/dml.sql   (SQLite 3)
-- Run AFTER ddl.sql and BEFORE triggers.sql (data is loaded already
-- consistent with the business rules the triggers enforce later).
--   PART A  realistic hand-written sample data (all roles, all workflows)
--   PART B  large generated data set for the index / view benchmarks
--           (~50k vehicles, ~20k customers, 100k inquiries, ~20k bookings,
--            ~100k financial transactions, 20k service jobs, 3k parts)
-- Login password for every user: admin123  (SHA-256 hash, see app.py)
-- =====================================================================
PRAGMA foreign_keys = ON;

-- ============================== PART A ===============================

INSERT INTO branches (branch_name, city, address, monthly_budget) VALUES
('Islamabad Flagship Motors', 'Islamabad', 'Plot 14, I-9 Industrial Area', 15000000),
('Lahore Gulberg Auto Hub',   'Lahore',    'Main Boulevard, Gulberg III',  20000000),
('Karachi Clifton Motors',    'Karachi',   'Block 4, Clifton',             22000000);

-- password for all: admin123
INSERT INTO users (username, password_hash, full_name, role, branch_id) VALUES
('admin',      '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Afzal Khan (System Admin)', 'Administrator',     1),
('sales1',     '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Bilal Ahmed',              'Sales Consultant',  1),
('workshop1',  '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Usman Tariq',              'Workshop Manager',  1),
('inventory1', '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Zainab Raza',             'Inventory Manager', 1),
('finance1',   '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Hamza Sheikh',            'Finance Officer',   1),
('sales2',     '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Sana Malik',              'Sales Consultant',  2),
('sales3',     '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Faisal Qureshi',          'Sales Consultant',  3),
('sales4',     '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Mehwish Noor',            'Sales Consultant',  1),
('sales5',     '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Adeel Rauf',              'Sales Consultant',  2),
('sales6',     '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Rabia Anwar',             'Sales Consultant',  3),
('workshop2',  '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Shahid Iqbal',            'Workshop Manager',  2),
('workshop3',  '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Naveed Baig',             'Workshop Manager',  3),
('inventory2', '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Kiran Javed',             'Inventory Manager', 2),
('finance2',   '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'Omer Farooq',             'Finance Officer',   2);

-- (user_id, specialization, status, historical sales base, discount limit)
INSERT INTO sales_consultants (user_id, specialization, status, total_sales_count, discount_limit) VALUES
(2,  'New Cars',            'Available', 14, 100000),   -- consultant 1  (Islamabad)  <- kept Available for demos
(6,  'New Cars',            'Completed', 22, 100000),   -- consultant 2  (Lahore)
(7,  'New Cars',            'Busy',      18, 150000),   -- consultant 3  (Karachi)
(8,  'Used Cars',           'Assigned',   9,  75000),   -- consultant 4  (Islamabad)
(9,  'Car Financing',       'Busy',      11, 100000),   -- consultant 5  (Lahore)
(10, 'Commercial Vehicles', 'Assigned',   7, 200000);   -- consultant 6  (Karachi)

INSERT INTO customers (full_name, cnic, phone, email) VALUES
('Tariq Mahmood',    '61101-4829104-1', '0300-5123456', 'tariq.m@example.pk'),
('Ayesha Siddiqui',  '35202-9918273-2', '0321-8877665', 'ayesha.s@example.pk'),
('Kamran Akmal',     '42301-1122334-5', '0333-4455667', 'kamran.a@example.pk'),
('Nadia Hussain',    '37405-5566778-4', '0345-1234567', 'nadia.h@example.pk'),
('Imran Shah',       '35201-7788990-3', '0311-9988776', 'imran.s@example.pk'),
('Sadia Farooq',     '61101-3344556-8', '0302-4455667', 'sadia.f@example.pk'),
('Hassan Raza',      '35202-1239874-5', '0322-7766554', 'hassan.r@example.pk'),
('Mariam Aslam',     '42201-6677889-0', '0336-1122334', 'mariam.a@example.pk'),
('Zubair Khan',      '42101-2233445-7', '0343-5566778', 'zubair.k@example.pk'),
('Fatima Zahra',     '37405-9900112-6', '0315-8899001', 'fatima.z@example.pk'),
('Owais Chaudhry',   '35201-4455667-9', '0301-6677889', 'owais.c@example.pk'),
('Hira Mansoor',     '61101-8899776-2', '0304-3344556', 'hira.m@example.pk');

-- Vehicles (1-5 are the original seed rows; 11-14 match the bookings below)
INSERT INTO vehicles (vin_chassis, make, model, variant, color, condition_type, purchase_cost, selling_price, status, branch_id, arrival_date) VALUES
('VIN-PK-9001', 'Honda',   'Civic',         'RS Turbo',          'Crystal Black', 'New',      8600000,  9850000, 'Available', 1, date('now','-20 days')),
('VIN-PK-9002', 'Toyota',  'Corolla',       'Altis Grande X',    'Super White',   'New',      6800000,  7550000, 'Available', 1, date('now','-45 days')),
('VIN-PK-9003', 'Hyundai', 'Tucson',        'AWD A/T Ultimate',  'Phantom Black', 'New',      7900000,  8850000, 'Available', 1, date('now','-75 days')),
('VIN-PK-9004', 'KIA',     'Sportage',      'FWD',               'Mercury Blue',  'Used',     6100000,  6900000, 'Available', 2, date('now','-130 days')),
('VIN-PK-9005', 'Toyota',  'Hilux',         'Revo Rocco',        'Attitude Black','New',     13200000, 14800000, 'Available', 3, date('now','-15 days')),
('VIN-PK-9006', 'Honda',   'City',          '1.5L Aspire',       'Lunar Silver',  'New',      4900000,  5550000, 'Available', 1, date('now','-100 days')),
('VIN-PK-9007', 'Suzuki',  'Swift',         'GLX CVT',           'Pearl Red',     'New',      3700000,  4150000, 'Available', 1, date('now','-5 days')),
('VIN-PK-9008', 'Toyota',  'Yaris',         'ATIV X CVT',        'Silver Metallic','New',     4600000,  5200000, 'Available', 2, date('now','-200 days')),
('VIN-PK-9009', 'KIA',     'Stonic',        'EX+',               'Aurora Black',  'New',      4400000,  4950000, 'Available', 2, date('now','-35 days')),
('VIN-PK-9010', 'Honda',   'BR-V',          'i-VTEC S',          'Meteoroid Gray','New',      5400000,  6050000, 'Available', 3, date('now','-55 days')),
('VIN-PK-9011', 'Toyota',  'Fortuner',      'Legender',          'Pearl White',   'New',     17500000, 19400000, 'Reserved',  3, date('now','-50 days')),
('VIN-PK-9012', 'Suzuki',  'Alto',          'VXL AGS',           'Cultured Beige','New',      2800000,  3150000, 'Sold',      2, date('now','-70 days')),
('VIN-PK-9013', 'Hyundai', 'Elantra',       'GLS',               'Polar White',   'New',      5400000,  6100000, 'Delivered', 1, date('now','-120 days')),
('VIN-PK-9014', 'Toyota',  'Corolla Cross', 'Hybrid HEV',        'Attitude Black','New',      7000000,  7900000, 'Reserved',  2, date('now','-30 days')),
('VIN-PK-9015', 'Honda',   'Civic',         'Oriel (Trade-In)',  'Rally Red',     'Trade-In', 3900000,  4500000, 'Available', 1, date('now','-12 days')),
('VIN-PK-9016', 'Changan', 'Alsvin',        'Lumiere',           'Ocean Blue',    'New',      3900000,  4350000, 'Available', 3, date('now','-95 days'));

INSERT INTO inquiries (customer_id, branch_id, consultant_id, inquiry_type, interested_model, priority, status, created_at, first_contacted_at, updated_at) VALUES
(1,  1, 4, 'Purchase',            'Honda Civic RS Turbo',       'Hot Lead', 'Negotiation', datetime('now','-9 days'),  datetime('now','-9 days','+25 minutes'),  datetime('now','-1 days')),
(2,  1, 4, 'Test Drive',          'Hyundai Tucson AWD',         'High',     'Test Drive',  datetime('now','-6 days'),  datetime('now','-6 days','+90 minutes'),  datetime('now','-2 days')),
(3,  2, 2, 'Purchase',            'Toyota Yaris ATIV X',        'Normal',   'Contacted',   datetime('now','-4 days'),  datetime('now','-4 days','+3 hours'),     datetime('now','-3 days')),
(4,  3, 3, 'Purchase',            'Toyota Fortuner Legender',   'Hot Lead', 'Booked',      datetime('now','-14 days'), datetime('now','-14 days','+10 minutes'), datetime('now','-10 days')),
(5,  2, 2, 'Purchase',            'Suzuki Alto VXL AGS',        'Normal',   'Booked',      datetime('now','-30 days'), datetime('now','-30 days','+2 hours'),    datetime('now','-25 days')),
(6,  1, 4, 'Purchase',            'Hyundai Elantra GLS',        'Normal',   'Delivered',   datetime('now','-70 days'), datetime('now','-70 days','+40 minutes'), datetime('now','-50 days')),
(7,  2, 5, 'Purchase',            'Toyota Corolla Cross Hybrid','High',     'Booked',      datetime('now','-8 days'),  datetime('now','-8 days','+15 minutes'),  datetime('now','-2 days')),
(8,  3, 6, 'Trade-In',            'Toyota Hilux Revo',          'Normal',   'New',         datetime('now','-1 days'),  NULL,                                    datetime('now','-1 days')),
(9,  3, 6, 'Service Appointment', 'Honda BR-V service',         'Normal',   'Contacted',   datetime('now','-2 days'),  datetime('now','-2 days','+6 hours'),     datetime('now','-2 days')),
(10, 3, 6, 'Purchase',            'Honda BR-V i-VTEC S',        'Normal',   'Lost',        datetime('now','-45 days'), datetime('now','-45 days','+1 hours'),    datetime('now','-40 days')),
(11, 2, 5, 'Test Drive',          'KIA Stonic EX+',             'High',     'Contacted',   datetime('now','-3 days'),  datetime('now','-3 days','+30 minutes'),  datetime('now','-3 days')),
(12, 1, 4, 'Purchase',            'Honda City 1.5L Aspire',     'Hot Lead', 'New',         datetime('now','-0 days'),  NULL,                                    datetime('now','-0 days'));

-- Bookings (vehicle statuses above are consistent: 11 Reserved, 12 Sold, 13 Delivered, 14 Reserved/pending)
INSERT INTO bookings (inquiry_id, customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status, booked_at, delivered_at) VALUES
(4,    4,  11, 3, 3, 2500000,   0,      'Full Cash',    'Confirmed',        datetime('now','-10 days'), NULL),
(5,    5,  12, 2, 2,  400000,   0,      'Bank Leasing', 'Completed',        datetime('now','-25 days'), NULL),
(6,    6,  13, 4, 1, 1200000, 120000,   'Installments', 'Completed',        datetime('now','-60 days'), datetime('now','-50 days')),
(7,    7,  14, 5, 2, 1000000, 150000,   'Installments', 'Pending Approval', datetime('now','-2 days'),  NULL),
(NULL, 10, 10, 6, 3,  500000,   0,      'Full Cash',    'Cancelled',        datetime('now','-40 days'), NULL);

INSERT INTO workshops (branch_id, total_bays, occupied_bays) VALUES (1, 8, 0), (2, 10, 0), (3, 12, 0);

INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status, created_at, completed_at) VALUES
(1, 1, 'ISB-26-101', 'Routine Service',  18500, 'Completed',   datetime('now','-20 days'),  datetime('now','-19 days')),
(1, 2, 'ISB-24-775', 'Warranty Repair',  42000, 'In-Progress', datetime('now','-1 days'),   NULL),
(2, 3, 'LEA-25-330', 'Urgent Repair',    65000, 'Escalated',   datetime('now','-4 days'),   NULL),
(2, 4, 'LEA-23-118', 'Routine Service',  15000, 'In-Progress', datetime('now','-3 days'),   NULL),
(3, 5, 'KHI-26-902', 'Warranty Repair',  38000, 'Queued',      datetime('now','-1 days'),   NULL),
(3, 6, 'KHI-22-415', 'Routine Service',  12000, 'Completed',   datetime('now','-8 days'),   datetime('now','-7 days')),
(1, 7, 'ISB-25-209', 'Routine Service',   9000, 'In-Progress', datetime('now','-6 hours'),  NULL),
(2, 8, 'LEA-26-077', 'Urgent Repair',    90000, 'Escalated',   datetime('now','-2 days'),   NULL);

INSERT INTO inter_branch_transfers (vehicle_id, from_branch_id, to_branch_id, requested_by, status, requested_at) VALUES
(9, 2, 1, 13, 'Pending Approval', datetime('now','-1 days'));

INSERT INTO approval_requests (request_type, target_id, details, requested_by, approved_by, status, created_at, resolved_at) VALUES
('High Discount',         4, 'Discount of PKR 150,000 requested on Booking #4 (Corolla Cross Hybrid)',          9,  NULL, 'Pending',  datetime('now','-2 days'),  NULL),
('Inter-Branch Transfer', 1, 'Transfer VIN-PK-9009 (KIA Stonic) from branch 2 to branch 1',                      13, NULL, 'Pending',  datetime('now','-1 days'),  NULL),
('Large Procurement',     0, 'Quarterly procurement of 12 Civic units from Honda Atlas - PKR 2,500,000 deposit',  4,  1,    'Approved', datetime('now','-15 days'), datetime('now','-14 days')),
('Booking Refund',        5, 'Customer withdrew before delivery - refund advance on Booking #5',                  10, 5,    'Approved', datetime('now','-39 days'), datetime('now','-38 days')),
('Large Procurement',     0, 'Bulk accessory import - PKR 3,200,000',                                              13, 1,    'Rejected', datetime('now','-20 days'), datetime('now','-19 days')),
('High Discount',         3, 'Discount of PKR 120,000 requested on Booking #3 (Elantra GLS)',                      8,  5,    'Approved', datetime('now','-61 days'), datetime('now','-60 days'));

INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by, tx_timestamp) VALUES
(3, 1,    'Booking Advance', 2500000, 'INV-2026-0101', 5,  datetime('now','-10 days')),
(2, 2,    'Booking Advance',  400000, 'INV-2026-0102', 14, datetime('now','-25 days')),
(2, 2,    'Vehicle Sale',    2750000, 'INV-2026-0103', 14, datetime('now','-22 days')),
(1, 3,    'Booking Advance', 1200000, 'INV-2026-0104', 5,  datetime('now','-60 days')),
(1, 3,    'Vehicle Sale',    4780000, 'INV-2026-0105', 5,  datetime('now','-55 days')),
(2, 4,    'Booking Advance', 1000000, 'INV-2026-0106', 14, datetime('now','-2 days')),
(3, 5,    'Booking Advance',  500000, 'INV-2026-0107', 5,  datetime('now','-40 days')),
(3, 5,    'Refund',           500000, 'REF-4',         5,  datetime('now','-38 days')),
(1, NULL, 'Service Billing',   45000, 'INV-2026-0001', 5,  datetime('now','-20 days')),
(2, NULL, 'Service Billing',   38000, 'INV-2026-0002', 14, datetime('now','-12 days')),
(1, 3,    'Procurement',     2500000, 'PO-2026-001',   5,  datetime('now','-14 days')),
(2, NULL, 'Procurement',      850000, 'PO-2026-002',   14, datetime('now','-9 days')),
(1, NULL, 'Expense',          120000, 'EXP-2026-001',  5,  datetime('now','-18 days')),
(2, NULL, 'Expense',           95000, 'EXP-2026-002',  14, datetime('now','-7 days')),
(3, NULL, 'Expense',          210000, 'EXP-2026-003',  5,  datetime('now','-5 days')),
(1, 15,   'Trade-In',        3900000, 'TI-2026-001',   5,  datetime('now','-12 days'));

INSERT INTO parts_inventory (part_code, part_name, category, unit_cost, retail_price, stock_qty, min_threshold, branch_id) VALUES
('PRT-001', 'Synthetic Engine Oil 5W-30 (4L)',  'Spare Part',  6500,  9200, 42, 10, 1),
('PRT-002', 'Ceramic Brake Pads (Front Set)',   'Spare Part', 12000, 16500,  4,  8, 1),
('ACC-101', '4K Dual-Channel Dash Cam',         'Accessory',  18000, 26000, 15,  5, 1),
('ACC-102', '7D Custom Leather Floor Mats',     'Accessory',   8500, 13500,  3,  5, 1),
('PRT-003', 'Synthetic Engine Oil 5W-30 (4L)',  'Spare Part',  6500,  9200, 36, 10, 2),
('PRT-004', 'Ceramic Brake Pads (Front Set)',   'Spare Part', 12000, 16500,  3,  8, 2),
('PRT-005', 'Synthetic Engine Oil 5W-30 (4L)',  'Spare Part',  6500,  9200, 28, 10, 3),
('ACC-103', '17-inch Alloy Rims (Set of 4)',    'Accessory',  72000, 98000,  8,  4, 2),
('ACC-104', '4K Dual-Channel Dash Cam',         'Accessory',  18000, 26000,  2,  5, 3),
('PRT-006', 'Cabin Air Filter',                 'Spare Part',  1800,  3200, 30, 10, 1),
('PRT-007', 'Iridium Spark Plug Set',           'Spare Part',  7400, 10800,  6, 10, 1);

-- Ledger history: parts issued vs consumed, vehicle allocation
INSERT INTO stock_movements (item_type, item_id, branch_id, movement_type, qty, reference, logged_at) VALUES
('Part', 1, 1, 'Receive', 50, 'GRN-2026-014',        datetime('now','-30 days')),
('Part', 1, 1, 'Issue',    8, 'Job ISB-26-101',      datetime('now','-20 days')),
('Part', 1, 1, 'Consume',  6, 'Job ISB-26-101',      datetime('now','-19 days')),
('Part', 2, 1, 'Issue',    6, 'Warranty batch',      datetime('now','-10 days')),
('Part', 2, 1, 'Consume',  6, 'Warranty batch',      datetime('now','-9 days')),
('Part', 4, 1, 'Issue',    5, 'Accessory fitting',   datetime('now','-6 days')),
('Part', 4, 1, 'Consume',  4, 'Accessory fitting',   datetime('now','-5 days')),
('Vehicle', 11, 3, 'Reserved',  1, 'VIN-PK-9011', datetime('now','-10 days')),
('Vehicle', 12, 2, 'Reserved',  1, 'VIN-PK-9012', datetime('now','-25 days')),
('Vehicle', 12, 2, 'Sold',      1, 'VIN-PK-9012', datetime('now','-22 days')),
('Vehicle', 13, 1, 'Reserved',  1, 'VIN-PK-9013', datetime('now','-60 days')),
('Vehicle', 13, 1, 'Sold',      1, 'VIN-PK-9013', datetime('now','-55 days')),
('Vehicle', 13, 1, 'Delivered', 1, 'VIN-PK-9013', datetime('now','-50 days')),
('Vehicle', 14, 2, 'Reserved',  1, 'VIN-PK-9014', datetime('now','-2 days'));

INSERT INTO audit_logs (user_id, action, table_affected, record_id, details, logged_at) VALUES
(2, 'CREATE_INQUIRY',      'inquiries',            1, 'Lead created for Tariq Mahmood (Hot Lead)',                datetime('now','-9 days')),
(9, 'BOOKING_CREATED',     'bookings',             4, 'Vehicle 14 reserved - discount needs approval',            datetime('now','-2 days')),
(5, 'FINANCIAL_TX_Refund', 'financial_transactions', 8, 'Invoice: REF-4 | Amount: PKR 500000',                    datetime('now','-38 days')),
(1, 'APPROVAL_APPROVED',   'approval_requests',    3, 'Request #3 marked Approved',                                datetime('now','-14 days'));

INSERT INTO consultant_activity_log (consultant_id, inquiry_id, activity, old_status, new_status, logged_at) VALUES
(3, 4, 'LEAD_ASSIGNED',      NULL,        'New',    datetime('now','-14 days')),
(3, NULL, 'AVAILABILITY_CHANGE', 'Assigned', 'Busy', datetime('now','-10 days')),
(2, NULL, 'AVAILABILITY_CHANGE', 'Busy', 'Completed', datetime('now','-22 days'));

-- ============================== PART B ===============================
-- Large generated data set (pure SQL, deterministic). Uses TEMP helper tables.

CREATE TEMP TABLE tmp_n (n INTEGER PRIMARY KEY);
WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM s WHERE n < 100000)
INSERT INTO tmp_n SELECT n FROM s;

CREATE TEMP TABLE tmp_models (i INTEGER, make TEXT, model TEXT, variant TEXT, cost REAL, price REAL);
INSERT INTO tmp_models VALUES
(0,'Honda','Civic','RS Turbo',8600000,9850000),   (1,'Toyota','Corolla','Altis',6800000,7550000),
(2,'Hyundai','Tucson','AWD Ultimate',7900000,8850000), (3,'KIA','Sportage','FWD',6100000,6900000),
(4,'Toyota','Hilux','Revo Rocco',13200000,14800000), (5,'Suzuki','Swift','GLX',3700000,4150000),
(6,'Honda','City','Aspire',4900000,5550000),     (7,'Toyota','Yaris','ATIV X',4600000,5200000),
(8,'KIA','Stonic','EX+',4400000,4950000),         (9,'Suzuki','Alto','VXL AGS',2800000,3150000);
CREATE TEMP TABLE tmp_colors (i INTEGER, c TEXT);
INSERT INTO tmp_colors VALUES (0,'Black'),(1,'White'),(2,'Silver'),(3,'Blue'),(4,'Red'),(5,'Grey');
CREATE TEMP TABLE tmp_fn (i INTEGER, name TEXT);
INSERT INTO tmp_fn VALUES (0,'Ali'),(1,'Hassan'),(2,'Fatima'),(3,'Sana'),(4,'Omar'),(5,'Zara'),(6,'Imran'),(7,'Hina'),(8,'Bilal'),(9,'Nadia');
CREATE TEMP TABLE tmp_ln (i INTEGER, name TEXT);
INSERT INTO tmp_ln VALUES (0,'Khan'),(1,'Malik'),(2,'Ahmed'),(3,'Sheikh'),(4,'Butt'),(5,'Qureshi'),(6,'Chaudhry'),(7,'Raza'),(8,'Siddiqui'),(9,'Mirza');

-- 20,000 customers (ids 13..20012)
INSERT INTO customers (full_name, cnic, phone, email)
SELECT fn.name || ' ' || ln.name,
       printf('%05d-%07d-%d', 10000 + (n % 90), n, n % 10),
       printf('03%02d-%07d', n % 50, (n * 7) % 10000000),
       lower(fn.name) || '.' || lower(ln.name) || n || '@example.pk'
  FROM tmp_n JOIN tmp_fn fn ON fn.i = n % 10 JOIN tmp_ln ln ON ln.i = (n / 10) % 10
 WHERE n <= 20000;

-- 50,000 vehicles: branch mix 45/30/25 %, sell-through differs per branch, unsold stock skews recent
INSERT INTO vehicles (vin_chassis, make, model, variant, color, condition_type, purchase_cost, selling_price, status, branch_id, arrival_date)
SELECT 'VIN-LG-' || printf('%06d', t.n), m.make, m.model, m.variant, c.c,
       CASE WHEN t.n % 7 = 0 THEN 'Used' WHEN t.n % 23 = 0 THEN 'Trade-In' ELSE 'New' END,
       ROUND(m.cost * (0.95 + (t.n % 11) / 100.0)),
       ROUND(m.cost * (0.95 + (t.n % 11) / 100.0) * (1.08 + (t.n % 5) / 100.0)),
       t.st, t.b,
       CASE WHEN t.st = 'Available'
            THEN date('now', '-' || CAST(((t.n * 13) % 240) * (((t.n * 7) % 100) + 20) / 120.0 AS INTEGER) || ' days')
            ELSE date('2025-01-01', '+' || ((t.n * 13) % 650) || ' days') END
  FROM (SELECT n, CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END AS b,
               CASE CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END
                 WHEN 1 THEN CASE (n / 10) % 10 WHEN 6 THEN 'Reserved' WHEN 7 THEN 'Sold' WHEN 8 THEN 'Sold' WHEN 9 THEN 'Delivered' ELSE 'Available' END
                 WHEN 2 THEN CASE (n / 10) % 10 WHEN 7 THEN 'Reserved' WHEN 8 THEN 'Sold' WHEN 9 THEN 'Delivered' ELSE 'Available' END
                 ELSE        CASE (n / 10) % 10 WHEN 5 THEN 'Reserved' WHEN 6 THEN 'Sold' WHEN 7 THEN 'Sold' WHEN 8 THEN 'Sold' WHEN 9 THEN 'Delivered' ELSE 'Available' END
               END AS st
          FROM tmp_n WHERE n <= 50000) t
  JOIN tmp_models m ON m.i = t.n % 10 JOIN tmp_colors c ON c.i = t.n % 6;

-- 100,000 inquiries / leads (ids 13..)
INSERT INTO inquiries (customer_id, branch_id, consultant_id, inquiry_type, interested_model, priority, status, created_at, first_contacted_at, updated_at)
SELECT customer_id, branch_id, consultant_id, inquiry_type, interested_model, priority, status, created_at,
       CASE WHEN status = 'New' THEN NULL ELSE datetime(created_at, '+' || CAST((5 + (n * 17) % 1500) / (CASE priority WHEN 'Hot Lead' THEN 6.0 WHEN 'High' THEN 3.0 ELSE 1.0 END) AS INTEGER) || ' minutes') END,
       CASE WHEN status = 'New' THEN created_at ELSE datetime(created_at, '+' || CAST((5 + (n * 17) % 1500) / (CASE priority WHEN 'Hot Lead' THEN 6.0 WHEN 'High' THEN 3.0 ELSE 1.0 END) AS INTEGER) || ' minutes') END
  FROM (SELECT n,
               12 + 1 + (n * 17) % 20000                                         AS customer_id,
               CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END                                                                AS branch_id,
               (CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END) + 3 * ((n / 3) % 2)                                         AS consultant_id,
               CASE n % 4 WHEN 0 THEN 'Test Drive' WHEN 1 THEN 'Purchase' WHEN 2 THEN 'Trade-In' ELSE 'Service Appointment' END AS inquiry_type,
               (SELECT make || ' ' || model FROM tmp_models WHERE i = (n / 2) % 10) AS interested_model,
               CASE WHEN (n / 3) % 10 = 0 THEN 'Hot Lead' WHEN (n / 3) % 10 IN (1, 2) THEN 'High' ELSE 'Normal' END AS priority,
               CASE ((n / 5) % 20)
                    WHEN 0 THEN 'New' WHEN 1 THEN 'New' WHEN 2 THEN 'New' WHEN 3 THEN 'New'
                    WHEN 4 THEN 'Contacted' WHEN 5 THEN 'Contacted' WHEN 6 THEN 'Contacted'
                    WHEN 7 THEN 'Test Drive' WHEN 8 THEN 'Test Drive'
                    WHEN 9 THEN 'Negotiation' WHEN 10 THEN 'Negotiation' WHEN 11 THEN 'Negotiation'
                    WHEN 12 THEN 'Booked' WHEN 13 THEN 'Booked' WHEN 14 THEN 'Booked'
                    WHEN 15 THEN 'Delivered' WHEN 16 THEN 'Delivered'
                    ELSE 'Lost' END                                               AS status,
               datetime('2025-01-01', '+' || ((n * 7) % 690) || ' days', '+' || ((n * 131) % 1440) || ' minutes') AS created_at
          FROM tmp_n WHERE n <= 100000);

-- Bookings for every non-Available large vehicle (consistent with vehicle status)
INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status, booked_at)
SELECT 12 + 1 + (v.vehicle_id * 31) % 20000,
       v.vehicle_id,
       CASE WHEN v.branch_id + 3 * (v.vehicle_id % 2) = 1 THEN 4 ELSE v.branch_id + 3 * (v.vehicle_id % 2) END,
       v.branch_id,
       ROUND(v.selling_price * 0.2),
       CASE WHEN v.vehicle_id % 9 = 0 THEN 50000 ELSE 0 END,
       CASE v.vehicle_id % 3 WHEN 0 THEN 'Full Cash' WHEN 1 THEN 'Bank Leasing' ELSE 'Installments' END,
       CASE v.status WHEN 'Reserved' THEN 'Confirmed' ELSE 'Completed' END,
       datetime(v.arrival_date, '+' || (5 + v.vehicle_id % 20) || ' days', '+' || (v.vehicle_id % 1440) || ' minutes')
  FROM vehicles v
 WHERE v.vin_chassis LIKE 'VIN-LG-%' AND v.status <> 'Available';

UPDATE bookings
   SET delivered_at = datetime(booked_at, '+' || (3 + booking_id % 15) || ' days')
 WHERE booking_id > 5
   AND vehicle_id IN (SELECT vehicle_id FROM vehicles WHERE status = 'Delivered');

-- Financial ledger (~100k rows): advances, sales, service billing, expenses, procurement (< PKR 2M, no approval needed)
INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by, tx_timestamp)
SELECT branch_id, booking_id, 'Booking Advance', booking_amount, 'LGA-' || booking_id, 5, booked_at
  FROM bookings WHERE booking_id > 5;

INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by, tx_timestamp)
SELECT b.branch_id, b.booking_id, 'Vehicle Sale', v.selling_price - b.discount_amount - b.booking_amount,
       'LGS-' || b.booking_id, 5, datetime(b.booked_at, '+7 days')
  FROM bookings b JOIN vehicles v ON v.vehicle_id = b.vehicle_id
 WHERE b.booking_id > 5 AND b.status = 'Completed';

INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by, tx_timestamp)
SELECT CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END, NULL, 'Service Billing', 5000 + (n * 37) % 60000, 'LGB-' || n, 5,
       datetime('2025-01-01', '+' || ((n * 11) % 690) || ' days', '+' || ((n * 53) % 1440) || ' minutes')
  FROM tmp_n WHERE n <= 45000;

INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by, tx_timestamp)
SELECT CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END, NULL, 'Expense', 2000 + (n * 53) % 150000, 'LGE-' || n, 5,
       datetime('2025-01-01', '+' || ((n * 19) % 690) || ' days', '+' || ((n * 71) % 1440) || ' minutes')
  FROM tmp_n WHERE n <= 15000;

INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by, tx_timestamp)
SELECT CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END, NULL, 'Procurement', 100000 + (n * 977) % 1800000, 'LGP-' || n, 5,
       datetime('2025-01-01', '+' || ((n * 23) % 690) || ' days', '+' || ((n * 41) % 1440) || ' minutes')
  FROM tmp_n WHERE n <= 5000;

-- 20,000 service jobs (3 In-Progress, 3 Queued, rest Completed)
INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status, created_at, completed_at)
SELECT workshop_id, customer_id, reg, job_type, cost, status, created_at,
       CASE WHEN status = 'Completed' THEN datetime(created_at, '+' || (1 + n % 5) || ' days') END
  FROM (SELECT n, CASE WHEN ((n / 7) % 20) < 9 THEN 1 WHEN ((n / 7) % 20) < 15 THEN 2 ELSE 3 END AS workshop_id, 12 + 1 + (n * 29) % 20000 AS customer_id,
               printf('REG-%05d', n) AS reg,
               CASE WHEN (n / 3) % 10 <= 6 THEN 'Routine Service' WHEN (n / 3) % 10 <= 8 THEN 'Warranty Repair' ELSE 'Urgent Repair' END AS job_type,
               3000 + (n * 113) % 90000 AS cost,
               CASE WHEN n <= 3 THEN 'In-Progress' WHEN n <= 6 THEN 'Queued' ELSE 'Completed' END AS status,
               CASE WHEN n <= 9 THEN datetime('now', '-' || n || ' days')
                    ELSE datetime('2025-01-01', '+' || ((n * 5) % 690) || ' days', '+' || ((n * 37) % 1440) || ' minutes') END AS created_at
          FROM tmp_n WHERE n <= 20000);

-- 3,000 parts / accessories (branch-specific part codes)
INSERT INTO parts_inventory (part_code, part_name, category, unit_cost, retail_price, stock_qty, min_threshold, branch_id)
SELECT 'LP-' || printf('%05d', n),
       CASE n % 8 WHEN 0 THEN 'Brake Pad Set' WHEN 1 THEN 'Oil Filter' WHEN 2 THEN 'Air Filter' WHEN 3 THEN 'Floor Mat Set'
                  WHEN 4 THEN 'Spark Plug Set' WHEN 5 THEN 'Wiper Blade Set' WHEN 6 THEN 'Dash Cam' ELSE 'Battery 12V' END || ' M' || (n % 97),
       CASE WHEN n % 8 IN (3, 6) THEN 'Accessory' ELSE 'Spare Part' END,
       500 + (n * 31) % 20000,
       800 + (n * 31) % 20000 + (n % 5) * 400,
       (n * 7) % 200, 10, 1 + n % 3
  FROM tmp_n WHERE n <= 3000;

DROP TABLE tmp_n; DROP TABLE tmp_models; DROP TABLE tmp_colors; DROP TABLE tmp_fn; DROP TABLE tmp_ln;

-- ===================== post-load consistency fix-ups ==================
UPDATE workshops
   SET occupied_bays = (SELECT COUNT(*) FROM service_jobs sj
                         WHERE sj.workshop_id = workshops.workshop_id AND sj.status IN ('In-Progress', 'Escalated'));

UPDATE sales_consultants
   SET total_sales_count = total_sales_count +
       (SELECT COUNT(*) FROM bookings b WHERE b.consultant_id = sales_consultants.consultant_id AND b.status = 'Completed');

INSERT INTO stock_alerts (part_id, branch_id, stock_qty, min_threshold)
SELECT part_id, branch_id, stock_qty, min_threshold FROM parts_inventory WHERE stock_qty <= min_threshold;
