"use strict";
/* AutoNexus MIS front end: role-based navigation, SVG dashboards (no external libraries), live polling. */

let user = null, branches = [];
let currentTab = "mis", lastMisLoad = 0;
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const money = n => "PKR " + Number(n || 0).toLocaleString();
const compact = n => { n = Number(n || 0); const a = Math.abs(n);
    return a >= 1e9 ? (n / 1e9).toFixed(1) + "B" : a >= 1e6 ? (n / 1e6).toFixed(1) + "M" : a >= 1e3 ? (n / 1e3).toFixed(1) + "K" : String(Math.round(n * 10) / 10); };
const shortName = s => String(s).replace(/ (Flagship|Gulberg|Clifton).*$/, "");
const COLORS = ["#3b82f6", "#10b981", "#f59e0b", "#ef4444", "#a855f7", "#14b8a6"];

const TABS = {
    mis: ["MIS Analytics", "MIS analytics & dashboards"], sales: ["Inquiries & Bookings", "Inquiries & bookings"],
    inventory: ["Vehicles & Parts", "Vehicle & parts inventory"], workshop: ["Service Workshop", "Service workshop"],
    finance: ["Finance", "Finance"], approvals: ["Approvals", "Approval workflow"], audit: ["Audit Trail", "Audit trail"],
};
const ROLE_TABS = {
    "Administrator": ["mis", "sales", "inventory", "workshop", "finance", "approvals", "audit"],
    "Sales Consultant": ["mis", "sales", "inventory", "approvals"],
    "Workshop Manager": ["mis", "workshop", "inventory", "approvals"],
    "Inventory Manager": ["mis", "inventory", "approvals"],
    "Finance Officer": ["mis", "finance", "approvals"],
};
const NEXT_LEAD = {
    "New": ["Contacted", "Test Drive", "Negotiation", "Lost"], "Contacted": ["Test Drive", "Negotiation", "Lost"],
    "Test Drive": ["Negotiation", "Lost"], "Negotiation": ["Lost"], "Booked": [], "Delivered": [], "Lost": [],
};

// ------------------------------------------------------------------ helpers
async function api(url, method = "GET", body = null) {
    const opts = { method, headers: { "Content-Type": "application/json" } };
    if (body) opts.body = JSON.stringify(body);
    const res = await fetch(url, opts);
    let data = {};
    try { data = await res.json(); } catch (e) { /* non-JSON */ }
    if (res.status === 401 && user) { location.reload(); }
    if (!res.ok) throw new Error(data.error || "Operation failed");
    return data;
}
let toastTimer;
function toast(msg, isError = false) {
    const el = $("toast-banner");
    el.textContent = msg; el.className = `toast ${isError ? "toast-err" : "toast-ok"}`;
    clearTimeout(toastTimer); toastTimer = setTimeout(() => el.classList.add("hidden"), 7000);
}
const badge = (txt, cls) => `<span class="badge badge-${cls}">${esc(txt)}</span>`;
const statusBadge = s => badge(s, ({ Available: "green", Completed: "green", Approved: "green", Delivered: "green", Confirmed: "green",
    Reserved: "yellow", Pending: "yellow", "Pending Approval": "yellow", Queued: "yellow", "In-Progress": "blue", "In-Transit": "blue",
    Escalated: "red", Cancelled: "red", Rejected: "red", Lost: "red", Sold: "blue" })[s] || "grey");
const btn = (label, act, id, extra = "", cls = "") => `<button class="btn-sm ${cls}" data-act="${act}" data-id="${esc(id)}" ${extra}>${esc(label)}</button>`;
const setRows = (id, html, cols) => { const el = $(id); if (el) el.innerHTML = html || `<tr><td colspan="${cols}" class="empty">No records</td></tr>`; };

