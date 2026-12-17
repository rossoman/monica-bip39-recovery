#!/usr/bin/env python3
# Пулл-координатор + панель. Задача ставится ИЗ ПАНЕЛИ (11 слов), центр раздаёт
# воркерам куски [from,to), помнит готовые (не выдаёт дважды), переживает
# перезапуск (resume) и возвращает в очередь куски упавших воркеров (по таймауту).
# Только для СВОИХ машин и СВОЕГО кошелька: без сторонних участников, выплат и
# проверки балансов. Панель и ручки — под токеном (Basic Auth, пароль = токен).
#
# Запуск:  TOKEN=secret PORT=8080 python3 center.py
import json, os, time, threading, base64, math
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

TOKEN   = os.environ.get("TOKEN", "")
PORT    = int(os.environ.get("PORT", "8080"))
STATE   = os.environ.get("STATE", "center_state.json")
ONLINE_WINDOW = 30            # сек без heartbeat → воркер офлайн
INFLIGHT_TIMEOUT = int(os.environ.get("INFLIGHT_TIMEOUT", "3600"))  # сек: кусок без /done → вернуть в очередь
DEFAULT_TOTAL = int(os.environ.get("TOTAL", "39916800"))  # 11!
DEFAULT_CHUNK = int(os.environ.get("CHUNK", "100000"))

lock = threading.Lock()
# состояние задачи
st = {
    "words": os.environ.get("WORDS", ""),
    "total": DEFAULT_TOTAL,
    "chunk": DEFAULT_CHUNK,
    "cursor": 0,           # следующий НИКОГДА не выданный индекс куска
    "done": [],            # индексы готовых кусков (список для JSON)
    "paused": os.environ.get("START_PAUSED", "1") != "0",
    "epoch": 0,            # версия задачи: при смене фразы растёт, старые /done игнорятся
}
inflight = {}   # idx -> {"worker": id, "ts": ts}  (в памяти; при рестарте куски снова станут pending)
workers = {}    # id -> {"last": ts, "speed": float}

def load_state():
    if os.path.exists(STATE):
        try:
            data = json.load(open(STATE))
            st.update(data)
        except Exception:
            pass
def save_state():
    tmp = STATE + ".tmp"
    json.dump(st, open(tmp, "w"))
    os.replace(tmp, STATE)

# Фоновое сохранение: горячие пути (/next, /done) лишь помечают "грязно", а
# реальная запись на диск идёт раз в пару секунд отдельным потоком. Это убирает
# дисковую запись из-под глобального лока на каждом запросе — главный потолок.
_dirty = False
def mark_dirty():
    global _dirty
    _dirty = True
def _saver_loop():
    global _dirty
    while True:
        time.sleep(2)
        if _dirty:
            with lock:
                save_state()
                _dirty = False

load_state()

def total_chunks():
    return math.ceil(st["total"] / st["chunk"]) if st["chunk"] else 0
def chunk_range(i):
    frm = i * st["chunk"]
    return frm, min(frm + st["chunk"], st["total"])
def processed_perms():
    return sum(min(st["chunk"], st["total"] - i * st["chunk"]) for i in st["done"])

