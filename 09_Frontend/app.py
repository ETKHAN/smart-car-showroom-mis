"""
Smart Car Showroom MIS - Flask backend (SQLite)
Matches static/app.js and templates/index.html.

Run:  pip install flask
      python app.py            (first start builds showroom_mis.db from the SQL files)
Env:  SHOWROOM_SMALL=1   load only the small hand-written data set (fast start)
      SHOWROOM_RESET=1   delete and rebuild the database
      FLASK_DEBUG=1      enable the debugger (never in production)
"""
import hashlib
import hmac
import os
import re
import secrets
import sqlite3
from contextlib import contextmanager
from datetime import datetime
from functools import wraps

from flask import Flask, jsonify, render_template, request, session
from werkzeug.security import check_password_hash, generate_password_hash

BASE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(BASE)
DB_PATH = os.path.join(BASE, "showroom_mis.db")
SQL_DIR = os.path.join(ROOT, "04_SQL")
SQL_FILES = [
    os.path.join(SQL_DIR, "ddl.sql"),
    os.path.join(SQL_DIR, "dml.sql"),
    os.path.join(ROOT, "06_Triggers", "triggers.sql"),   # triggers AFTER the bulk load
    os.path.join(ROOT, "07_Views", "views.sql"),
    os.path.join(ROOT, "08_Indexing", "indexes.sql"),
]
PBKDF2 = "pbkdf2:sha256:260000"


def _secret_key():
    env = os.environ.get("SHOWROOM_SECRET")
    if env:
        return env
    path = os.path.join(BASE, ".secret_key")          # generated once per install, git-ignored
    if not os.path.exists(path):
        with open(path, "w") as f:
            f.write(secrets.token_hex(32))
    with open(path) as f:
        return f.read().strip()


app = Flask(__name__)
app.secret_key = _secret_key()
app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax")

ADMIN, SALES, WORKSHOP, INVENTORY, FINANCE = (
    "Administrator", "Sales Consultant", "Workshop Manager", "Inventory Manager", "Finance Officer")


# ---------------------------------------------------------------- database
def get_db():
    conn = sqlite3.connect(DB_PATH, timeout=15)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.execute("PRAGMA busy_timeout = 15000")
    return conn


@contextmanager
def transaction():
    """One logical unit of work: BEGIN IMMEDIATE ... COMMIT, ROLLBACK on any error."""
    conn = get_db()
    try:
        conn.execute("BEGIN IMMEDIATE")
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


@contextmanager
def reader():
    conn = get_db()
    try:
        yield conn
    finally:
        conn.close()


def rows(conn, sql, params=()):
    return [dict(r) for r in conn.execute(sql, params).fetchall()]


def init_db():
    if os.environ.get("SHOWROOM_RESET") == "1" and os.path.exists(DB_PATH):
        os.remove(DB_PATH)
    if os.path.exists(DB_PATH):
        try:
            c = sqlite3.connect(DB_PATH)
            # current schema = has the live-allocation view AND the lead response-time column
            ready = (c.execute("SELECT 1 FROM sqlite_master WHERE name='vw_vehicle_allocation'").fetchone() is not None
                     and any(r[1] == "first_contacted_at" for r in c.execute("PRAGMA table_info(inquiries)")))
            c.close()
        except sqlite3.DatabaseError:
            ready = False
        if ready:
            return
        backup = DB_PATH + ".old-" + datetime.now().strftime("%Y%m%d-%H%M%S")
        try:
            os.replace(DB_PATH, backup)       # outdated / empty / half-built DB: keep a backup, rebuild
            print("Outdated database found - saved as", os.path.basename(backup), "and rebuilding.")
        except PermissionError:
            raise SystemExit("showroom_mis.db is outdated but locked by another process. "
                             "Stop every running 'python app.py' (Ctrl+C), then start again.")
    print("First start: building database from SQL files ...")
    conn = sqlite3.connect(DB_PATH)
    try:
        for path in SQL_FILES:
            with open(path, encoding="utf-8") as f:
                script = f.read()
            if os.path.basename(path) == "dml.sql" and os.environ.get("SHOWROOM_SMALL") == "1":
                script = script.split("-- ============================== PART B")[0]
            conn.executescript(script)
        # replace the demo SHA-256 hashes by salted PBKDF2 hashes (per-user salt)
        for uid, in conn.execute("SELECT user_id FROM users").fetchall():
            conn.execute("UPDATE users SET password_hash=? WHERE user_id=?",
                         (generate_password_hash("admin123", method=PBKDF2), uid))
        conn.commit()
    except Exception:
        conn.close()
        os.remove(DB_PATH)
        raise
    conn.close()
    print("Database ready.")


# ---------------------------------------------------------------- helpers
class ApiError(Exception):
    def __init__(self, msg, code=400):
        super().__init__(msg)
        self.msg, self.code = msg, code


@app.errorhandler(ApiError)
def _api_error(e):
    return jsonify({"error": e.msg}), e.code


@app.errorhandler(sqlite3.IntegrityError)
def _integrity(e):
    msg = str(e)
    if "UNIQUE constraint failed: bookings.vehicle_id" in msg:
        msg = "BUSINESS RULE VIOLATION: Vehicle is already booked by another customer."
    elif "UNIQUE constraint failed: customers.cnic" in msg:
        msg = "A customer with this CNIC already exists."
    elif "constraint failed" in msg.lower():
        msg = "Invalid data: a database constraint rejected this request."
    return jsonify({"error": msg}), 409


@app.errorhandler(sqlite3.OperationalError)
def _operational(e):
    if "locked" in str(e).lower():
        return jsonify({"error": "Database busy - another transaction is in progress. Please retry."}), 503
    app.logger.exception(e)
    return jsonify({"error": "Database error."}), 500


@app.errorhandler(404)
def _404(e):
    if request.path.startswith("/api/"):
        return jsonify({"error": "Not found"}), 404
    return e


@app.errorhandler(Exception)
def _any(e):
    if hasattr(e, "code") and isinstance(e.code, int):   # werkzeug HTTPException
        return e
    app.logger.exception(e)
    return jsonify({"error": "Internal server error."}), 500


@app.before_request
def _csrf_guard():
    # JSON-only POSTs force a CORS pre-flight, which blocks cross-site form posts.
    if request.method == "POST" and request.path.startswith("/api/") and not request.is_json:
        return jsonify({"error": "Content-Type must be application/json"}), 415


def body():
    data = request.get_json(silent=True)
    return data if isinstance(data, dict) else {}


def need_int(d, key, label=None, minv=1):
    try:
        v = int(str(d.get(key)).strip())
    except (TypeError, ValueError):
        raise ApiError(f"{label or key} is required and must be a whole number.")
    if v < minv:
        raise ApiError(f"{label or key} must be at least {minv}.")
    return v


def need_num(d, key, label=None, minv=0.0, allow_equal=True):
    try:
        v = float(str(d.get(key)).strip())
    except (TypeError, ValueError):
        raise ApiError(f"{label or key} is required and must be a number.")
    if v != v or v in (float("inf"), float("-inf")):
        raise ApiError(f"{label or key} is not a valid number.")
    if v < minv or (not allow_equal and v == minv):
        raise ApiError(f"{label or key} must be {'at least' if allow_equal else 'greater than'} {minv:g}.")
    return v