// ------------------------------------------------------------------ SVG charts
function chartFrame(w, h, m) { return { w, h, m, pw: w - m.l - m.r, ph: h - m.t - m.b }; }
function yAxis(f, max, fmt) {
    let s = "";
    for (let i = 0; i <= 4; i++) {
        const v = max * i / 4, y = f.m.t + f.ph - f.ph * i / 4;
        s += `<line class="gridline" x1="${f.m.l}" x2="${f.w - f.m.r}" y1="${y}" y2="${y}"/><text x="${f.m.l - 6}" y="${y + 4}" text-anchor="end">${fmt(v)}</text>`;
    }
    return s;
}
function legend(series) {
    return series.length > 1 ? `<div class="legend">${series.map((s, i) => `<span><i style="background:${s.color || COLORS[i % COLORS.length]}"></i>${esc(s.name)}</span>`).join("")}</div>` : "";
}
function barChart(el, { labels, series, fmt = compact, onClick }) {
    if (!labels.length) { el.innerHTML = `<div class="empty">No data for these filters</div>`; return; }
    const f = chartFrame(560, 250, { l: 52, r: 10, t: 12, b: 38 });
    const max = Math.max(1, ...series.flatMap(s => s.values.map(Number)));
    const gw = f.pw / labels.length, bw = Math.min(46, gw * 0.72 / series.length);
    let bars = "", xl = "";
    labels.forEach((lab, i) => {
        series.forEach((s, j) => {
            const v = Number(s.values[i] || 0), bh = f.ph * v / max;
            const x = f.m.l + gw * i + (gw - bw * series.length) / 2 + bw * j, y = f.m.t + f.ph - bh;
            bars += `<rect class="bar" data-i="${i}" x="${x}" y="${y}" width="${bw - 2}" height="${Math.max(bh, 0.5)}" rx="2" fill="${s.color || COLORS[j % COLORS.length]}"><title>${esc(lab)} - ${esc(s.name)}: ${v.toLocaleString()}</title></rect>`;
        });
        xl += `<text x="${f.m.l + gw * i + gw / 2}" y="${f.h - 16}" text-anchor="middle">${esc(String(lab).slice(0, 14))}</text>`;
    });
    el.innerHTML = `<svg viewBox="0 0 ${f.w} ${f.h}" role="img">${yAxis(f, max, fmt)}${bars}${xl}</svg>${legend(series)}`;
    el.classList.toggle("clickable", !!onClick);
    if (onClick) el.querySelectorAll("rect.bar").forEach(r => r.onclick = () => onClick(Number(r.dataset.i)));
}
function lineChart(el, { labels, series, fmt = compact }) {
    if (!labels.length) { el.innerHTML = `<div class="empty">No data for these filters</div>`; return; }
    const f = chartFrame(560, 250, { l: 52, r: 14, t: 12, b: 38 });
    const max = Math.max(1, ...series.flatMap(s => s.values.map(Number)));
    const step = labels.length > 1 ? f.pw / (labels.length - 1) : 0;
    let paths = "";
    series.forEach((s, j) => {
        const col = s.color || COLORS[j % COLORS.length];
        const pts = s.values.map((v, i) => [f.m.l + step * i, f.m.t + f.ph - f.ph * Number(v) / max]);
        paths += `<polyline fill="none" stroke="${col}" stroke-width="2" points="${pts.map(p => p.join(",")).join(" ")}"/>` +
            pts.map((p, i) => `<circle cx="${p[0]}" cy="${p[1]}" r="3" fill="${col}"><title>${esc(labels[i])} - ${esc(s.name)}: ${Number(s.values[i]).toLocaleString()}</title></circle>`).join("");
    });
    const every = Math.ceil(labels.length / 8);
    const xl = labels.map((l, i) => i % every ? "" : `<text x="${f.m.l + step * i}" y="${f.h - 16}" text-anchor="middle">${esc(l)}</text>`).join("");
    el.innerHTML = `<svg viewBox="0 0 ${f.w} ${f.h}" role="img">${yAxis(f, max, fmt)}${paths}${xl}</svg>${legend(series)}`;
}
const groupSum = (rows, key, val) => { const m = new Map(); rows.forEach(r => m.set(r[key], (m.get(r[key]) || 0) + Number(r[val] || 0))); return m; };