class H(BaseHTTPRequestHandler):
    # ---- auth ----
    def _auth(self):
        if not TOKEN:
            return True
        h = self.headers.get("Authorization", "")
        if h == "Bearer " + TOKEN:
            return True
        if h.startswith("Basic "):
            try:
                dec = base64.b64decode(h[6:]).decode("utf-8", "ignore")
                pw = dec.split(":", 1)[1] if ":" in dec else dec
                return pw == TOKEN
            except Exception:
                return False
        return False
    def _unauth(self):
        self.send_response(401)
        self.send_header("WWW-Authenticate", 'Basic realm="monica"')
        b = b'{"error":"unauthorized"}'
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    # ---- responses ----
    def _json(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def _html(self, s):
        b = s.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def _redirect(self, to):
        self.send_response(302); self.send_header("Location", to); self.end_headers()
    # ---- POST: поставить задачу / управление ----
    def do_POST(self):
        if not self._auth():
            return self._unauth()
        path = urlparse(self.path).path
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length).decode("utf-8", "ignore")
        form = {k: v[0] for k, v in parse_qs(body).items()}
        if path == "/set":
            words = " ".join(form.get("words", "").lower().split())
            try: chunk = max(1, int(form.get("chunk", st["chunk"])))
            except Exception: chunk = st["chunk"]
            with lock:
                st["words"] = words
                st["chunk"] = chunk
                st["total"] = DEFAULT_TOTAL
                st["cursor"] = 0
                st["done"] = []
                st["paused"] = False
                st["epoch"] += 1
                inflight.clear()
                save_state()
            return self._redirect("/")
        return self._json({"error": "not found"}, 404)
    # ---- GET ----
    def do_GET(self):
        if not self._auth():
            return self._unauth()
        u = urlparse(self.path); path = u.path; q = parse_qs(u.query)
        if path == "/":
            return self._html(self._dashboard())
        if path == "/pause":
            with lock: st["paused"] = True; save_state()
            return self._redirect("/")
        if path == "/resume":
            with lock: st["paused"] = False; save_state()
            return self._redirect("/")
        if path == "/heartbeat":
            wid = (q.get("id", ["?"])[0])[:64]
            try: sp = float(q.get("speed", ["0"])[0])
            except Exception: sp = 0.0
            with lock: workers[wid] = {"last": time.time(), "speed": sp}
            return self._json({"ok": True})
        if path == "/status":
            with lock:
                now = time.time()
                online = {i: w for i, w in workers.items() if now - w["last"] <= ONLINE_WINDOW}
                speed = round(sum(w["speed"] for w in online.values()), 1)
                tc = total_chunks()
                return self._json({
                    "words": st["words"], "total": st["total"], "chunk": st["chunk"],
                    "total_chunks": tc, "done_chunks": len(st["done"]),
                    "inflight": len(inflight), "paused": st["paused"],
                    "percent": round(100.0 * processed_perms() / st["total"], 2) if st["total"] else 0,
                    "online": len(online), "speed": speed,
                })
        if path == "/next":
            wid = (q.get("id", ["?"])[0])[:64]
            with lock:
                if st["paused"] or not st["words"]:
                    return self._json({"paused": True})
                now = time.time()
                done_set = set(st["done"])
                tc = total_chunks()
                # 1) вернуть кусок упавшего воркера (таймаут)
                for i, info in list(inflight.items()):
                    if now - info["ts"] > INFLIGHT_TIMEOUT:
                        info["worker"] = wid; info["ts"] = now
                        frm, to = chunk_range(i)
                        return self._json({"words": st["words"], "idx": i, "from": frm, "to": to, "epoch": st["epoch"]})
                # 2) следующий невыданный
                while st["cursor"] < tc and (st["cursor"] in done_set or st["cursor"] in inflight):
                    st["cursor"] += 1
                if st["cursor"] < tc:
                    i = st["cursor"]; st["cursor"] += 1
                    inflight[i] = {"worker": wid, "ts": now}; mark_dirty()
                    frm, to = chunk_range(i)
                    return self._json({"words": st["words"], "idx": i, "from": frm, "to": to, "epoch": st["epoch"]})
                # 3) всё выдано, но кто-то ещё доделывает
                if inflight:
                    return self._json({"wait": True})
                return self._json({"done": True})
        if path == "/done":
            try: idx = int(q.get("idx", ["-1"])[0])
            except Exception: idx = -1
            try: epoch = int(q.get("epoch", ["-1"])[0])
            except Exception: epoch = -1
            with lock:
                if epoch == st["epoch"] and idx >= 0:
                    inflight.pop(idx, None)
                    if idx not in st["done"]:
                        st["done"].append(idx)
                    mark_dirty()
            return self._json({"ok": True})
        self._json({"error": "not found"}, 404)
    def _dashboard(self):
        with lock:
            now = time.time()
            online = {i: w for i, w in workers.items() if now - w["last"] <= ONLINE_WINDOW}
            speed = round(sum(w["speed"] for w in online.values()), 1)
            tc = total_chunks()
            done_set = set(st["done"])
            pct = round(100.0 * processed_perms() / st["total"], 2) if st["total"] else 0
            words = st["words"]; chunk = st["chunk"]; paused = st["paused"]
            inflt = dict(inflight)
            wrows = ""
            for i, w in sorted(online.items()):
                wrows += f"<tr><td>🟢 {i}</td><td>{w['speed']:.0f} перест/с</td><td>{now - w['last']:.0f}с назад</td></tr>"
            for i, w in sorted({i: w for i, w in workers.items() if now - w['last'] > ONLINE_WINDOW}.items()):
                wrows += f"<tr class=off><td>⚪ {i}</td><td>—</td><td>{now - w['last']:.0f}с назад</td></tr>"
            if not wrows: wrows = "<tr><td colspan=3>воркеров нет</td></tr>"
            # куски в работе
            frows = ""
            for i, info in sorted(inflt.items()):
                frm, to = chunk_range(i)
                frows += f"<tr><td>#{i} [{frm:,}–{to:,})</td><td>{info['worker']}</td><td>{now - info['ts']:.0f}с</td></tr>"
            if not frows: frows = "<tr><td colspan=3>нет кусков в работе</td></tr>"
            # сетка кусков (ограничим числом ячеек)
            cells = ""
            if tc and tc <= 1200:
                for i in range(tc):
                    c = "#2ee6a6" if i in done_set else ("#f5a623" if i in inflt else "#2a2e37")
                    cells += f"<i style=background:{c}></i>"
                grid = f"<div class=grid>{cells}</div>"
            else:
                grid = f"<p class=muted>кусков: {tc} (сетка не показана — слишком много)</p>"
        task = words if words else "<span class=mut>не задана</span>"
        pstate = "⏸ пауза" if paused else "▶ работает"
        return f"""<!doctype html><html lang=ru><head><meta charset=utf-8>
<meta name=viewport content="width=device-width,initial-scale=1">
<meta http-equiv=refresh content=5><title>monica · панель</title>
<style>
:root{{--bg:#0f1115;--card:#1a1d24;--line:#272b34;--txt:#e6e8eb;--mut:#8b90a0;--acc:#2ee6a6;--amber:#f5a623}}
*{{box-sizing:border-box}}
body{{margin:0;background:var(--bg);color:var(--txt);font-family:ui-sans-serif,system-ui,-apple-system,Segoe UI,Roboto,Arial;line-height:1.45}}
.wrap{{max-width:860px;margin:0 auto;padding:24px 16px 60px}}
.head{{display:flex;align-items:center;gap:10px;margin-bottom:20px}}
.head h1{{font-size:17px;margin:0;font-weight:600;letter-spacing:.3px}}
.dot{{width:9px;height:9px;border-radius:50%;background:var(--acc);box-shadow:0 0 0 4px rgba(46,230,166,.15)}}
.dot.pause{{background:var(--amber);box-shadow:0 0 0 4px rgba(245,166,35,.15)}}
.tiles{{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-bottom:16px}}
@media(max-width:560px){{.tiles{{grid-template-columns:repeat(2,1fr)}}}}
.tile{{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:14px 16px}}
.tile .k{{color:var(--mut);font-size:11px;text-transform:uppercase;letter-spacing:.5px}}
.tile .v{{font-size:24px;font-weight:650;margin-top:6px}}
.card{{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:16px;margin-bottom:16px}}
.bar{{background:#0c0e12;border-radius:8px;height:12px;overflow:hidden;margin-top:2px}}
.bar>i{{display:block;height:100%;background:linear-gradient(90deg,#2ee6a6,#19b47f);width:{pct}%;transition:width .5s}}
.mut{{color:var(--mut);font-size:13px}}
input,button{{font:inherit}}
input{{background:#0c0e12;border:1px solid var(--line);color:var(--txt);border-radius:9px;padding:9px 11px}}
input[name=words]{{width:100%;margin-top:6px}}
.row{{display:flex;gap:10px;align-items:center;flex-wrap:wrap;margin-top:10px}}
button,.btn{{background:var(--acc);color:#07110c;border:0;border-radius:9px;padding:9px 14px;font-weight:600;cursor:pointer;text-decoration:none;display:inline-block}}
.btn.ghost{{background:transparent;color:var(--txt);border:1px solid var(--line);font-weight:500}}
.grid{{display:flex;flex-wrap:wrap;gap:3px;margin-top:4px}}
.grid>i{{width:11px;height:11px;border-radius:3px}}
table{{width:100%;border-collapse:collapse}}
th,td{{text-align:left;padding:8px 10px;border-bottom:1px solid var(--line);font-size:13px}}
th{{color:var(--mut);font-weight:500;text-transform:uppercase;font-size:11px;letter-spacing:.5px}}
.off td{{color:var(--mut)}}
h3{{font-size:12px;color:var(--mut);text-transform:uppercase;letter-spacing:.5px;margin:0 0 8px}}
.legend{{display:flex;gap:16px;margin-top:12px;font-size:12px;color:var(--mut)}}
.legend i{{display:inline-block;width:10px;height:10px;border-radius:3px;margin-right:5px;vertical-align:middle}}
</style></head>
<body><div class=wrap>
<div class=head><span class="dot {'pause' if paused else ''}"></span><h1>monica · панель</h1></div>
<div class=tiles>
  <div class=tile><div class=k>Прогресс</div><div class=v>{pct}%</div></div>
  <div class=tile><div class=k>Онлайн</div><div class=v>{len(online)}</div></div>
  <div class=tile><div class=k>Скорость</div><div class=v>{speed:.0f}<span class=mut> п/с</span></div></div>
  <div class=tile><div class=k>Куски</div><div class=v>{len(done_set)}<span class=mut> / {tc}</span></div></div>
</div>
<div class=card>
  <div class=bar><i></i></div>
  <div class=mut style=margin-top:10px>готово {len(done_set)} · в работе {len(inflt)} · кусок {chunk:,} · {pstate}</div>
  <div class=row><a class=btn href=/pause>⏸ Стоп всем</a><a class="btn ghost" href=/resume>▶ Продолжить</a></div>
</div>
<div class=card>
  <h3>Новая задача</h3>
  <form method=post action=/set>
    <input name=words placeholder="11 слов через пробел" value="">
    <div class=row>
      <span class=mut>кусок</span><input name=chunk type=number value={chunk} style=width:140px>
      <button type=submit>▶ Запустить</button>
    </div>
    <div class=mut style=margin-top:8px>Запуск сбрасывает прогресс и стартует новую задачу. Текущая: <b style=color:var(--txt)>{task}</b></div>
  </form>
</div>
<div class=card>
  <h3>Куски</h3>
  {grid}
  <div class=legend><span><i style=background:#2ee6a6></i>готов</span><span><i style=background:#f5a623></i>в работе</span><span><i style=background:#2a2e37></i>ждёт</span></div>
</div>
<div class=card>
  <h3>В работе</h3>
  <table><tr><th>кусок</th><th>воркер</th><th>идёт</th></tr>{frows}</table>
</div>
<div class=card>
  <h3>Воркеры</h3>
  <table><tr><th>воркер</th><th>скорость</th><th>сигнал</th></tr>{wrows}</table>
</div>
<div class=mut style=text-align:center>обновляется каждые 5 секунд</div>
</div></body></html>"""
    def log_message(self, *a): pass

print(f"center: port={PORT} token={'yes' if TOKEN else 'no'} task={'есть' if st['words'] else 'нет'} chunk={st['chunk']} paused={st['paused']}")
threading.Thread(target=_saver_loop, daemon=True).start()
ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