def need_str(d, key, label=None, maxlen=200):
    v = str(d.get(key) or "").strip()
    if not v:
        raise ApiError(f"{label or key} is required.")
    if len(v) > maxlen:
        raise ApiError(f"{label or key} is too long (max {maxlen}).")
    return v


def need_choice(d, key, choices, label=None):
    v = str(d.get(key) or "").strip()
    if v not in choices:
        raise ApiError(f"{label or key} must be one of: {', '.join(choices)}.")
    return v


def opt_int(v):
    try:
        return int(v) if v not in (None, "") else None
    except (TypeError, ValueError):
        raise ApiError("Filter values must be numbers.")


DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def opt_date(v):
    if not v:
        return None
    if not DATE_RE.match(v):
        raise ApiError("Dates must be YYYY-MM-DD.")
    return v


def like(q):
    return "%" + q.replace("%", "").replace("_", "") + "%"


def require(*roles):
    """Login + role check. Administrator may use every endpoint."""
    def deco(fn):
        @wraps(fn)
        def wrapper(*a, **kw):
            if "user_id" not in session:
                return jsonify({"error": "Authentication required"}), 401
            if roles and session["role"] != ADMIN and session["role"] not in roles:
                return jsonify({"error": "Access denied: your role cannot perform this action."}), 403
            return fn(*a, **kw)
        return wrapper
    return deco


def audit(conn, action, table, record_id, details):
    conn.execute("INSERT INTO audit_logs (user_id, action, table_affected, record_id, details) VALUES (?,?,?,?,?)",
                 (session.get("user_id"), action, table, record_id, details))


def next_invoice(conn, prefix="INV"):
    n = conn.execute("SELECT COALESCE(MAX(tx_id),0)+1 FROM financial_transactions").fetchone()[0]
    year = datetime.now().year
    while True:
        inv = f"{prefix}-{year}-{n:06d}"
        if not conn.execute("SELECT 1 FROM financial_transactions WHERE invoice_number=?", (inv,)).fetchone():
            return inv
        n += 1


def add_tx(conn, branch_id, ref, tx_type, amount, prefix="INV"):
    inv = next_invoice(conn, prefix)
    cur = conn.execute(
        "INSERT INTO financial_transactions (branch_id, reference_id, tx_type, amount, invoice_number, recorded_by) "
        "VALUES (?,?,?,?,?,?)", (branch_id, ref, tx_type, round(amount, 2), inv, session["user_id"]))
    return cur.lastrowid, inv


def my_consultant(conn):
    r = conn.execute("SELECT consultant_id, discount_limit FROM sales_consultants WHERE user_id=?",
                     (session["user_id"],)).fetchone()
    return dict(r) if r else None


# ---------------------------------------------------------------- auth
def _is_legacy(h):
    return bool(re.fullmatch(r"[0-9a-f]{64}", h or ""))


def _user_payload(conn, uid):
    return dict(conn.execute(
        "SELECT u.user_id, u.username, u.full_name, u.role, u.branch_id, b.branch_name "
        "FROM users u LEFT JOIN branches b ON b.branch_id=u.branch_id WHERE u.user_id=?", (uid,)).fetchone())


@app.route("/")
def index():
    return render_template("index.html")


@app.route("/api/login", methods=["POST"])
def login():
    d = body()
    username, password = str(d.get("username") or "").strip(), str(d.get("password") or "")
    with reader() as conn:
        u = conn.execute("SELECT user_id, password_hash FROM users WHERE username=?", (username,)).fetchone()
    ok = False
    if u:
        stored = u["password_hash"]
        if _is_legacy(stored):                                   # old unsalted SHA-256 -> verify then upgrade
            ok = hmac.compare_digest(stored, hashlib.sha256(password.encode()).hexdigest())
            if ok:
                with transaction() as conn:
                    conn.execute("UPDATE users SET password_hash=? WHERE user_id=?",
                                 (generate_password_hash(password, method=PBKDF2), u["user_id"]))
        else:
            ok = check_password_hash(stored, password)
    if not ok:
        return jsonify({"error": "Invalid username or password."}), 401
    with reader() as conn:
        user = _user_payload(conn, u["user_id"])
    session.clear()
    session["user_id"], session["role"], session["branch_id"] = user["user_id"], user["role"], user["branch_id"]
    return jsonify({"user": user})


@app.route("/api/logout", methods=["POST"])
def logout():
    session.clear()
    return jsonify({"ok": True})


@app.route("/api/session")
def get_session():
    if "user_id" not in session:
        return jsonify({"user": None})
    with reader() as conn:
        return jsonify({"user": _user_payload(conn, session["user_id"])})


# ================================================================ NEW: lookups
@app.route("/api/branches")
@require()
def branches():
    with reader() as conn:
        return jsonify(rows(conn, "SELECT branch_id, branch_name, city FROM branches ORDER BY branch_id"))


@app.route("/api/customers")
@require(SALES, WORKSHOP, FINANCE)
def customers():
    q = (request.args.get("q") or "").strip()
    full = session["role"] in (ADMIN, SALES)          # others get the masked directory view
    with reader() as conn:
        if full:
            sql = "SELECT customer_id, full_name, phone FROM customers"
            cond, p = "", []
            if q:
                cond = " WHERE full_name LIKE ? OR phone LIKE ? OR cnic LIKE ?"
                p = [like(q)] * 3
        else:
            sql = "SELECT customer_id, full_name, phone_masked AS phone FROM vw_customer_masked"
            cond, p = "", []
            if q:
                cond = " WHERE full_name LIKE ?"
                p = [like(q)]
        return jsonify(rows(conn, sql + cond + " ORDER BY full_name LIMIT 25", p))


@app.route("/api/vehicles")
@require(SALES, INVENTORY, FINANCE)
def vehicles():
    status = request.args.get("status") or ""
    q = (request.args.get("q") or "").strip()
    branch = opt_int(request.args.get("branch_id"))
    if status and status not in ("Available", "Reserved", "Sold", "Delivered", "In-Transit"):
        raise ApiError("Unknown status filter.")
    where, p = [], []
    if status:
        where.append("v.status = ?"); p.append(status)
    if q:
        where.append("(v.vin_chassis LIKE ? OR v.make LIKE ? OR v.model LIKE ? OR v.variant LIKE ?)"); p += [like(q)] * 4
    if branch:
        where.append("v.branch_id = ?"); p.append(branch)
    cond = (" WHERE " + " AND ".join(where)) if where else ""
    with reader() as conn:
        if session["role"] == SALES:
            # security view: purchase cost and margin are not even selectable through it
            sql = ("SELECT cv.vehicle_id, cv.vin_chassis, cv.make, cv.model, cv.variant, cv.color, cv.condition_type, "
                   "cv.selling_price, cv.status, cv.arrival_date, cv.branch_name "
                   "FROM vw_consultant_vehicles cv JOIN vehicles v ON v.vehicle_id = cv.vehicle_id"
                   + cond + " ORDER BY cv.vehicle_id DESC LIMIT 200")
        else:
            sql = ("SELECT v.vehicle_id, v.vin_chassis, v.make, v.model, v.variant, v.color, v.condition_type, "
                   "v.purchase_cost, v.selling_price, (v.selling_price - v.purchase_cost) AS gross_margin, "
                   "ROUND((v.selling_price - v.purchase_cost) * 100.0 / v.selling_price, 2) AS margin_percent, "
                   "v.status, v.arrival_date, b.branch_name, v.branch_id "
                   "FROM vehicles v JOIN branches b ON b.branch_id = v.branch_id"
                   + cond + " ORDER BY v.vehicle_id DESC LIMIT 200")
        return jsonify(rows(conn, sql, p))