// ------------------------------------------------------------------ MIS dashboard
function misQuery() {
    const p = new URLSearchParams();
    if ($("mis-branch").value) p.set("branch_id", $("mis-branch").value);
    if ($("mis-from").value) p.set("from", $("mis-from").value);
    if ($("mis-to").value) p.set("to", $("mis-to").value);
    return p.toString();
}
async function loadMis() {
    lastMisLoad = Date.now();
    let d;
    try { d = await api("/api/mis?" + misQuery()); } catch (e) { return toast(e.message, true); }
    const grid = $("mis-grid"), cards = [], draw = [];
    const branchSel = $("mis-branch").value;
    const add = (title, fn, extra = "") => { const id = "ch" + cards.length; cards.push(`<div class="card chart-card"><h3>${title}</h3><div class="chart" id="${id}"></div>${extra}</div>`); draw.push(() => fn($(id))); };
    const branchName = id => (branches.find(b => String(b.branch_id) === String(id)) || {}).branch_name || "";

    if (d.sales) {
        const drill = !!branchSel;
        const key = drill ? "model" : "branch_name";
        const rev = groupSum(d.sales, key, "revenue"), units = groupSum(d.sales, key, "units");
        const labels = [...rev.keys()];
        add(drill ? `Revenue by model - ${esc(shortName(branchName(branchSel)))} <button class="btn-sm" data-act="mis_back">Back to all branches</button>` : "Revenue by branch (drill-down)",
            el => barChart(el, { labels: labels.map(shortName), series: [{ name: "Revenue (PKR)", values: labels.map(l => rev.get(l)) }],
                onClick: drill ? null : i => { const b = branches.find(x => x.branch_name === labels[i]); if (b) { $("mis-branch").value = b.branch_id; loadMis(); } } }),
            `<div class="muted">Units sold: ${labels.map(l => `${esc(shortName(l))} ${units.get(l)}`).join(" | ") || "none"}</div>`);
    }
    if (d.funnel) {
        const order = ["New", "Contacted", "Test Drive", "Negotiation", "Booked", "Delivered", "Lost"];
        const m = new Map(d.funnel.map(r => [r.status, r.leads]));
        add("Lead funnel", el => barChart(el, { labels: order, series: [{ name: "Leads", values: order.map(o => m.get(o) || 0) }] }));
    }
    if (d.lead_response) {
        const bs = [...new Set(d.lead_response.map(r => r.branch_name))], pr = ["Hot Lead", "High", "Normal"];
        add("Lead response time (avg minutes to first contact)", el => barChart(el, { labels: bs.map(shortName),
            series: pr.map(p => ({ name: p, values: bs.map(b => (d.lead_response.find(r => r.branch_name === b && r.priority === p) || {}).avg_minutes || 0) })) }));
    }
    if (d.delivery) {
        add("Delivery time (avg days booking to delivery)", el => barChart(el, { labels: d.delivery.map(r => shortName(r.branch_name)),
            series: [{ name: "Days", values: d.delivery.map(r => r.avg_days), color: COLORS[4] }] }),
            `<div class="muted">Deliveries: ${d.delivery.map(r => `${esc(shortName(r.branch_name))} ${r.deliveries}`).join(" | ") || "none"}</div>`);
    }
    if (d.ageing) {
        const bk = ["0-30", "31-60", "61-90", "90+"], bs = [...new Set(d.ageing.map(r => r.branch_name))];
        add("Stock ageing (unsold vehicles by days in stock)", el => barChart(el, { labels: bk,
            series: bs.map(b => ({ name: shortName(b), values: bk.map(k => (d.ageing.find(r => r.branch_name === b && r.age_bucket === k) || {}).vehicles || 0) })) }));
    }
    if (d.utilization) {
        add("Inventory utilisation % (non-available vehicles)", el => barChart(el, { labels: d.utilization.map(r => shortName(r.branch_name)),
            series: [{ name: "Utilisation %", values: d.utilization.map(r => r.utilization_pct), color: COLORS[1] }], fmt: v => v.toFixed(0) + "%" }));
    }
    if (d.allocation) {
        const st = ["available", "reserved", "in_transit", "sold", "delivered"];
        add("Vehicle allocation vs sold / delivered", el => barChart(el, { labels: d.allocation.map(r => shortName(r.branch_name)),
            series: st.map((s, i) => ({ name: s.replace("_", "-"), values: d.allocation.map(r => r[s]), color: COLORS[i] })) }));
    }
    if (d.financial) {
        const months = [...new Set(d.financial.map(r => r.month))].sort();
        const sumM = (m, types) => d.financial.filter(r => r.month === m && types.includes(r.tx_type)).reduce((a, r) => a + r.total, 0);
        add("Revenue by month (sales, advances, service billing)", el => lineChart(el, { labels: months, series: [
            { name: "Revenue", values: months.map(m => sumM(m, ["Vehicle Sale", "Booking Advance", "Service Billing"])) }] }));
        add("Expenses, procurement and refunds by month", el => lineChart(el, { labels: months, series: [
            { name: "Expenses", values: months.map(m => sumM(m, ["Expense"])), color: COLORS[2] },
            { name: "Procurement", values: months.map(m => sumM(m, ["Procurement"])), color: COLORS[3] },
            { name: "Refunds", values: months.map(m => sumM(m, ["Refund"])), color: COLORS[4] }] }));
        const byType = groupSum(d.financial, "tx_type", "total"), types = [...byType.keys()];
        add("Totals by transaction category", el => barChart(el, { labels: types, series: [{ name: "Total (PKR)", values: types.map(t => byType.get(t)) }] }));
    }
    if (d.budget) {
        add("Branch budget vs spend this month", el => barChart(el, { labels: d.budget.map(r => shortName(r.branch_name)),
            series: [{ name: "Monthly budget", values: d.budget.map(r => r.monthly_budget) }, { name: "Spent (expense + procurement)", values: d.budget.map(r => r.spent_this_month), color: COLORS[3] }] }));
    }
    if (d.profit) {
        add("Gross profit by branch", el => barChart(el, { labels: d.profit.map(r => shortName(r.branch_name)),
            series: [{ name: "Gross profit (PKR)", values: d.profit.map(r => r.gross_profit), color: COLORS[1] }] }));
    }
    if (d.workshop_load) {
        add("Workshop bay utilisation %", el => barChart(el, { labels: d.workshop_load.map(r => shortName(r.branch_name)),
            series: [{ name: "Utilisation %", values: d.workshop_load.map(r => r.utilization_pct), color: COLORS[2] }], fmt: v => v.toFixed(0) + "%" }));
    }
    if (d.approval_report) {
        cards.push(`<div class="card chart-card"><h3>Approval workflow report</h3><div class="table-wrap"><table><thead><tr><th>Type</th><th>Total</th><th>Pending</th><th>Approved</th><th>Rejected</th><th>Avg h to decide</th></tr></thead><tbody>${
            d.approval_report.map(r => `<tr><td>${esc(r.request_type)}</td><td>${r.total_requests}</td><td>${r.pending}</td><td>${r.approved}</td><td>${r.rejected}</td><td>${r.avg_hours_to_decide ?? "-"}</td></tr>`).join("")}</tbody></table></div></div>`);
    }
    grid.innerHTML = cards.join("");
    draw.forEach(fn => fn());
}

