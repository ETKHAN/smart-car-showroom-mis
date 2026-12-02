import os
import sqlite3
import hashlib
import uuid
from functools import wraps
from flask import Flask, render_template, request, jsonify, session

app = Flask(__name__)
app.secret_key = "afzosec_enterprise_showroom_secret_key"
DB_PATH = "showroom_mis.db"


def hash_pw(password):
    return hashlib.sha256(password.encode()).hexdigest()


def get_db():
    conn = sqlite3.connect(DB_PATH, timeout=15.0)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON;")
    return conn


def init_db():
    if os.path.exists(DB_PATH):
        return
    conn = get_db()
    cur = conn.cursor()

    base_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    sql_files = [
        os.path.join(base_dir, "04_SQL", "ddl.sql"),
        os.path.join(base_dir, "06_Triggers", "triggers.sql"),
        os.path.join(base_dir, "07_Views", "views.sql"),
        os.path.join(base_dir, "08_Indexing", "indexes.sql"),
    ]
    for path in sql_files:
        if os.path.exists(path):
            with open(path, "r", encoding="utf-8") as f:
                cur.executescript(f.read())

    cur.executemany(
        "INSERT INTO branches (branch_name, city, address, monthly_budget) VALUES (?, ?, ?, ?)",
        [
            ("Islamabad Flagship Motors", "Islamabad", "Plot 14, I-9 Industrial Area", 15000000),
            ("Lahore Gulberg Auto Hub", "Lahore", "Main Boulevard, Gulberg III", 20000000),
            ("Karachi Clifton Motors", "Karachi", "Block 4, Clifton", 22000000),
        ],
    )

    pw = hash_pw("admin123")
    cur.executemany(
        "INSERT INTO users (username, password_hash, full_name, role, branch_id) VALUES (?, ?, ?, ?, ?)",
        [
            ("admin", pw, "Afzal Khan (System Admin)", "Administrator", 1),
            ("sales1", pw, "Bilal Ahmed", "Sales Consultant", 1),
            ("workshop1", pw, "Usman Tariq", "Workshop Manager", 1),
            ("inventory1", pw, "Zainab Raza", "Inventory Manager", 1),
            ("finance1", pw, "Hamza Sheikh", "Finance Officer", 1),
        ],
    )

    cur.execute(
        "INSERT INTO sales_consultants (user_id, specialization, status, total_sales_count) VALUES (2, 'New Cars', 'Available', 14)"
    )

    cur.executemany(
        "INSERT INTO workshops (branch_id, total_bays, occupied_bays) VALUES (?, ?, ?)",
        [(1, 8, 3), (2, 10, 5), (3, 12, 4)],
    )

    cur.executemany(
        "INSERT INTO customers (full_name, cnic, phone, email) VALUES (?, ?, ?, ?)",
        [
            ("Tariq Mahmood", "61101-4829104-1", "0300-5123456", "tariq.m@example.pk"),
            ("Ayesha Siddiqui", "35202-9918273-2", "0321-8877665", "ayesha.s@example.pk"),
            ("Kamran Akmal", "42301-1122334-5", "0333-4455667", "kamran.a@example.pk"),
        ],
    )

    cur.executemany(
        """INSERT INTO vehicles (vin_chassis, make, model, variant, color, condition_type, purchase_cost, selling_price, status, branch_id)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
        [
            ("VIN-PK-9001", "Honda", "Civic", "RS Turbo", "Crystal Black", "New", 8600000, 9850000, "Available", 1),
            ("VIN-PK-9002", "Toyota", "Corolla", "Altis Grande X", "Super White", "New", 6800000, 7550000, "Available", 1),
            ("VIN-PK-9003", "Hyundai", "Tucson", "AWD A/T Ultimate", "Phantom Black", "New", 7900000, 8850000, "Available", 1),
            ("VIN-PK-9004", "KIA", "Sportage", "FWD", "Mercury Blue", "Used", 6100000, 6900000, "Available", 2),
            ("VIN-PK-9005", "Toyota", "Hilux", "Revo Rocco", "Attitude Black", "New", 13200000, 14800000, "Available", 3),
        ],
    )

    cur.executemany(
        """INSERT INTO parts_inventory (part_code, part_name, category, unit_cost, retail_price, stock_qty, min_threshold, branch_id)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
        [
            ("PRT-001", "Synthetic Engine Oil 5W-30 (4L)", "Spare Part", 6500, 9200, 42, 10, 1),
            ("PRT-002", "Ceramic Brake Pads (Front Set)", "Spare Part", 12000, 16500, 4, 8, 1),
            ("ACC-101", "4K Dual-Channel Dash Cam", "Accessory", 18000, 26000, 15, 5, 1),
            ("ACC-102", "7D Custom Leather Floor Mats", "Accessory", 8500, 13500, 3, 5, 1),
        ],
    )

    cur.executemany(
        """INSERT INTO inquiries (customer_id, branch_id, consultant_id, inquiry_type, interested_model, priority, status)
           VALUES (?, ?, ?, ?, ?, ?, ?)""",
        [
            (1, 1, 1, "Purchase", "Honda Civic RS Turbo", "Hot Lead", "Negotiation"),
            (2, 1, 1, "Test Drive", "Hyundai Tucson AWD", "High", "Test Drive"),
        ],
    )

    cur.execute(
        """INSERT INTO approval_requests (request_type, target_id, details, requested_by, status)
           VALUES ('High Discount', 1, 'Customer Tariq Mahmood requested PKR 250,000 corporate discount on Civic RS', 2, 'Pending')"""
    )

    cur.execute(
        """INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
           VALUES (1, NULL, 'Service Billing', 45000, 'INV-2026-0001', 5)"""
    )

    conn.commit()
    conn.close()


