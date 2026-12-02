# Frontend - Smart Car Showroom MIS

Flask + SQLite web app (no external JS libraries, charts are inline SVG).

## Run
```
cd 09_Frontend
pip install -r requirements.txt
python app.py            # http://127.0.0.1:5000
```
- First start builds `showroom_mis.db` from `../04_SQL`, `../06_Triggers`, `../07_Views`, `../08_Indexing` (about 5 s, includes the large data set).
- `SHOWROOM_SMALL=1 python app.py` loads the small sample data only. Delete `showroom_mis.db` to rebuild.
- Passwords are stored as salted PBKDF2 hashes; the SQL files only carry placeholders that `init_db()` replaces.

## Logins (password for all: `admin123`)
| Role | Username |
|---|---|
| Administrator | admin |
| Sales Consultant | sales1 (Islamabad), sales2 (Lahore), sales3 (Karachi) |
| Workshop Manager | workshop1 |
| Inventory Manager | inventory1 |
| Finance Officer | finance1 |

## What each role sees
| Role | Tabs |
|---|---|
| Administrator | all, including Audit Trail |
| Sales Consultant | MIS (sales/leads), Inquiries & Bookings, Vehicles (no cost/margin), Approvals (own) |
| Workshop Manager | MIS (workshop), Service Workshop, Parts, Approvals (own) |
| Inventory Manager | MIS (inventory), Vehicles with cost, Transfers, Parts, Approvals |
| Finance Officer | MIS (finance), Finance, Approvals |

Role limits are enforced on the server (`login_required` + role-specific queries), not just by hiding tabs.

## Features
- Inquiry, booking, transfer, service-job, parts and finance forms with server-side validation
- Lead pipeline with filters (status, priority, branch), hot leads first, forward-only status moves
- Booking -> approval -> payment -> delivery -> service flow, every step transactional (see `05_Transactions`)
- Live stock strip refreshed every 5 s; tables refresh every 15 s
- MIS dashboards with branch and month filters and branch -> model drill-down
- Passwords hashed, all output HTML-escaped, secret key generated per install