// ------------------------------------------------------------------ live polling
async function loadLive() {
    if (!user) return;
    let d;
    try { d = await api("/api/live"); } catch (e) { return; }
    $("live-time").textContent = d.server_time;
    let html = d.allocation.map(a => `<div class="live-cell"><b>${esc(shortName(a.branch_name))} stock</b><div class="nums">
        <span class="g">${a.available} available</span><span class="y">${a.reserved} reserved</span><span class="b">${a.in_transit} in transit</span><span>${a.sold} sold</span></div></div>`).join("");
    html += `<div class="live-cell"><b>Alerts</b><div class="nums"><span class="y">${d.pending_approvals} pending approvals</span><span class="g">${d.open_stock_alerts} low-stock alerts</span></div></div>`;
    if (d.workshops) html += `<div class="live-cell"><b>Workshop bays free</b><div class="nums">${d.workshops.map(w => `<span>${esc(shortName(w.branch_name))} ${w.free_bays}/${w.total_bays}</span>`).join("")}</div></div>`;
    $("live-strip").innerHTML = html;
    setNavBadge("approvals", d.pending_approvals, false);
    if (["Administrator", "Inventory Manager", "Workshop Manager"].includes(user.role)) setNavBadge("inventory", d.open_stock_alerts, true);
}
function setNavBadge(tab, n, warn) {
    const b = document.querySelector(`[data-tab="${tab}"] .nav-badge`);
    if (b) { b.textContent = n; b.classList.toggle("hidden", !n); b.classList.toggle("warn", !!warn); }
}

