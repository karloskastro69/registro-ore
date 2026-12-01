"""Crea index.html del sito partendo dalla versione artefatto dell'app (app.html)."""
import sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
s = (root / "tools" / "app.html").read_text(encoding="utf-8")

def rep(old, new):
    global s
    n = s.count(old)
    if n != 1:
        raise SystemExit(f"expected 1 got {n}: {old[:80]!r}")
    s = s.replace(old, new)

# intestazione pulita
head_end = s.index("<title>")
s = ('<!doctype html><html lang="it"><head><meta charset="utf-8">'
     '<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">'
     '<meta name="robots" content="noindex">\n' + s[head_end:])
rep('<style>\n/* Layout', '''<style>
[hidden]{display:none!important}
html,body{margin:0}
.ro-gate{position:fixed;inset:0;z-index:50;background:var(--bg);display:flex;align-items:center;justify-content:center;padding:16px}
.ro-card{background:var(--surface);border:1px solid var(--line);border-radius:18px;padding:28px 22px;width:100%;max-width:360px;display:flex;flex-direction:column;gap:14px;text-align:center}
.ro-card h1{margin:0}
.ro-card .codein{width:100%;box-sizing:border-box;text-align:center}
.ro-msg{min-height:1.2em;color:var(--danger);font-size:14px}
</style>
<style>
/* Layout''')
# schermata di accesso + collegamento a Supabase, prima dello script dell'app
rep('<script src="https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js"></script>',
    '''<div class="ro-gate" id="ro-gate" hidden>
  <div class="ro-card">
    <h1><small>BeFit Palestre Genova</small>Registro ore</h1>
    <p class="note" style="margin:0">Scrivi il codice personale che ti ha dato il responsabile.</p>
    <input id="ro-code" class="codein" maxlength="12" autocomplete="off" autocapitalize="characters" placeholder="CODICE" aria-label="Il tuo codice">
    <button class="btn" id="ro-go">Entra</button>
    <div class="ro-msg" id="ro-msg" role="status"></div>
  </div>
</div>
<script src="config.js"></script>
<script src="ro.js"></script>
<script src="https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js"></script>''')
# Esci anche per il responsabile
rep('''a.innerHTML='<span class="who">Responsabile</span><button class="small-btn" data-adminmode="off">Entra come corsista</button>';return}''',
    '''a.innerHTML='<span class="who">Responsabile</span><button class="small-btn" data-adminmode="off">Entra come corsista</button><button class="small-btn" data-rologout="1">Esci</button>';return}''')
rep('''const back=S.isOwner?'<button class="small-btn" data-adminmode="on">Torna responsabile</button>':"";''',
    '''const back=S.isOwner?'<button class="small-btn" data-adminmode="on">Torna responsabile</button><button class="small-btn" data-rologout="1">Esci</button>':"";''')
rep('''  if(b.dataset.adminmode){''', '''  if(b.dataset.rologout){if(window.RO)window.RO.logout();return}
  if(b.dataset.adminmode){''')
# messaggio con il link del sito
rep('''apri il Registro ore BeFit e inserisci il tuo codice: "+c;''',
    '''apri il Registro ore BeFit "+location.origin+location.pathname+" e inserisci il tuo codice: "+c;''')
# codice del responsabile
rep('''    <div class="panel" id="backup-box" hidden>''', '''    <div class="panel" id="admincode-box" hidden>
      <h2>Il tuo codice da responsabile</h2>
      <div class="loginbox" style="margin-top:8px"><input id="admincode-in" class="codein" maxlength="12" autocomplete="off" autocapitalize="characters" placeholder="NUOVO CODICE" aria-label="Nuovo codice responsabile">
      <button class="btn ghost" id="admincode-save">Cambia</button></div>
      <p class="note">Da 6 a 12 tra lettere e numeri. Dopo il cambio, gli altri dispositivi entrati come responsabile dovranno rientrare.</p>
    </div>
    <div class="panel" id="backup-box" hidden>''')
rep('''$("backup-box").hidden=!S.canAdmin;''', '''$("backup-box").hidden=!S.canAdmin;$("admincode-box").hidden=!S.canAdmin;''')
rep('''$("backup").addEventListener("click",backupAction);''', '''$("backup").addEventListener("click",backupAction);
$("admincode-save").addEventListener("click",async()=>{const v=$("admincode-in").value.trim().toUpperCase();
  if(!/^[A-Z0-9]{6,12}$/.test(v)){toast("Da 6 a 12 tra lettere e numeri");return}
  if(Object.values(S.codes||{}).some(c=>String(c).toUpperCase()===v)){toast("È già il codice di un corsista");return}
  try{await window.RO.setAdminCode(v);$("admincode-in").value="";toast("Codice responsabile cambiato: "+v)}catch(e){toast("Non riuscito: "+e.code)}});''')
rep('"Apri la pagina da claude.ai con il tuo account per segnare le ore."', '"Collegamento non riuscito: ricarica la pagina."')
(root / "index.html").write_text(s, encoding="utf-8")
print("ok", len(s))