# ================================================================ NEW: live strip
@app.route("/api/live")
@require()
def live():
    role = session["role"]
    with reader() as conn:
        out = {"server_time": datetime.now().strftime("%H:%M:%S"),
               "allocation": rows(conn, "SELECT branch_name, available, reserved, in_transit, sold, delivered "
                                        "FROM vw_vehicle_allocation ORDER BY branch_id")}
        uid = session["user_id"]
        if role in (ADMIN, FINANCE):
            out["pending_approvals"] = conn.execute("SELECT COUNT(*) FROM approval_requests WHERE status='Pending'").fetchone()[0]
        elif role == INVENTORY:
            out["pending_approvals"] = conn.execute(
                "SELECT COUNT(*) FROM approval_requests WHERE status='Pending' AND "
                "(request_type='Inter-Branch Transfer' AND requested_by<>?)", (uid,)).fetchone()[0]
        else:
            out["pending_approvals"] = conn.execute(
                "SELECT COUNT(*) FROM approval_requests WHERE status='Pending' AND requested_by=?", (uid,)).fetchone()[0]
        out["open_stock_alerts"] = conn.execute("SELECT COUNT(*) FROM stock_alerts WHERE status='Open'").fetchone()[0]
        if role in (ADMIN, WORKSHOP):
            out["workshops"] = rows(conn, "SELECT branch_name, free_bays, total_bays FROM vw_workshop_load ORDER BY branch_id")
        return jsonify(out)


# ================================================================ NEW: MIS analytics (filters + drill-down)
MIS_SECTIONS = {
    ADMIN: None,   # everything
    SALES: {"sales", "funnel", "lead_response", "delivery"},
    WORKSHOP: {"workshop_load"},
    INVENTORY: {"ageing", "utilization", "allocation"},
    FINANCE: {"sales", "financial", "budget", "profit", "approval_report"},
}


def _rng(col, frm, to, p):
    s = ""
    if frm:
        s += f" AND {col} >= ?"; p.append(frm)
    if to:
        s += f" AND {col} < date(?, '+1 day')"; p.append(to)
    return s


@app.route("/api/mis")
@require()
def mis():
    branch = opt_int(request.args.get("branch_id"))
    frm, to = opt_date(request.args.get("from")), opt_date(request.args.get("to"))
    allowed = MIS_SECTIONS[session["role"]]
    want = lambda k: allowed is None or k in allowed
    out = {}
    with reader() as conn:
        if want("sales"):
            p = []
            sql = ("SELECT b.branch_name, v.make || ' ' || v.model AS model, COUNT(*) AS units, "
                   "SUM(v.selling_price - k.discount_amount) AS revenue "
                   "FROM bookings k JOIN vehicles v ON v.vehicle_id=k.vehicle_id "
                   "JOIN branches b ON b.branch_id=k.branch_id WHERE k.status='Completed'")
            if branch: sql += " AND k.branch_id=?"; p.append(branch)
            sql += _rng("k.booked_at", frm, to, p)
            out["sales"] = rows(conn, sql + " GROUP BY b.branch_id, v.make, v.model ORDER BY revenue DESC LIMIT 500", p)
        if want("funnel"):
            p = []
            sql = "SELECT status, COUNT(*) AS leads FROM inquiries WHERE 1=1"
            if branch: sql += " AND branch_id=?"; p.append(branch)
            sql += _rng("created_at", frm, to, p)
            out["funnel"] = rows(conn, sql + " GROUP BY status", p)
        if want("lead_response"):
            p = []
            sql = ("SELECT b.branch_name, i.priority, ROUND(AVG((julianday(i.first_contacted_at)-julianday(i.created_at))*1440),1) AS avg_minutes "
                   "FROM inquiries i JOIN branches b ON b.branch_id=i.branch_id WHERE i.first_contacted_at IS NOT NULL")
            if branch: sql += " AND i.branch_id=?"; p.append(branch)
            sql += _rng("i.created_at", frm, to, p)
            out["lead_response"] = rows(conn, sql + " GROUP BY b.branch_id, i.priority", p)
        if want("delivery"):
            p = []
            sql = ("SELECT b.branch_name, COUNT(*) AS deliveries, ROUND(AVG(julianday(k.delivered_at)-julianday(k.booked_at)),1) AS avg_days "
                   "FROM bookings k JOIN branches b ON b.branch_id=k.branch_id WHERE k.delivered_at IS NOT NULL")
            if branch: sql += " AND k.branch_id=?"; p.append(branch)
            sql += _rng("k.delivered_at", frm, to, p)
            out["delivery"] = rows(conn, sql + " GROUP BY b.branch_id", p)
        if want("ageing"):
            p = []
            sql = "SELECT branch_name, age_bucket, COUNT(*) AS vehicles FROM vw_stock_ageing"
            if branch: sql += " WHERE branch_name=(SELECT branch_name FROM branches WHERE branch_id=?)"; p.append(branch)
            out["ageing"] = rows(conn, sql + " GROUP BY branch_name, age_bucket", p)
        for key, view, cols in (("utilization", "vw_inventory_utilization", "branch_name, utilization_pct"),
                                ("allocation", "vw_vehicle_allocation", "branch_name, available, reserved, in_transit, sold, delivered"),
                                ("budget", "vw_branch_budget_tracking", "branch_name, monthly_budget, spent_this_month"),
                                ("workshop_load", "vw_workshop_load", "branch_name, utilization_pct")):
            if want(key):
                p, sql = [], f"SELECT {cols} FROM {view}"
                if branch: sql += " WHERE branch_id=?"; p.append(branch)
                out[key] = rows(conn, sql + " ORDER BY branch_id", p)
        if want("financial"):
            p = []
            sql = "SELECT strftime('%Y-%m', tx_timestamp) AS month, tx_type, SUM(amount) AS total FROM financial_transactions WHERE 1=1"
            if branch: sql += " AND branch_id=?"; p.append(branch)
            sql += _rng("tx_timestamp", frm, to, p)
            out["financial"] = rows(conn, sql + " GROUP BY month, tx_type ORDER BY month", p)
        if want("profit"):
            p = []
            sql = ("SELECT b.branch_name, SUM(v.selling_price - k.discount_amount - v.purchase_cost) AS gross_profit "
                   "FROM bookings k JOIN vehicles v ON v.vehicle_id=k.vehicle_id JOIN branches b ON b.branch_id=k.branch_id "
                   "WHERE k.status='Completed'")
            if branch: sql += " AND k.branch_id=?"; p.append(branch)
            sql += _rng("k.booked_at", frm, to, p)
            out["profit"] = rows(conn, sql + " GROUP BY b.branch_id", p)
        if want("approval_report"):
            p = []
            sql = ("SELECT request_type, COUNT(*) AS total_requests, "
                   "SUM(status='Pending') AS pending, SUM(status='Approved') AS approved, SUM(status='Rejected') AS rejected, "
                   "ROUND(AVG(CASE WHEN resolved_at IS NOT NULL THEN (julianday(resolved_at)-julianday(created_at))*24 END),1) AS avg_hours_to_decide "
                   "FROM approval_requests WHERE 1=1")
            sql += _rng("created_at", frm, to, p)
            out["approval_report"] = rows(conn, sql + " GROUP BY request_type", p)
    return jsonify(out)