// ------------------------------------------------------------------ data refresh + rendering
function dashQuery() {
    const p = new URLSearchParams(), put = (k, id) => { const el = $(id); if (el && el.value) p.set(k, el.value); };
    put("inq_status", "f-inq-status"); put("inq_priority", "f-inq-priority"); put("inq_branch", "f-inq-branch");
    put("parts_q", "f-parts-q"); put("parts_branch", "f-parts-branch");
    return p.toString();
}
async function refresh() {
    try {
        const d = await api("/api/dashboard?" + dashQuery());
        renderKpis(d); renderInquiries(d.inquiries); renderBookings(d.bookings); renderParts(d.parts);
        renderWorkshop(d); renderTransfers(d); renderFinance(d); renderApprovals(d.approvals);
        $("audit-table-body") && setRows("audit-table-body", d.audit_logs.map(l => `<tr><td>#${l.log_id}</td><td><code>${esc(l.action)}</code></td><td>${esc(l.table_affected)}</td><td>${l.record_id ?? "-"}</td><td>${esc(l.details)}</td><td>${esc(l.logged_at)}</td></tr>`).join(""), 6);
        await loadVehicles();
        if (currentTab === "mis" && Date.now() - lastMisLoad > 60000) loadMis();
    } catch (e) { toast(e.message, true); }
}
function renderKpis(d) {
    const s = d.mis_summary, sum = k => s.reduce((a, r) => a + Number(r[k] || 0), 0);
    const cards = [["Available vehicles", sum("available_vehicles")], ["Reserved", sum("reserved_vehicles")], ["Sold / delivered", sum("sold_vehicles")],
        ["Pending approvals", d.approvals.filter(a => a.status === "Pending").length]];
    if (s[0] && "total_revenue" in s[0]) cards.unshift(["Network revenue", "PKR " + compact(sum("total_revenue"))]);
    $("kpi-cards").innerHTML = cards.map(c => `<div class="kpi-card"><div class="label">${esc(c[0])}</div><div class="val">${esc(typeof c[1] === "number" ? c[1].toLocaleString() : c[1])}</div></div>`).join("");
    const fin = s[0] && "total_revenue" in s[0];
    $("mis-thead").innerHTML = `<tr><th>Branch</th><th>City</th>${fin ? "<th>Monthly budget</th>" : ""}<th>Vehicles</th><th>Available</th><th>Reserved</th><th>Sold</th>${fin ? "<th>Revenue</th>" : ""}</tr>`;
    $("mis-table-body").innerHTML = s.map(b => `<tr><td><strong>${esc(b.branch_name)}</strong></td><td>${esc(b.city)}</td>${fin ? `<td>${Number(b.monthly_budget).toLocaleString()}</td>` : ""}<td>${b.total_vehicles}</td><td>${badge(b.available_vehicles, "green")}</td><td>${b.reserved_vehicles}</td><td>${b.sold_vehicles}</td>${fin ? `<td><strong>${money(b.total_revenue)}</strong></td>` : ""}</tr>`).join("");
}
function renderInquiries(list) {
    const canMove = ["Sales Consultant", "Administrator"].includes(user.role);
    setRows("inquiries-table-body", list.map(i => {
        const opts = NEXT_LEAD[i.status] || [];
        const mv = canMove && opts.length ? `<span class="row-actions"><select id="ls-${i.inquiry_id}">${opts.map(o => `<option>${esc(o)}</option>`).join("")}</select>${btn("Apply", "lead_status", i.inquiry_id)}</span>` : "";
        return `<tr><td>#${i.inquiry_id}</td><td>${esc(i.customer_name)} <span class="muted">${esc(i.phone || i.phone_masked || "")}</span></td><td>${esc(shortName(i.branch_name || ""))}</td><td>${esc(i.inquiry_type)}</td><td>${esc(i.interested_model)}</td>
            <td>${badge(i.priority, i.priority === "Hot Lead" ? "red" : i.priority === "High" ? "yellow" : "grey")}</td><td>${statusBadge(i.status)}</td><td>${mv}</td></tr>`;
    }).join(""), 8);
}
function renderBookings(list) {
    setRows("bookings-table-body", list.map(b => {
        let a = "";
        if (["Pending Approval", "Confirmed"].includes(b.status)) a += btn("Cancel", "cancel_booking", b.booking_id, "", "btn-danger") + btn("Refund request", "refund_booking", b.booking_id);
        if (b.status === "Completed" && !b.delivered_at) a += btn("Deliver", "deliver_booking", b.booking_id, "", "btn-ok");
        if (b.delivered_at) a = `<span class="muted">Delivered ${esc(String(b.delivered_at).slice(0, 10))}</span>`;
        return `<tr><td>#${b.booking_id}</td><td>${esc(b.customer_name)}</td><td>${esc(b.car_name)} <code>${esc(b.vin_chassis)}</code></td><td>${money(b.booking_amount)}</td><td>${money(b.discount_amount)}</td><td>${esc(b.payment_mode)}</td><td>${statusBadge(b.status)}</td><td class="row-actions">${a}</td></tr>`;
    }).join(""), 8);
    setRows("pay-table-body", list.filter(b => ["Confirmed", "Pending Approval"].includes(b.status)).map(b =>
        `<tr><td>#${b.booking_id}</td><td>${esc(b.customer_name)}</td><td>${esc(b.car_name)}</td><td>${money(b.balance_due)}</td><td>${statusBadge(b.status)}</td><td class="row-actions">${
            b.status === "Confirmed" && b.balance_due > 0 ? btn("Collect balance", "sale", b.booking_id, "", "btn-ok") : '<span class="muted">awaiting approval</span>'}${btn("Refund request", "refund_booking", b.booking_id)}</td></tr>`).join(""), 6);
}
async function loadVehicles() {
    const p = new URLSearchParams(), put = (k, id) => { const el = $(id); if (el && el.value) p.set(k, el.value); };
    put("status", "f-veh-status"); put("branch_id", "f-veh-branch"); put("q", "f-veh-q");
    let list; try { list = await api("/api/vehicles?" + p); } catch (e) { return; }
    const margin = list[0] && "purchase_cost" in list[0];
    $("veh-note").textContent = margin ? "(cost and margin visible to your role)" : "(purchase cost and margin hidden for your role)";
    $("vehicles-thead").innerHTML = margin ? "<tr><th>VIN</th><th>Vehicle</th><th>Branch</th><th>Cost</th><th>Price</th><th>Margin</th><th>Status</th></tr>"
        : "<tr><th>VIN</th><th>Vehicle</th><th>Condition</th><th>Branch</th><th>Price</th><th>Status</th></tr>";
    setRows("vehicles-table-body", list.map(v => margin
        ? `<tr><td><code>${esc(v.vin_chassis)}</code></td><td>${esc(v.make)} ${esc(v.model)} ${esc(v.variant)}</td><td>${esc(shortName(v.branch_name))}</td><td>${money(v.purchase_cost)}</td><td>${money(v.selling_price)}</td><td style="color:var(--success)">${money(v.gross_margin)} (${v.margin_percent}%)</td><td>${statusBadge(v.status)}</td></tr>`
        : `<tr><td><code>${esc(v.vin_chassis)}</code></td><td>${esc(v.make)} ${esc(v.model)} ${esc(v.variant)}</td><td>${esc(v.condition_type)}</td><td>${esc(shortName(v.branch_name))}</td><td>${money(v.selling_price)}</td><td>${statusBadge(v.status)}</td></tr>`).join(""), 7);
}
function renderParts(list) {
    const inv = ["Inventory Manager", "Administrator"].includes(user.role);
    setRows("parts-table-body", list.map(p => `<tr><td><code>${esc(p.part_code)}</code></td><td>${esc(p.part_name)}</td><td>${esc(p.category)}</td><td>${esc(shortName(p.branch_name))}</td>
        <td>${money(p.retail_price)}</td><td><strong>${p.stock_qty}</strong> ${p.is_low ? badge("LOW", "red") : ""}</td><td>${p.min_threshold}</td><td>${p.outstanding_issued}</td>
        <td class="row-actions">${btn("Issue", "part_issue", p.part_id)}${btn("Consume", "part_consume", p.part_id)}${inv ? btn("Receive", "part_receive", p.part_id, "", "btn-ok") : ""}</td></tr>`).join(""), 9);
}
function renderWorkshop(d) {
    setRows("workshops-table-body", d.workshops.map(w => `<tr><td>${esc(shortName(w.branch_name))}</td><td>${w.total_bays}</td><td>${w.occupied_bays}</td><td>${badge(w.free_bays, w.free_bays ? "green" : "red")}</td><td>${w.utilization_pct}%</td><td>${w.queued_jobs}</td><td>${w.escalated_jobs}</td></tr>`).join(""), 7);
    $("overdue-note").textContent = d.overdue_jobs ? `${d.overdue_jobs} job(s) urgent or open > 48 h` : "";
    setRows("jobs-table-body", d.service_jobs.map(j => {
        let a = "";
        if (j.status === "Queued") a += btn("Start", "job_start", j.job_id);
        if (["In-Progress", "Escalated"].includes(j.status)) a += btn("Complete", "job_complete", j.job_id, "", "btn-ok");
        if (j.status === "In-Progress") a += btn("Escalate", "job_escalate", j.job_id, "", "btn-danger");
        return `<tr><td>#${j.job_id}</td><td>${esc(shortName(j.branch_name))}</td><td>${esc(j.customer_name)}</td><td>${esc(j.vehicle_reg_no)}</td><td>${esc(j.job_type)}</td><td>${money(j.estimated_cost)}</td><td>${j.hours_open}</td><td>${statusBadge(j.status)}</td><td class="row-actions">${a}</td></tr>`;
    }).join(""), 9);
}
function renderTransfers(d) {
    setRows("transfers-table-body", d.transfers.map(t => {
        let a = "";
        if (t.status === "Approved") a += btn("Dispatch", "transfer_adv", t.transfer_id, 'data-arg="In-Transit"');
        if (t.status === "In-Transit") a += btn("Receive", "transfer_adv", t.transfer_id, 'data-arg="Completed"', "btn-ok");
        if (["Pending Approval", "Approved"].includes(t.status)) a += btn("Cancel", "transfer_adv", t.transfer_id, 'data-arg="Cancelled"', "btn-danger");
        return `<tr><td>#${t.transfer_id}</td><td>${esc(t.car_name)} <code>${esc(t.vin_chassis)}</code></td><td>${esc(shortName(t.from_branch))} &rarr; ${esc(shortName(t.to_branch))}</td><td>${statusBadge(t.status)}</td><td class="row-actions">${a}</td></tr>`;
    }).join(""), 5);
    setRows("alerts-table-body", d.stock_alerts.map(a => `<tr><td>${esc(a.part_code)} ${esc(a.part_name)}</td><td>${badge(a.stock_qty, "red")}</td><td>${a.min_threshold}</td><td>${esc(a.created_at)}</td></tr>`).join(""), 4);
}
function renderFinance(d) {
    setRows("tx-table-body", d.transactions.map(t => `<tr><td>#${t.tx_id}</td><td><code>${esc(t.invoice_number)}</code></td><td>${esc(t.tx_type)}</td><td>${t.branch_id}</td><td>${money(t.amount)}</td><td>${esc(t.tx_timestamp)}</td></tr>`).join(""), 6);
}
function renderApprovals(list) {
    const canAll = ["Administrator", "Finance Officer"].includes(user.role), canTransfer = user.role === "Inventory Manager";
    setRows("approvals-table-body", list.map(a => {
        const own = a.requested_by === user.user_id;
        const can = a.status === "Pending" && !own && (canAll || (canTransfer && a.request_type === "Inter-Branch Transfer"));
        return `<tr><td>#${a.request_id}</td><td>${esc(a.request_type)}</td><td>${esc(a.details)}</td><td>${esc(a.requester_name)}</td><td>${statusBadge(a.status)}</td><td>${esc(a.approver_name || "-")}</td>
            <td class="row-actions">${can ? btn("Approve", "approve", a.request_id, "", "btn-ok") + btn("Reject", "reject", a.request_id, "", "btn-danger") : '<span class="muted">' + (a.status !== "Pending" ? "resolved" : own ? "needs another approver" : "awaiting decision") + "</span>"}</td></tr>`;
    }).join(""), 7);
}

