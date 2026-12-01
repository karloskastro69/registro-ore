/* Registro Ore BeFit: collegamento a Supabase.
   Offre alla pagina la stessa interfaccia (db, user, downloads) che aveva come artefatto,
   ma i dati stanno su Supabase e si entra con il codice personale. */
(function () {
  const CFG = window.RO_CONFIG;
  const TOKEN_KEY = "ro_token";
  const POLL_MS = 8000;

  const ls = {
    get(k) { try { return localStorage.getItem(k) } catch (e) { return null } },
    set(k, v) { try { localStorage.setItem(k, v) } catch (e) {} },
    del(k) { try { localStorage.removeItem(k) } catch (e) {} }
  };
  let token = ls.get(TOKEN_KEY);
  let me = null; // {admin, tid}

  async function rpc(fn, args) {
    const r = await fetch(CFG.url + "/rest/v1/rpc/" + fn, {
      method: "POST",
      headers: Object.assign({ "Content-Type": "application/json", apikey: CFG.key }, /^sb_/.test(CFG.key) ? {} : { Authorization: "Bearer " + CFG.key }),
      body: JSON.stringify(args || {})
    });
    const txt = await r.text();
    let body = null; try { body = txt ? JSON.parse(txt) : null } catch (e) { body = txt }
    if (!r.ok) {
      const msg = (body && body.message) || ("http-" + r.status);
      if (msg === "not-authenticated") { ls.del(TOKEN_KEY); location.reload(); }
      const err = new Error(msg); err.code = msg; throw err;
    }
    return body;
  }

  /* ---------- db ---------- */
  const listeners = new Set();
  let rev = null;
  const clone = v => v === undefined || v === null ? v : JSON.parse(JSON.stringify(v));
  const docSnap = (path, data) => ({ id: path.split("/").pop(), exists: data !== null && data !== undefined, data: () => clone(data) });
  const randId = () => Array.from(crypto.getRandomValues(new Uint8Array(10)), b => "abcdefghijklmnopqrstuvwxyz0123456789"[b % 36]).join("");

  async function runListener(l) {
    try { const snap = await l.run(); l.fn(snap) } catch (e) { if (l.err) l.err({ code: e.code || "unavailable" }) }
  }
  async function refreshAll() { await Promise.all([...listeners].map(runListener)) }
  async function poll() {
    try { const r = await rpc("ro_rev", { p_token: token }); if (r !== rev) { rev = r; await refreshAll() } } catch (e) {}
  }
  function listen(run, fn, err) {
    const l = { run, fn, err }; listeners.add(l); runListener(l);
    return () => listeners.delete(l);
  }
  async function afterWrite() { await poll() }

  function docRef(path) {
    return {
      id: path.split("/").pop(), path,
      async get() { return docSnap(path, await rpc("ro_get", { p_token: token, p_path: path })) },
      async set(v) {
        await rpc("ro_put", { p_token: token, p_path: path, p_data: clone(v), p_merge: false }); afterWrite();
      },
      async update(v) {
        await rpc("ro_put", { p_token: token, p_path: path, p_data: clone(v), p_merge: true }); afterWrite();
      },
      async delete() {
        await rpc("ro_del", { p_token: token, p_path: path });
        if (me && !me.admin && path === "links/u_" + me.tid) { await logout(); return }
        afterWrite();
      },
      onSnapshot(fn, err) { return listen(async () => docSnap(path, await rpc("ro_get", { p_token: token, p_path: path })), fn, err) }
    };
  }
  function query(coll, filter, order) {
    const run = async () => {
      let rows = await rpc("ro_list", { p_token: token, p_coll: coll, p_field: filter ? filter[0] : null, p_value: filter ? String(filter[1]) : null });
      if (order) rows.sort((a, b) => String(a.data[order] ?? "").localeCompare(String(b.data[order] ?? "")));
      const docs = rows.map(r => docSnap(coll + "/" + r.id, r.data));
      return { docs, size: docs.length, empty: !docs.length };
    };
    return {
      where(f, op, v) { return query(coll, [f, v], order) },
      orderBy(f) { return query(coll, filter, f) },
      get: run,
      onSnapshot(fn, err) { return listen(run, fn, err) },
      doc(id) { return docRef(coll + "/" + (id || randId())) },
      async add(v) { const r = docRef(coll + "/" + randId()); await r.set(v); return r }
    };
  }
  const db = { collection: c => query(c, null, null), doc: p => docRef(p) };

  /* ---------- user, downloads ---------- */
  const user = {
    id: async () => me.admin ? "admin" : "u_" + me.tid,
    isOwner: async () => !!me.admin,
    canEdit: async () => true,
    can: async () => true,
    profiles: async () => ({})
  };
  const downloads = {
    async save({ filename, data }) {
      const blob = data instanceof Blob ? data : new Blob([data], { type: /\.pdf$/i.test(filename) ? "application/pdf" : /\.csv$/i.test(filename) ? "text/csv;charset=utf-8" : "application/octet-stream" });
      const a = document.createElement("a"); a.href = URL.createObjectURL(blob); a.download = filename;
      document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove() }, 2000);
      return { status: "saved" };
    }
  };

  async function logout() {
    try { if (token) await rpc("ro_logout", { p_token: token }) } catch (e) {}
    ls.del(TOKEN_KEY); location.reload();
  }

  async function codeHash(tid, code) {
    const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(tid + ":" + code));
    return [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, "0")).join("");
  }

  /* ---------- schermata di accesso ---------- */
  let resolveReady; const ready = new Promise(r => resolveReady = r);
  function showGate(msg) {
    const g = document.getElementById("ro-gate"); g.hidden = false;
    const inp = document.getElementById("ro-code"), btn = document.getElementById("ro-go"), out = document.getElementById("ro-msg");
    out.textContent = msg || "";
    const go = async () => {
      const code = inp.value.trim().toUpperCase(); if (!code) { out.textContent = "Scrivi il tuo codice"; return }
      btn.disabled = true; out.textContent = "Controllo…";
      try {
        const r = await rpc("ro_login", { p_code: code });
        if (!r) { out.textContent = "Codice non valido"; btn.disabled = false; inp.select(); return }
        token = r.token; ls.set(TOKEN_KEY, token); me = { admin: r.admin, tid: r.tid || null };
        if (!r.admin) {
          const t = await rpc("ro_get", { p_token: token, p_path: "data/staff/trainers/" + r.tid });
          await rpc("ro_put", { p_token: token, p_path: "links/u_" + r.tid, p_data: { trainerId: r.tid, trainerName: r.name || "", codeHash: (t && t.codeHash) || await codeHash(r.tid, code), at: new Date().toISOString() }, p_merge: false });
        }
        g.hidden = true; start();
      } catch (e) {
        out.textContent = e.code === "too-many-attempts" ? "Troppi tentativi: riprova tra qualche minuto" : "Connessione non riuscita, riprova";
        btn.disabled = false;
      }
    };
    btn.onclick = go; inp.onkeydown = e => { if (e.key === "Enter") go() };
    setTimeout(() => inp.focus(), 50);
  }
  function start() {
    rev = null; setInterval(poll, POLL_MS);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) poll() });
    resolveReady();
  }

  window.RO = {
    site: true,
    logout,
    isAdmin: () => !!(me && me.admin),
    setAdminCode: code => rpc("ro_set_admin_code", { p_token: token, p_code: code })
  };
  window.claude = { use: async n => { await ready; return ({ db, user, downloads })[n] || null } };

  async function init() {
    if (token) {
      try { const r = await rpc("ro_me", { p_token: token }); if (r) { me = r; start(); return } } catch (e) {}
      ls.del(TOKEN_KEY); token = null;
    }
    showGate();
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init); else init();
})();