# ================================================================ dashboard (REPLACES the old route)
@app.route("/api/dashboard")
@require()
def dashboard():
    role, uid, a = session["role"], session["user_id"], request.args
    inq_status, inq_prio = a.get("inq_status") or "", a.get("inq_priority") or ""
    inq_branch, parts_branch = opt_int(a.get("inq_branch")), opt_int(a.get("parts_branch"))
    parts_q = (a.get("parts_q") or "").strip()
    d = {}
    with reader() as conn:
        # ---- branch summary: revenue / budget only for roles allowed to see money
        money = role in (ADMIN, FINANCE)
        cols = ("branch_id, branch_name, city, monthly_budget, total_vehicles, available_vehicles, sold_vehicles, "
                "reserved_vehicles, total_revenue") if money else \
               "branch_id, branch_name, city, total_vehicles, available_vehicles, sold_vehicles, reserved_vehicles"
        d["mis_summary"] = rows(conn, f"SELECT {cols} FROM vw_branch_mis_summary ORDER BY branch_id")

        # ---- inquiries (consultants: only their own leads, phone masked via view)
        d["inquiries"] = []
        if role in (ADMIN, SALES):
            where, p = [], []
            if role == SALES:
                c = my_consultant(conn)
                where.append("i.consultant_id = ?"); p.append(c["consultant_id"] if c else -1)
            if inq_status: where.append("i.status = ?"); p.append(inq_status)
            if inq_prio: where.append("i.priority = ?"); p.append(inq_prio)
            if inq_branch: where.append("i.branch_id = ?"); p.append(inq_branch)
            phone = ("substr(c.phone,1,4)||'-***'||substr(c.phone,-4)" if role == SALES else "c.phone")
            sql = (f"SELECT i.inquiry_id, i.consultant_id, c.full_name AS customer_name, {phone} AS phone, b.branch_name, "
                   "i.inquiry_type, i.interested_model, i.priority, i.status, i.created_at "
                   "FROM inquiries i JOIN customers c ON c.customer_id=i.customer_id JOIN branches b ON b.branch_id=i.branch_id")
            if where: sql += " WHERE " + " AND ".join(where)
            sql += (" ORDER BY CASE i.status WHEN 'Delivered' THEN 1 WHEN 'Lost' THEN 1 ELSE 0 END, "
                    "CASE i.priority WHEN 'Hot Lead' THEN 0 WHEN 'High' THEN 1 ELSE 2 END, i.inquiry_id DESC LIMIT 200")
            d["inquiries"] = rows(conn, sql, p)

        # ---- bookings (+ balance due)
        d["bookings"] = []
        if role in (ADMIN, SALES, FINANCE):
            where, p = [], []
            if role == SALES:
                c = my_consultant(conn)
                where.append("k.consultant_id = ?"); p.append(c["consultant_id"] if c else -1)
            sql = ("SELECT k.booking_id, c.full_name AS customer_name, v.make||' '||v.model AS car_name, v.vin_chassis, "
                   "k.booking_amount, k.discount_amount, k.payment_mode, k.status, k.delivered_at, k.booked_at, "
                   "CASE WHEN k.status IN ('Pending Approval','Confirmed') "
                   "THEN MAX(v.selling_price - k.discount_amount - k.booking_amount, 0) ELSE 0 END AS balance_due "
                   "FROM bookings k JOIN customers c ON c.customer_id=k.customer_id JOIN vehicles v ON v.vehicle_id=k.vehicle_id")
            if where: sql += " WHERE " + " AND ".join(where)
            sql += (" ORDER BY CASE k.status WHEN 'Pending Approval' THEN 0 WHEN 'Confirmed' THEN 1 WHEN 'Completed' THEN 2 ELSE 3 END, "
                    "k.booking_id DESC LIMIT 200")
            d["bookings"] = rows(conn, sql, p)

        # ---- parts (cost price never sent), alerts
        d["parts"], d["stock_alerts"] = [], []
        if role in (ADMIN, INVENTORY, WORKSHOP):
            where, p = [], []
            if parts_branch: where.append("p.branch_id = ?"); p.append(parts_branch)
            if parts_q: where.append("(p.part_name LIKE ? OR p.part_code LIKE ?)"); p += [like(parts_q)] * 2
            sql = ("SELECT p.part_id, p.part_code, p.part_name, p.category, p.retail_price, p.stock_qty, p.min_threshold, "
                   "b.branch_name, (p.stock_qty <= p.min_threshold) AS is_low, "
                   "(SELECT COALESCE(SUM(CASE m.movement_type WHEN 'Issue' THEN m.qty WHEN 'Consume' THEN -m.qty END),0) "
                   "   FROM stock_movements m WHERE m.item_type='Part' AND m.item_id=p.part_id) AS outstanding_issued "
                   "FROM parts_inventory p JOIN branches b ON b.branch_id=p.branch_id")
            if where: sql += " WHERE " + " AND ".join(where)
            sql += " ORDER BY is_low DESC, (p.stock_qty - p.min_threshold), p.part_id LIMIT 200"
            d["parts"] = rows(conn, sql, p)
            d["stock_alerts"] = rows(conn,
                "SELECT s.alert_id, p.part_code, p.part_name, b.branch_name, s.stock_qty, s.min_threshold, s.created_at "
                "FROM stock_alerts s JOIN parts_inventory p ON p.part_id=s.part_id JOIN branches b ON b.branch_id=s.branch_id "
                "WHERE s.status='Open' ORDER BY s.alert_id DESC LIMIT 50")

        # ---- workshop
        d["workshops"], d["service_jobs"], d["overdue_jobs"] = [], [], 0
        if role in (ADMIN, WORKSHOP):
            d["workshops"] = rows(conn, "SELECT workshop_id, branch_id, branch_name, total_bays, occupied_bays, free_bays, "
                                        "utilization_pct, queued_jobs, escalated_jobs FROM vw_workshop_load ORDER BY branch_id")
            d["service_jobs"] = rows(conn,
                "SELECT sj.job_id, b.branch_name, c.full_name AS customer_name, sj.vehicle_reg_no, sj.job_type, "
                "sj.estimated_cost, sj.status, sj.created_at, "
                "ROUND((julianday(COALESCE(sj.completed_at,'now'))-julianday(sj.created_at))*24,1) AS hours_open "
                "FROM service_jobs sj JOIN workshops w ON w.workshop_id=sj.workshop_id JOIN branches b ON b.branch_id=w.branch_id "
                "JOIN customers c ON c.customer_id=sj.customer_id "
                "ORDER BY CASE sj.status WHEN 'Escalated' THEN 0 WHEN 'In-Progress' THEN 1 WHEN 'Queued' THEN 2 ELSE 3 END, "
                "sj.job_id DESC LIMIT 100")
            d["overdue_jobs"] = conn.execute("SELECT COUNT(*) FROM vw_overdue_jobs").fetchone()[0]

        # ---- transfers
        d["transfers"] = []
        if role in (ADMIN, INVENTORY):
            d["transfers"] = rows(conn,
                "SELECT t.transfer_id, v.make||' '||v.model AS car_name, v.vin_chassis, fb.branch_name AS from_branch, "
                "tb.branch_name AS to_branch, t.status, t.requested_at "
                "FROM inter_branch_transfers t JOIN vehicles v ON v.vehicle_id=t.vehicle_id "
                "JOIN branches fb ON fb.branch_id=t.from_branch_id JOIN branches tb ON tb.branch_id=t.to_branch_id "
                "ORDER BY CASE t.status WHEN 'Pending Approval' THEN 0 WHEN 'Approved' THEN 1 WHEN 'In-Transit' THEN 2 ELSE 3 END, "
                "t.transfer_id DESC LIMIT 100")

        # ---- approvals (visibility by role)
        where, p = "", []
        if role == INVENTORY:
            where, p = "WHERE ar.request_type='Inter-Branch Transfer' OR ar.requested_by=?", [uid]
        elif role in (SALES, WORKSHOP):
            where, p = "WHERE ar.requested_by=?", [uid]
        d["approvals"] = rows(conn,
            "SELECT ar.request_id, ar.request_type, ar.target_id, ar.details, ar.status, ar.requested_by, ar.created_at, "
            "ar.resolved_at, ru.full_name AS requester_name, au.full_name AS approver_name "
            "FROM approval_requests ar JOIN users ru ON ru.user_id=ar.requested_by "
            f"LEFT JOIN users au ON au.user_id=ar.approved_by {where} "
            "ORDER BY (ar.status='Pending') DESC, ar.request_id DESC LIMIT 200", p)

        # ---- finance ledger / audit
        d["transactions"], d["audit_logs"] = [], []
        if role in (ADMIN, FINANCE):
            d["transactions"] = rows(conn, "SELECT tx_id, branch_id, tx_type, amount, invoice_number, tx_timestamp "
                                           "FROM financial_transactions ORDER BY tx_id DESC LIMIT 50")
        if role == ADMIN:
            d["audit_logs"] = rows(conn, "SELECT log_id, user_id, action, table_affected, record_id, details, logged_at "
                                         "FROM audit_logs ORDER BY log_id DESC LIMIT 100")
    return jsonify(d)