// ------------------------------------------------------------------ actions (delegated)
async function run(promise) {
    try { const r = await promise; toast(r.message); await Promise.all([refresh(), loadLive()]); reloadPickers(); return r; }
    catch (e) { toast(e.message, true); }
}
const ACTIONS = {
    lead_status: id => run(api(`/api/inquiries/${id}/status`, "POST", { status: $("ls-" + id).value })),
    cancel_booking: id => confirm(`Cancel booking #${id} and release the vehicle?`) && run(api(`/api/bookings/${id}/cancel`, "POST")),
    deliver_booking: id => run(api(`/api/bookings/${id}/deliver`, "POST")),
    refund_booking: id => { const r = prompt(`Reason for refund on booking #${id}?`); return r !== null && run(api(`/api/bookings/${id}/refund_request`, "POST", { reason: r })); },
    sale: id => confirm(`Collect the balance and mark booking #${id} as sold?`) && run(api(`/api/bookings/${id}/sale`, "POST")),
    approve: id => run(api(`/api/approvals/${id}`, "POST", { decision: "Approved" })),
    reject: id => run(api(`/api/approvals/${id}`, "POST", { decision: "Rejected" })),
    transfer_adv: (id, arg) => run(api(`/api/transfers/${id}/advance`, "POST", { status: arg })),
    part_issue: id => run(api("/api/inventory/issue_part", "POST", { part_id: id, qty: $("part-qty").value })),
    part_receive: id => run(api("/api/inventory/receive_part", "POST", { part_id: id, qty: $("part-qty").value })),
    part_consume: id => run(api("/api/inventory/consume_part", "POST", { part_id: id, qty: $("part-qty").value })),
    job_start: id => run(api(`/api/workshop/jobs/${id}/start`, "POST")),
    job_complete: id => run(api(`/api/workshop/jobs/${id}/complete`, "POST")),
    job_escalate: id => run(api(`/api/workshop/jobs/${id}/escalate`, "POST")),
    escalate_overdue: () => run(api("/api/workshop/escalate_overdue", "POST")),
    mis_back: () => { $("mis-branch").value = ""; loadMis(); },
};
document.addEventListener("click", e => {
    const el = e.target.closest("[data-act]");
    if (el && ACTIONS[el.dataset.act]) ACTIONS[el.dataset.act](el.dataset.id, el.dataset.arg);
});