def login_required(allowed_roles=None):
    def decorator(f):
        @wraps(f)
        def wrapped(*args, **kwargs):
            if "user_id" not in session:
                return jsonify({"error": "Unauthorized. Please log in."}), 401
            if allowed_roles and session.get("role") not in allowed_roles and session.get("role") != "Administrator":
                return jsonify({"error": f"Access Denied for role: {session.get('role')}"}), 403
            return f(*args, **kwargs)
        return wrapped
    return decorator


@app.route("/")
def index():
    return render_template("index.html")


@app.route("/api/login", methods=["POST"])
def login():
    data = request.json
    conn = get_db()
    user = conn.execute(
        "SELECT u.*, b.branch_name FROM users u LEFT JOIN branches b ON u.branch_id = b.branch_id WHERE username = ? AND password_hash = ?",
        (data.get("username"), hash_pw(data.get("password", ""))),
    ).fetchone()
    conn.close()

    if not user:
        return jsonify({"error": "Invalid username or password"}), 401

    session["user_id"] = user["user_id"]
    session["username"] = user["username"]
    session["full_name"] = user["full_name"]
    session["role"] = user["role"]
    session["branch_id"] = user["branch_id"]
    session["branch_name"] = user["branch_name"]
    return jsonify({"user": dict(session)})


@app.route("/api/logout", methods=["POST"])
def logout():
    session.clear()
    return jsonify({"status": "logged_out"})


@app.route("/api/session")
def get_session():
    if "user_id" in session:
        return jsonify({"user": dict(session)})
    return jsonify({"user": None})


@app.route("/api/dashboard")
@login_required()
def dashboard_data():
    role = session["role"]
    conn = get_db()

    if role in ("Administrator", "Finance Officer", "Inventory Manager"):
        vehicles = [dict(r) for r in conn.execute("SELECT * FROM vw_finance_margins").fetchall()]
    else:
        vehicles = [dict(r) for r in conn.execute("SELECT * FROM vw_consultant_vehicles").fetchall()]

    mis_summary = [dict(r) for r in conn.execute("SELECT * FROM vw_branch_mis_summary").fetchall()]
    inquiries = [
        dict(r)
        for r in conn.execute(
            """SELECT i.*, c.full_name AS customer_name, c.phone, b.branch_name 
               FROM inquiries i 
               JOIN customers c ON i.customer_id = c.customer_id 
               JOIN branches b ON i.branch_id = b.branch_id 
               ORDER BY i.inquiry_id DESC"""
        ).fetchall()
    ]
    bookings = [
        dict(r)
        for r in conn.execute(
            """SELECT bk.*, c.full_name AS customer_name, v.make || ' ' || v.model AS car_name, v.vin_chassis
               FROM bookings bk
               JOIN customers c ON bk.customer_id = c.customer_id
               JOIN vehicles v ON bk.vehicle_id = v.vehicle_id
               ORDER BY bk.booking_id DESC"""
        ).fetchall()
    ]
    parts = [dict(r) for r in conn.execute("SELECT * FROM parts_inventory").fetchall()]
    workshops = [
        dict(r)
        for r in conn.execute(
            "SELECT w.*, b.branch_name FROM workshops w JOIN branches b ON w.branch_id = b.branch_id"
        ).fetchall()
    ]
    service_jobs = [
        dict(r)
        for r in conn.execute(
            """SELECT sj.*, c.full_name AS customer_name, b.branch_name
               FROM service_jobs sj
               JOIN customers c ON sj.customer_id = c.customer_id
               JOIN workshops w ON sj.workshop_id = w.workshop_id
               JOIN branches b ON w.branch_id = b.branch_id
               ORDER BY sj.job_id DESC"""
        ).fetchall()
    ]
    approvals = [
        dict(r)
        for r in conn.execute(
            """SELECT ar.*, u.full_name AS requester_name
               FROM approval_requests ar
               JOIN users u ON ar.requested_by = u.user_id
               ORDER BY ar.request_id DESC"""
        ).fetchall()
    ]
    transactions = []
    if role in ("Administrator", "Finance Officer"):
        transactions = [
            dict(r)
            for r in conn.execute(
                "SELECT * FROM financial_transactions ORDER BY tx_id DESC LIMIT 25"
            ).fetchall()
        ]

    audit_logs = []
    if role == "Administrator":
        audit_logs = [
            dict(r) for r in conn.execute("SELECT * FROM audit_logs ORDER BY log_id DESC LIMIT 30").fetchall()
        ]

    conn.close()
    return jsonify({
        "mis_summary": mis_summary,
        "vehicles": vehicles,
        "inquiries": inquiries,
        "bookings": bookings,
        "parts": parts,
        "workshops": workshops,
        "service_jobs": service_jobs,
        "approvals": approvals,
        "transactions": transactions,
        "audit_logs": audit_logs,
    })