# ================================================================ inquiries
INQ_TYPES = ("Test Drive", "Purchase", "Trade-In", "Service Appointment")
PRIORITIES = ("Normal", "High", "Hot Lead")


@app.route("/api/inquiries", methods=["POST"])
@require(SALES)
def create_inquiry():
    d = body()
    name = need_str(d, "full_name", "Customer name", 100)
    cnic = need_str(d, "cnic", "CNIC", 15)
    phone = need_str(d, "phone", "Phone", 20)
    if not re.fullmatch(r"\d{5}-\d{7}-\d", cnic):
        raise ApiError("CNIC must look like 35202-1234567-1.")
    if not re.fullmatch(r"[0-9+\-\s]{10,20}", phone):
        raise ApiError("Phone number is not valid (e.g. 0300-1234567).")
    branch_id = need_int(d, "branch_id", "Branch")
    itype = need_choice(d, "inquiry_type", INQ_TYPES, "Inquiry type")
    model = need_str(d, "interested_model", "Interested model", 100)
    prio = need_choice(d, "priority", PRIORITIES, "Priority")
    with transaction() as conn:
        if not conn.execute("SELECT 1 FROM branches WHERE branch_id=?", (branch_id,)).fetchone():
            raise ApiError("Unknown branch.")
        c = conn.execute("SELECT customer_id FROM customers WHERE cnic=?", (cnic,)).fetchone()
        cid = c[0] if c else conn.execute("INSERT INTO customers (full_name, cnic, phone) VALUES (?,?,?)",
                                          (name, cnic, phone)).lastrowid
        # consultant_id left NULL -> trigger trg_auto_assign_consultant picks the best Available consultant of the branch
        iid = conn.execute("INSERT INTO inquiries (customer_id, branch_id, inquiry_type, interested_model, priority) "
                           "VALUES (?,?,?,?,?)", (cid, branch_id, itype, model, prio)).lastrowid
        cons = conn.execute("SELECT consultant_id FROM inquiries WHERE inquiry_id=?", (iid,)).fetchone()[0]
        if cons is None:       # nobody Available: fall back to the least-loaded consultant of that branch
            r = conn.execute(
                "SELECT sc.consultant_id FROM sales_consultants sc JOIN users u ON u.user_id=sc.user_id "
                "WHERE u.branch_id=? ORDER BY (SELECT COUNT(*) FROM inquiries i WHERE i.consultant_id=sc.consultant_id "
                "AND i.status NOT IN ('Delivered','Lost')), sc.consultant_id LIMIT 1", (branch_id,)).fetchone()
            if r:
                cons = r[0]
                conn.execute("UPDATE inquiries SET consultant_id=? WHERE inquiry_id=?", (cons, iid))
        who = conn.execute("SELECT u.full_name FROM sales_consultants sc JOIN users u ON u.user_id=sc.user_id "
                           "WHERE sc.consultant_id=?", (cons,)).fetchone() if cons else None
        audit(conn, "INQUIRY_CREATED", "inquiries", iid, f"{itype} / {model} / {prio} for customer {cid}")
    return jsonify({"message": f"Inquiry #{iid} created" + (f" and assigned to {who[0]}." if who else " (no consultant at this branch)."),
                    "inquiry_id": iid})


@app.route("/api/inquiries/<int:iid>/status", methods=["POST"])
@require(SALES)
def inquiry_status(iid):
    new = need_choice(body(), "status", ("Contacted", "Test Drive", "Negotiation", "Lost"), "Status")
    with transaction() as conn:
        r = conn.execute("SELECT consultant_id, status FROM inquiries WHERE inquiry_id=?", (iid,)).fetchone()
        if not r:
            raise ApiError("Inquiry not found.", 404)
        if session["role"] == SALES:
            c = my_consultant(conn)
            if not c or r["consultant_id"] != c["consultant_id"]:
                raise ApiError("This lead is assigned to another consultant.", 403)
        conn.execute("UPDATE inquiries SET status=? WHERE inquiry_id=?", (new, iid))   # triggers validate the flow
        audit(conn, "INQUIRY_STATUS", "inquiries", iid, f"{r['status']} -> {new}")
    return jsonify({"message": f"Lead #{iid}: {r['status']} \u2192 {new}"})