// ------------------------------------------------------------------ forms
const val = id => $(id).value;
function onSubmit(id, fn) { $(id).addEventListener("submit", e => { e.preventDefault(); fn(); }); }
function bindForms() {
    onSubmit("inquiry-form", async () => { const r = await run(api("/api/inquiries", "POST", {
        full_name: val("inq-name"), cnic: val("inq-cnic"), phone: val("inq-phone"), branch_id: val("inq-branch"),
        inquiry_type: val("inq-type"), interested_model: val("inq-model"), priority: val("inq-priority") })); if (r) $("inquiry-form").reset(); });
    onSubmit("booking-form", () => run(api("/api/bookings", "POST", { customer_id: val("bk-customer"), vehicle_id: val("bk-vehicle"),
        booking_amount: val("bk-amount"), discount_amount: val("bk-discount"), payment_mode: val("bk-mode") })));
    onSubmit("transfer-form", () => run(api("/api/transfers", "POST", { vehicle_id: val("tr-vehicle"), to_branch_id: val("tr-to") })));
    onSubmit("job-form", () => run(api("/api/workshop/jobs", "POST", { branch_id: val("job-branch"), customer_id: val("job-customer"),
        vehicle_reg_no: val("job-reg"), job_type: val("job-type"), estimated_cost: val("job-cost"), auto_route: $("job-route").checked })));
    onSubmit("finance-form", () => run(api("/api/finance/transaction", "POST", { branch_id: val("fin-branch"), tx_type: val("fin-type"),
        reference_id: val("fin-ref"), amount: val("fin-amount") })));
    onSubmit("proc-form", async () => { const r = await run(api("/api/approvals", "POST", { request_type: "Large Procurement", details: val("proc-details") })); if (r) $("proc-form").reset(); });
}