@app.route("/api/inquiries", methods=["POST"])
@login_required(["Sales Consultant", "Administrator"])
def create_inquiry():
    data = request.json
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE;")
        cur = conn.cursor()

        cust = cur.execute("SELECT customer_id FROM customers WHERE cnic = ?", (data["cnic"],)).fetchone()
        if cust:
            customer_id = cust["customer_id"]
        else:
            cur.execute(
                "INSERT INTO customers (full_name, cnic, phone, email) VALUES (?, ?, ?, ?)",
                (data["full_name"], data["cnic"], data["phone"], data.get("email", "")),
            )
            customer_id = cur.lastrowid

        consultant = cur.execute(
            "SELECT consultant_id FROM sales_consultants WHERE status = 'Available' LIMIT 1"
        ).fetchone()
        consultant_id = consultant["consultant_id"] if consultant else 1

        cur.execute(
            """INSERT INTO inquiries (customer_id, branch_id, consultant_id, inquiry_type, interested_model, priority, status)
               VALUES (?, ?, ?, ?, ?, ?, 'New')""",
            (
                customer_id,
                int(data["branch_id"]),
                consultant_id,
                data["inquiry_type"],
                data["interested_model"],
                data["priority"],
            ),
        )
        inq_id = cur.lastrowid
        cur.execute(
            "INSERT INTO audit_logs (user_id, action, table_affected, record_id, details) VALUES (?, 'CREATE_INQUIRY', 'inquiries', ?, ?)",
            (session["user_id"], inq_id, f"Lead created for {data['full_name']} ({data['priority']})"),
        )
        conn.commit()
        return jsonify({"message": "Inquiry submitted & consultant dynamically assigned!", "inquiry_id": inq_id})
    except Exception as e:
        conn.rollback()
        return jsonify({"error": str(e)}), 400
    finally:
        conn.close()