# ================================================================ bookings
PAY_MODES = ("Full Cash", "Bank Leasing", "Installments")


@app.route("/api/bookings", methods=["POST"])
@require(SALES)
def create_booking():
    d = body()
    cust = need_int(d, "customer_id", "Customer")
    veh = need_int(d, "vehicle_id", "Vehicle")
    advance = need_num(d, "booking_amount", "Booking advance", 0, allow_equal=False)
    discount = need_num(d, "discount_amount", "Discount", 0)
    mode = need_choice(d, "payment_mode", PAY_MODES, "Payment mode")
    with transaction() as conn:                       # BEGIN IMMEDIATE = write lock: serialises racing bookings
        if not conn.execute("SELECT 1 FROM customers WHERE customer_id=?", (cust,)).fetchone():
            raise ApiError("Customer not found.")
        v = conn.execute("SELECT vehicle_id, branch_id, selling_price, status, make, model FROM vehicles WHERE vehicle_id=?",
                         (veh,)).fetchone()
        if not v:
            raise ApiError("Vehicle not found.")
        net = v["selling_price"] - discount
        if discount >= v["selling_price"]:
            raise ApiError("Discount must be less than the selling price.")
        if advance >= net:
            raise ApiError(f"Advance must be less than the net price (PKR {net:,.0f}); the balance is collected at sale.")
        if session["role"] == SALES:
            cons = my_consultant(conn)
            if not cons:
                raise ApiError("Your account has no consultant profile.", 403)
            if session["branch_id"] != v["branch_id"]:
                raise ApiError("This vehicle belongs to another branch.")
        else:     # administrator books on behalf of a consultant of the vehicle's branch
            r = conn.execute("SELECT sc.consultant_id, sc.discount_limit FROM sales_consultants sc JOIN users u ON u.user_id=sc.user_id "
                             "WHERE u.branch_id=? ORDER BY (sc.status='Available') DESC, sc.consultant_id LIMIT 1",
                             (v["branch_id"],)).fetchone()
            if not r:
                raise ApiError("No sales consultant exists at the vehicle's branch.")
            cons = dict(r)
        status = "Pending Approval" if discount > cons["discount_limit"] else "Confirmed"
        inq = conn.execute("SELECT inquiry_id FROM inquiries WHERE customer_id=? AND branch_id=? "
                           "AND status IN ('New','Contacted','Test Drive','Negotiation') "
                           "ORDER BY (inquiry_type='Purchase') DESC, inquiry_id DESC LIMIT 1",
                           (cust, v["branch_id"])).fetchone()
        # triggers: double-booking guard, vehicle->Reserved, consultant->Busy, lead->Booked, audit
        bid = conn.execute(
            "INSERT INTO bookings (inquiry_id, customer_id, vehicle_id, consultant_id, branch_id, booking_amount, "
            "discount_amount, payment_mode, status) VALUES (?,?,?,?,?,?,?,?,?)",
            (inq[0] if inq else None, cust, veh, cons["consultant_id"], v["branch_id"], advance, discount, mode, status)).lastrowid
        _, inv = add_tx(conn, v["branch_id"], bid, "Booking Advance", advance)
        if status == "Pending Approval":
            conn.execute("INSERT INTO approval_requests (request_type, target_id, details, requested_by) VALUES (?,?,?,?)",
                         ("High Discount", bid, f"Discount PKR {discount:,.0f} requested on Booking #{bid} "
                          f"({v['make']} {v['model']}); consultant limit PKR {cons['discount_limit']:,.0f}", session["user_id"]))
    msg = f"Booking #{bid} confirmed, {v['make']} {v['model']} reserved. Advance invoice {inv}."
    if status == "Pending Approval":
        msg = f"Booking #{bid} created but discount exceeds your limit \u2013 sent for approval. Advance invoice {inv}."
    return jsonify({"message": msg, "booking_id": bid, "invoice_number": inv, "approval_required": status == "Pending Approval"})


def _booking(conn, bid):
    b = conn.execute("SELECT k.*, v.selling_price FROM bookings k JOIN vehicles v ON v.vehicle_id=k.vehicle_id "
                     "WHERE k.booking_id=?", (bid,)).fetchone()
    if not b:
        raise ApiError("Booking not found.", 404)
    return b


def _own_booking_check(conn, b):
    if session["role"] == SALES:
        c = my_consultant(conn)
        if not c or c["consultant_id"] != b["consultant_id"]:
            raise ApiError("This booking belongs to another consultant.", 403)


@app.route("/api/bookings/<int:bid>/cancel", methods=["POST"])
@require(SALES)
def cancel_booking(bid):
    with transaction() as conn:
        b = _booking(conn, bid)
        _own_booking_check(conn, b)
        if b["status"] not in ("Pending Approval", "Confirmed"):
            raise ApiError(f"A {b['status']} booking cannot be cancelled.")
        conn.execute("UPDATE bookings SET status='Cancelled' WHERE booking_id=?", (bid,))   # trigger releases vehicle + consultant
        audit(conn, "BOOKING_CANCEL_BY_USER", "bookings", bid, "Cancelled by user; vehicle released")
    return jsonify({"message": f"Booking #{bid} cancelled and the vehicle is available again."})


@app.route("/api/bookings/<int:bid>/deliver", methods=["POST"])
@require(SALES)
def deliver_booking(bid):
    with transaction() as conn:
        b = _booking(conn, bid)
        _own_booking_check(conn, b)
        if b["status"] != "Completed":
            raise ApiError("Only a fully paid (Completed) booking can be delivered.")
        if b["delivered_at"]:
            raise ApiError("This booking was already delivered.")
        conn.execute("UPDATE bookings SET delivered_at=CURRENT_TIMESTAMP WHERE booking_id=?", (bid,))
        audit(conn, "VEHICLE_DELIVERED_BY_USER", "bookings", bid, "Delivery recorded")
    return jsonify({"message": f"Booking #{bid}: vehicle delivered to customer."})


@app.route("/api/bookings/<int:bid>/sale", methods=["POST"])
@require(FINANCE)
def collect_balance(bid):
    with transaction() as conn:
        b = _booking(conn, bid)
        if b["status"] != "Confirmed":
            raise ApiError("Balance can only be collected on a Confirmed booking (a Pending Approval one needs approval first).")
        balance = b["selling_price"] - b["discount_amount"] - b["booking_amount"]
        if balance <= 0:
            raise ApiError("Nothing left to collect on this booking.")
        # trigger chain: vehicle Sold, booking Completed, consultant Completed + sales count, audit
        txid, inv = add_tx(conn, b["branch_id"], bid, "Vehicle Sale", balance)
    return jsonify({"message": f"Balance PKR {balance:,.0f} collected \u2013 invoice {inv}. Vehicle marked Sold.", "invoice_number": inv})


