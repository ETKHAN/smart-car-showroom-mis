"""
Concurrent double-booking test (Deliverable 5).
N threads, each with its OWN SQLite connection, try to book the SAME chassis
at the same instant. Exactly one must COMMIT; all others must be rejected
(business-rule trigger / unique index) and ROLLBACK, leaving a single Reserved
vehicle and a single booking.

Run from the project root:   python 05_Transactions/concurrent_booking_test.py
Uses a throw-away database; your real showroom_mis.db is not touched.
"""
import os, sqlite3, tempfile, threading, time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
THREADS, ROUNDS = 10, 3

def build_db(path):
    c = sqlite3.connect(path)
    c.execute("PRAGMA foreign_keys = ON")
    for f in ("04_SQL/ddl.sql", "06_Triggers/triggers.sql"):
        c.executescript(open(os.path.join(ROOT, f), encoding="utf-8").read())
    c.executescript("""
        INSERT INTO branches (branch_name, city, address) VALUES ('Test Branch','Islamabad','x');
        INSERT INTO users (username,password_hash,full_name,role,branch_id) VALUES ('s','h','Seller','Sales Consultant',1);
        INSERT INTO sales_consultants (user_id,specialization) VALUES (1,'New Cars');
        INSERT INTO vehicles (vin_chassis,make,model,variant,color,purchase_cost,selling_price,branch_id)
        VALUES ('VIN-RACE-1','Honda','Civic','RS','Black',8000000,9000000,1),
               ('VIN-RACE-2','Honda','Civic','RS','White',8000000,9000000,1),
               ('VIN-RACE-3','Honda','Civic','RS','Grey', 8000000,9000000,1);
    """ + "".join(f"INSERT INTO customers (full_name,cnic,phone) VALUES ('Cust{i}','CNIC-{i}','0300-000{i:04d}');" for i in range(1, THREADS + 1)))
    c.commit(); c.close()

def attempt(path, cust, vehicle, barrier, results):
    conn = sqlite3.connect(path, timeout=15, isolation_level=None)
    conn.execute("PRAGMA foreign_keys = ON")
    barrier.wait()                                    # release all threads together
    try:
        conn.execute("BEGIN IMMEDIATE")               # take the write lock first
        conn.execute("""INSERT INTO bookings (customer_id,vehicle_id,consultant_id,branch_id,booking_amount,payment_mode)
                        VALUES (?,?,1,1,500000,'Full Cash')""", (cust, vehicle))
        time.sleep(0.05)                              # widen the race window
        conn.execute("COMMIT")
        results.append((cust, "COMMITTED", ""))
    except sqlite3.Error as e:
        try: conn.execute("ROLLBACK")
        except sqlite3.Error: pass
        results.append((cust, "ROLLED BACK", str(e)))
    finally:
        conn.close()

def main():
    ok = True
    for rnd in range(1, ROUNDS + 1):
        path = os.path.join(tempfile.mkdtemp(), "race.db")
        build_db(path)
        vehicle = rnd                                 # a fresh chassis each round
        barrier, results = threading.Barrier(THREADS), []
        ts = [threading.Thread(target=attempt, args=(path, i, vehicle, barrier, results)) for i in range(1, THREADS + 1)]
        t0 = time.time()
        [t.start() for t in ts]; [t.join() for t in ts]
        c = sqlite3.connect(path)
        bookings = c.execute("SELECT COUNT(*) FROM bookings WHERE vehicle_id=?", (vehicle,)).fetchone()[0]
        status = c.execute("SELECT status FROM vehicles WHERE vehicle_id=?", (vehicle,)).fetchone()[0]
        winners = [r for r in results if r[1] == "COMMITTED"]
        print(f"\nRound {rnd}: {THREADS} customers race for VIN-RACE-{vehicle}  ({time.time()-t0:.2f}s)")
        for r in sorted(results):
            print(f"  customer {r[0]:2d}: {r[1]:11s} {r[2][:75]}")
        print(f"  => committed={len(winners)}  bookings in DB={bookings}  vehicle status={status}")
        ok &= (len(winners) == 1 and bookings == 1 and status == "Reserved")
    print("\nRESULT:", "PASS - exactly one booking per chassis, no double booking" if ok else "FAIL")

if __name__ == "__main__":
    main()