// ------------------------------------------------------------------ pickers (search-as-you-type selects)
const pickers = [];
function bindPicker(qId, selId, urlFn, idKey, labelFn, minLen = 2) {
    const q = $(qId), sel = $(selId); let t;
    const load = async () => {
        const text = q.value.trim(), keep = sel.value;
        if (minLen && text.length < minLen) { sel.innerHTML = ""; return; }
        try {
            const items = await api(urlFn(text));
            sel.innerHTML = items.map(i => `<option value="${esc(i[idKey])}">${esc(labelFn(i))}</option>`).join("");
            if (keep) sel.value = keep;
        } catch (e) { /* ignore */ }
    };
    q.addEventListener("input", () => { clearTimeout(t); t = setTimeout(load, 250); });
    pickers.push(load); if (!minLen) load();
}
const reloadPickers = () => pickers.forEach(f => f());
function bindAllPickers() {
    const cust = i => `${i.full_name} - ${i.phone}`;
    const vlabel = v => `${v.vin_chassis} | ${v.make} ${v.model} ${v.variant} | ${shortName(v.branch_name)} | ${money(v.selling_price)}`;
    if (user.role === "Sales Consultant" || user.role === "Administrator") {
        bindPicker("bk-customer-q", "bk-customer", q => "/api/customers?q=" + encodeURIComponent(q), "customer_id", cust);
        const br = user.role === "Sales Consultant" && user.branch_id ? `&branch_id=${user.branch_id}` : "";
        bindPicker("bk-vehicle-q", "bk-vehicle", q => `/api/vehicles?status=Available&q=${encodeURIComponent(q)}${br}`, "vehicle_id", vlabel, 0);
    }
    if (["Inventory Manager", "Administrator"].includes(user.role))
        bindPicker("tr-vehicle-q", "tr-vehicle", q => `/api/vehicles?status=Available&q=${encodeURIComponent(q)}`, "vehicle_id", vlabel, 0);
    if (["Workshop Manager", "Administrator"].includes(user.role))
        bindPicker("job-customer-q", "job-customer", q => "/api/customers?q=" + encodeURIComponent(q), "customer_id", cust);
}

// ------------------------------------------------------------------ session / navigation
function showTab(id) {
    currentTab = id;
    document.querySelectorAll(".tab-panel").forEach(p => p.classList.toggle("hidden", p.id !== "tab-" + id));
    document.querySelectorAll(".nav-btn").forEach(b => b.classList.toggle("active", b.dataset.tab === id));
    $("page-title").textContent = TABS[id][1];
    if (id === "mis") loadMis();
}
async function initSession(u) {
    user = u;
    $("login-screen").classList.add("hidden"); $("app-shell").classList.remove("hidden");
    $("user-role-badge").textContent = u.role; $("user-display-name").textContent = u.full_name; $("user-branch").textContent = u.branch_name || "";
    const tabs = ROLE_TABS[u.role] || ["mis"];
    $("nav-menu").innerHTML = tabs.map(t => `<button class="nav-btn" data-tab="${t}"><span>${TABS[t][0]}</span><span class="nav-badge hidden"></span></button>`).join("");
    document.querySelectorAll(".nav-btn").forEach(b => b.onclick = () => showTab(b.dataset.tab));
    document.querySelectorAll("[data-roles]").forEach(el => el.classList.toggle("hidden", !el.dataset.roles.split(",").includes(u.role)));
    branches = await api("/api/branches");
    document.querySelectorAll(".branch-select").forEach(s => {
        s.innerHTML = (s.dataset.all ? '<option value="">All branches</option>' : "") + branches.map(b => `<option value="${b.branch_id}">${esc(b.branch_name)}</option>`).join("");
        if (!s.dataset.all && u.branch_id) s.value = u.branch_id;
    });
    bindForms(); bindAllPickers();
    ["f-inq-status", "f-inq-priority", "f-inq-branch", "f-parts-branch"].forEach(id => $(id) && $(id).addEventListener("change", refresh));
    ["f-veh-status", "f-veh-branch"].forEach(id => $(id).addEventListener("change", loadVehicles));
    ["f-veh-q", "f-parts-q"].forEach(id => { let t; $(id).addEventListener("input", () => { clearTimeout(t); t = setTimeout(id === "f-veh-q" ? loadVehicles : refresh, 300); }); });
    ["mis-branch", "mis-from", "mis-to"].forEach(id => $(id).addEventListener("change", loadMis));
    $("mis-reset").onclick = () => { $("mis-branch").value = ""; $("mis-from").value = ""; $("mis-to").value = ""; loadMis(); };
    $("refresh-btn").onclick = () => { refresh(); loadLive(); if (currentTab === "mis") loadMis(); };
    $("logout-btn").onclick = async () => { await api("/api/logout", "POST"); location.reload(); };
    await Promise.all([refresh(), loadLive()]);
    showTab("mis");
    setInterval(loadLive, 5000);                                           // near real-time stock strip
    setInterval(() => { const a = document.activeElement; if (!(a && a.closest("table"))) refresh(); }, 15000);
}

$("login-form").addEventListener("submit", async e => {
    e.preventDefault();
    try { const r = await api("/api/login", "POST", { username: val("username"), password: val("password") }); await initSession(r.user); }
    catch (err) { $("login-error").textContent = err.message; }
});
document.querySelectorAll("[data-fill]").forEach(b => b.onclick = () => { $("username").value = b.dataset.fill; $("password").value = "admin123"; });
(async () => { try { const r = await api("/api/session"); if (r.user) initSession(r.user); } catch (e) { /* login screen */ } })();