@app.route("/api/bookings", methods=["POST"])
@login_required(["Sales Consultant", "Administrator"])
def create_booking():
    data = request.json
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE;")
        cur = conn.cursor()

        discount = float(data.get("discount_amount", 0))
        status = "Pending Approval" if discount > 100000 else "Confirmed"

        cur.execute(
            """INSERT INTO bookings (customer_id, vehicle_id, consultant_id, branch_id, booking_amount, discount_amount, payment_mode, status)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
            (
                int(data["customer_id"]),
                int(data["vehicle_id"]),
                1,
                session.get("branch_id", 1),
                float(data["booking_amount"]),
                discount,
                data["payment_mode"],
                status,
            ),
        )
        booking_id = cur.lastrowid

        if discount > 100000:
            cur.execute(
                """INSERT INTO approval_requests (request_type, target_id, details, requested_by, status)
                   VALUES ('High Discount', ?, ?, ?, 'Pending')""",
                (booking_id, f"Discount of PKR {discount:,.0f} requested on Booking #{booking_id}", session["user_id"]),
            )

        inv_no = f"INV-2026-{uuid.uuid4().hex[:6].upper()}"
        cur.execute(
            """INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
               VALUES (?, ?, 'Booking Advance', ?, ?, ?)""",
            (session.get("branch_id", 1), booking_id, float(data["booking_amount"]), inv_no, session["user_id"]),
        )

        conn.commit()
        return jsonify({
            "message": f"Atomic Transaction Committed! Booking #{booking_id} created. Invoice: {inv_no}",
            "approval_required": discount > 100000,
        })
    except sqlite3.IntegrityError as e:
        conn.rollback()
        return jsonify({"error": f"Transaction Rolled Back (Concurrency/Rule Guard): {str(e)}"}), 409
    except Exception as e:
        conn.rollback()
        return jsonify({"error": f"Transaction Rolled Back: {str(e)}"}), 400
    finally:
        conn.close()


@app.route("/api/finance/transaction", methods=["POST"])
@login_required(["Finance Officer", "Administrator"])
def record_financial_tx():
    data = request.json
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE;")
        inv_no = f"INV-2026-{uuid.uuid4().hex[:6].upper()}"
        conn.execute(
            """INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by)
               VALUES (?, ?, ?, ?, ?, ?)""",
            (
                int(data["branch_id"]),
                data.get("reference_id") or None,
                data["tx_type"],
                float(data["amount"]),
                inv_no,
                session["user_id"],
            ),
        )
        conn.commit()
        return jsonify({"message": f"Transaction recorded & audit-logged! Invoice: {inv_no}"})
    except Exception as e:
        conn.rollback()
        return jsonify({"error": str(e)}), 400
    finally:
        conn.close()


@app.route("/api/workshop/jobs", methods=["POST"])
@login_required(["Workshop Manager", "Administrator"])
def create_service_job():
    data = request.json
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE;")
        cur = conn.cursor()
        ws = cur.execute("SELECT * FROM workshops WHERE branch_id = ?", (int(data["branch_id"]),)).fetchone()
        if ws["occupied_bays"] >= ws["total_bays"]:
            raise ValueError("All service bays in this branch are full! Re-route to another branch.")

        cur.execute(
            """INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status)
               VALUES (?, ?, ?, ?, ?, 'In-Progress')""",
            (ws["workshop_id"], int(data["customer_id"]), data["vehicle_reg_no"], data["job_type"], float(data["estimated_cost"])),
        )
        cur.execute("UPDATE workshops SET occupied_bays = occupied_bays + 1 WHERE workshop_id = ?", (ws["workshop_id"],))
        conn.commit()
        return jsonify({"message": "Service job assigned & bay allocated!"})
    except Exception as e:
        conn.rollback()
        return jsonify({"error": str(e)}), 400
    finally:
        conn.close()


@app.route("/api/approvals/<int:req_id>", methods=["POST"])
@login_required(["Administrator", "Finance Officer"])
def resolve_approval(req_id):
    decision = request.json.get("decision")
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE;")
        cur = conn.cursor()
        req = cur.execute("SELECT * FROM approval_requests WHERE request_id = ?", (req_id,)).fetchone()
        if not req:
            raise ValueError("Approval request not found")

        cur.execute(
            "UPDATE approval_requests SET status = ?, approved_by = ?, resolved_at = CURRENT_TIMESTAMP WHERE request_id = ?",
            (decision, session["user_id"], req_id),
        )
        if req["request_type"] == "High Discount":
            new_bk_status = "Confirmed" if decision == "Approved" else "Cancelled"
            cur.execute("UPDATE bookings SET status = ? WHERE booking_id = ?", (new_bk_status, req["target_id"]))

        cur.execute(
            "INSERT INTO audit_logs (user_id, action, table_affected, record_id, details) VALUES (?, ?, 'approval_requests', ?, ?)",
            (session["user_id"], f"APPROVAL_{decision.upper()}", req_id, f"Request #{req_id} marked {decision}"),
        )
        conn.commit()
        return jsonify({"message": f"Request #{req_id} {decision} and logged!"})
    except Exception as e:
        conn.rollback()
        return jsonify({"error": str(e)}), 400
    finally:
        conn.close()


@app.route("/api/inventory/issue_part", methods=["POST"])
@login_required(["Inventory Manager", "Workshop Manager", "Administrator"])
def issue_part():
    data = request.json
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE;")
        conn.execute(
            "UPDATE parts_inventory SET stock_qty = stock_qty - ? WHERE part_id = ?",
            (int(data["qty"]), int(data["part_id"])),
        )
        conn.commit()
        return jsonify({"message": "Part issued from inventory!"})
    except Exception as e:
        conn.rollback()
        return jsonify({"error": f"Trigger Blocked Operation: {str(e)}"}), 400
    finally:
        conn.close()


if __name__ == "__main__":
    init_db()
    app.run(debug=True, port=5000)