@app.route("/api/bookings/<int:bid>/refund_request", methods=["POST"])
@require(SALES, FINANCE)
def refund_request(bid):
    reason = str(body().get("reason") or "").strip()[:300] or "No reason given"
    with transaction() as conn:
        b = _booking(conn, bid)
        _own_booking_check(conn, b)
        if b["status"] not in ("Pending Approval", "Confirmed"):
            raise ApiError("Only a Confirmed / Pending booking can be refunded.")
        if conn.execute("SELECT 1 FROM approval_requests WHERE request_type='Booking Refund' AND target_id=? "
                        "AND status IN ('Pending','Approved')", (bid,)).fetchone():
            raise ApiError("A refund request already exists for this booking.")
        rid = conn.execute("INSERT INTO approval_requests (request_type, target_id, details, requested_by) VALUES (?,?,?,?)",
                           ("Booking Refund", bid, f"Refund advance PKR {b['booking_amount']:,.0f} on Booking #{bid}: {reason}",
                            session["user_id"])).lastrowid
    return jsonify({"message": f"Refund request #{rid} submitted for approval."})


# ================================================================ approvals
@app.route("/api/approvals", methods=["POST"])
@require(FINANCE, INVENTORY)
def create_approval():
    d = body()
    rtype = need_choice(d, "request_type", ("Large Procurement",), "Request type")
    details = need_str(d, "details", "Details", 300)
    with transaction() as conn:
        rid = conn.execute("INSERT INTO approval_requests (request_type, target_id, details, requested_by) VALUES (?,?,?,?)",
                           (rtype, session["branch_id"] or 0, details, session["user_id"])).lastrowid
    return jsonify({"message": f"{rtype} request #{rid} submitted. After approval, post the Procurement with reference ID {rid}.",
                    "request_id": rid})


@app.route("/api/approvals/<int:rid>", methods=["POST"])
@require(FINANCE, INVENTORY)
def resolve_approval(rid):
    decision = need_choice(body(), "decision", ("Approved", "Rejected"), "Decision")
    with transaction() as conn:
        r = conn.execute("SELECT status, request_type FROM approval_requests WHERE request_id=?", (rid,)).fetchone()
        if not r:
            raise ApiError("Request not found.", 404)
        if r["status"] != "Pending":
            raise ApiError(f"Request #{rid} was already {r['status']}.")
        # triggers: authorisation (role / not own request), execution after approval, history stamp
        conn.execute("UPDATE approval_requests SET status=?, approved_by=? WHERE request_id=?",
                     (decision, session["user_id"], rid))
        audit(conn, f"APPROVAL_{decision.upper()}", "approval_requests", rid, f"{r['request_type']} {decision}")
    return jsonify({"message": f"Request #{rid} {decision.lower()}."})


# ================================================================ finance
FIN_TYPES = ("Vehicle Sale", "Service Billing", "Procurement", "Expense", "Trade-In")


@app.route("/api/finance/transaction", methods=["POST"])
@require(FINANCE)
def finance_tx():
    d = body()
    branch = need_int(d, "branch_id", "Branch")
    ttype = need_choice(d, "tx_type", FIN_TYPES, "Transaction type")
    amount = need_num(d, "amount", "Amount", 0, allow_equal=False)
    ref = opt_int(d.get("reference_id"))
    with transaction() as conn:
        if not conn.execute("SELECT 1 FROM branches WHERE branch_id=?", (branch,)).fetchone():
            raise ApiError("Unknown branch.")
        prefix = {"Procurement": "PO", "Expense": "EXP", "Trade-In": "TI"}.get(ttype, "INV")
        txid, inv = add_tx(conn, branch, ref, ttype, amount, prefix)
    return jsonify({"message": f"{ttype} of PKR {amount:,.0f} recorded \u2013 invoice {inv}.", "invoice_number": inv, "tx_id": txid})


# ================================================================ inventory: parts
def _part_qty(d):
    return need_int(d, "qty", "Quantity", 1)


def _part(conn, pid):
    p = conn.execute("SELECT * FROM parts_inventory WHERE part_id=?", (pid,)).fetchone()
    if not p:
        raise ApiError("Part not found.", 404)
    return p


@app.route("/api/inventory/issue_part", methods=["POST"])
@require(INVENTORY, WORKSHOP)
def issue_part():
    d = body(); pid, qty = need_int(d, "part_id", "Part"), _part_qty(d)
    with transaction() as conn:
        p = _part(conn, pid)
        conn.execute("UPDATE parts_inventory SET stock_qty = stock_qty - ? WHERE part_id=?", (qty, pid))  # trigger blocks < 0
        left = conn.execute("SELECT stock_qty FROM parts_inventory WHERE part_id=?", (pid,)).fetchone()[0]
    low = " (LOW STOCK alert raised)" if left <= p["min_threshold"] else ""
    return jsonify({"message": f"Issued {qty} \u00d7 {p['part_name']}. Stock now {left}.{low}"})


@app.route("/api/inventory/receive_part", methods=["POST"])
@require(INVENTORY)
def receive_part():
    d = body(); pid, qty = need_int(d, "part_id", "Part"), _part_qty(d)
    with transaction() as conn:
        p = _part(conn, pid)
        conn.execute("UPDATE parts_inventory SET stock_qty = stock_qty + ? WHERE part_id=?", (qty, pid))
        left = conn.execute("SELECT stock_qty FROM parts_inventory WHERE part_id=?", (pid,)).fetchone()[0]
    return jsonify({"message": f"Received {qty} \u00d7 {p['part_name']}. Stock now {left}."})


@app.route("/api/inventory/consume_part", methods=["POST"])
@require(INVENTORY, WORKSHOP)
def consume_part():
    d = body(); pid, qty = need_int(d, "part_id", "Part"), _part_qty(d)
    with transaction() as conn:
        p = _part(conn, pid)
        out = conn.execute("SELECT COALESCE(SUM(CASE movement_type WHEN 'Issue' THEN qty WHEN 'Consume' THEN -qty END),0) "
                           "FROM stock_movements WHERE item_type='Part' AND item_id=?", (pid,)).fetchone()[0]
        if qty > out:
            raise ApiError(f"Only {out} unit(s) are issued and not yet consumed.")
        conn.execute("INSERT INTO stock_movements (item_type, item_id, branch_id, movement_type, qty, reference) "
                     "VALUES ('Part', ?, ?, 'Consume', ?, ?)", (pid, p["branch_id"], qty, f"{p['part_code']} consumed by user {session['user_id']}"))
        audit(conn, "PART_CONSUMED", "parts_inventory", pid, f"{qty} \u00d7 {p['part_code']}")
    return jsonify({"message": f"Marked {qty} \u00d7 {p['part_name']} as consumed ({out - qty} still outstanding)."})


# ================================================================ inventory: inter-branch transfers
@app.route("/api/transfers", methods=["POST"])
@require(INVENTORY)
def create_transfer():
    d = body(); veh, to_b = need_int(d, "vehicle_id", "Vehicle"), need_int(d, "to_branch_id", "Destination branch")
    with transaction() as conn:
        v = conn.execute("SELECT branch_id, make, model FROM vehicles WHERE vehicle_id=?", (veh,)).fetchone()
        if not v:
            raise ApiError("Vehicle not found.", 404)
        if not conn.execute("SELECT 1 FROM branches WHERE branch_id=?", (to_b,)).fetchone():
            raise ApiError("Unknown destination branch.")
        if v["branch_id"] == to_b:
            raise ApiError("Vehicle is already at that branch.")
        # triggers: validates vehicle + opens a Pending approval request automatically
        tid = conn.execute("INSERT INTO inter_branch_transfers (vehicle_id, from_branch_id, to_branch_id, requested_by) VALUES (?,?,?,?)",
                           (veh, v["branch_id"], to_b, session["user_id"])).lastrowid
    return jsonify({"message": f"Transfer #{tid} of {v['make']} {v['model']} requested \u2013 waiting for approval.", "transfer_id": tid})


@app.route("/api/transfers/<int:tid>/advance", methods=["POST"])
@require(INVENTORY)
def advance_transfer(tid):
    new = need_choice(body(), "status", ("In-Transit", "Completed", "Cancelled"), "Status")
    with transaction() as conn:
        t = conn.execute("SELECT status FROM inter_branch_transfers WHERE transfer_id=?", (tid,)).fetchone()
        if not t:
            raise ApiError("Transfer not found.", 404)
        conn.execute("UPDATE inter_branch_transfers SET status=? WHERE transfer_id=?", (new, tid))   # triggers move the vehicle
        audit(conn, f"TRANSFER_{new.upper().replace('-', '_')}", "inter_branch_transfers", tid, f"{t['status']} -> {new}")
    return jsonify({"message": f"Transfer #{tid}: {t['status']} \u2192 {new}."})


# ================================================================ workshop
JOB_TYPES = ("Routine Service", "Warranty Repair", "Urgent Repair")


@app.route("/api/workshop/jobs", methods=["POST"])
@require(WORKSHOP)
def create_job():
    d = body()
    branch = need_int(d, "branch_id", "Branch")
    cust = need_int(d, "customer_id", "Customer")
    reg = need_str(d, "vehicle_reg_no", "Registration no", 30)
    jtype = need_choice(d, "job_type", JOB_TYPES, "Job type")
    cost = need_num(d, "estimated_cost", "Estimated cost", 0)
    route = bool(d.get("auto_route"))
    with transaction() as conn:
        if not conn.execute("SELECT 1 FROM customers WHERE customer_id=?", (cust,)).fetchone():
            raise ApiError("Customer not found.")
        w = conn.execute("SELECT workshop_id, branch_id, total_bays, occupied_bays FROM workshops WHERE branch_id=?", (branch,)).fetchone()
        if not w:
            raise ApiError("No workshop exists at that branch.")
        note = ""
        if w["occupied_bays"] >= w["total_bays"] and route:        # load balancing across branches
            alt = conn.execute("SELECT workshop_id, branch_id, total_bays, occupied_bays FROM workshops "
                               "WHERE occupied_bays < total_bays ORDER BY (total_bays - occupied_bays) DESC LIMIT 1").fetchone()
            if alt:
                w, note = alt, " (re-routed: original workshop was full)"
        has_bay = w["occupied_bays"] < w["total_bays"]
        status = "In-Progress" if has_bay else "Queued"
        jid = conn.execute("INSERT INTO service_jobs (workshop_id, customer_id, vehicle_reg_no, job_type, estimated_cost, status) "
                           "VALUES (?,?,?,?,?,?)", (w["workshop_id"], cust, reg, jtype, cost, status)).lastrowid
        if has_bay:
            conn.execute("UPDATE workshops SET occupied_bays = occupied_bays + 1 WHERE workshop_id=?", (w["workshop_id"],))
        final = conn.execute("SELECT status FROM service_jobs WHERE job_id=?", (jid,)).fetchone()[0]   # urgent -> Escalated by trigger
        audit(conn, "JOB_CREATED", "service_jobs", jid, f"{jtype} {reg} -> workshop {w['workshop_id']} as {final}")
    if final == "Queued":
        msg = f"Job #{jid} queued \u2013 all bays are occupied. It starts when a bay frees up."
    else:
        msg = f"Job #{jid} started in a bay ({final}){note}."
    return jsonify({"message": msg, "job_id": jid, "status": final})


def _job(conn, jid):
    j = conn.execute("SELECT sj.*, w.branch_id FROM service_jobs sj JOIN workshops w ON w.workshop_id=sj.workshop_id "
                     "WHERE sj.job_id=?", (jid,)).fetchone()
    if not j:
        raise ApiError("Job not found.", 404)
    return j


@app.route("/api/workshop/jobs/<int:jid>/start", methods=["POST"])
@require(WORKSHOP)
def start_job(jid):
    with transaction() as conn:
        j = _job(conn, jid)
        if j["status"] != "Queued":
            raise ApiError("Only a queued job can be started.")
        conn.execute("UPDATE service_jobs SET status='In-Progress' WHERE job_id=?", (jid,))   # trigger needs a free bay, occupies it
        audit(conn, "JOB_STARTED", "service_jobs", jid, "Queued -> In-Progress")
    return jsonify({"message": f"Job #{jid} started."})


@app.route("/api/workshop/jobs/<int:jid>/complete", methods=["POST"])
@require(WORKSHOP)
def complete_job(jid):
    with transaction() as conn:
        j = _job(conn, jid)
        if j["status"] not in ("In-Progress", "Escalated"):
            raise ApiError("Only a job that is in a bay can be completed.")
        conn.execute("UPDATE service_jobs SET status='Completed' WHERE job_id=?", (jid,))     # trigger frees the bay
        inv = None
        if j["estimated_cost"] > 0:
            _, inv = add_tx(conn, j["branch_id"], jid, "Service Billing", j["estimated_cost"])
    return jsonify({"message": f"Job #{jid} completed, bay released." + (f" Service invoice {inv}." if inv else "")})


@app.route("/api/workshop/jobs/<int:jid>/escalate", methods=["POST"])
@require(WORKSHOP)
def escalate_job(jid):
    with transaction() as conn:
        j = _job(conn, jid)
        if j["status"] != "In-Progress":
            raise ApiError("Only an In-Progress job can be escalated.")
        conn.execute("UPDATE service_jobs SET status='Escalated' WHERE job_id=?", (jid,))
        audit(conn, "JOB_ESCALATED_BY_USER", "service_jobs", jid, "Manually escalated")
    return jsonify({"message": f"Job #{jid} escalated."})


@app.route("/api/workshop/escalate_overdue", methods=["POST"])
@require(WORKSHOP)
def escalate_overdue():
    with transaction() as conn:
        ids = [r[0] for r in conn.execute("SELECT job_id FROM vw_overdue_jobs WHERE status='In-Progress'").fetchall()]
        for jid in ids:
            conn.execute("UPDATE service_jobs SET status='Escalated' WHERE job_id=?", (jid,))
        if ids:
            audit(conn, "JOBS_ESCALATED_OVERDUE", "service_jobs", None, f"{len(ids)} overdue job(s) escalated")
    return jsonify({"message": f"{len(ids)} overdue job(s) escalated." if ids else "No overdue In-Progress jobs to escalate."})


if __name__ == "__main__":
    init_db()
    app.run(host="127.0.0.1", port=5000, debug=os.environ.get("FLASK_DEBUG") == "1")