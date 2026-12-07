#!/usr/bin/env bash
# End-to-end checks for FaceOrb (runs in CI on both macOS and Linux, and locally).
# Exercises the live HTTP server, auth/CSRF/PWA endpoints, ETag/304 + keep-alive,
# decide/undo round-trips, JS syntax (when node is installed), and on macOS the
# built FaceOrb.app bundle + Core ML model + isolated launch smoke test.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> [E2E] Checking script syntax"
for f in install.sh scripts/*.sh .agents/setup .agents/resume; do
  [[ -f "$f" ]] && bash -n "$f"
done

if command -v node >/dev/null 2>&1; then
  echo "==> [E2E] Checking embedded JS syntax (WebAppPage + sw.js + lockedPage)"
  python3 - <<'PY'
import re, subprocess, tempfile

html = open("Sources/FaceOrbWeb/WebAppPage.swift").read()
m = re.search(r"<script>(.*?)</script>", html, re.S)
assert m, "Missing <script> in WebAppPage.swift"
js = m.group(1).replace("{{TOKEN}}", "e2etoken")
with tempfile.NamedTemporaryFile("w", suffix=".js") as f:
    f.write(js); f.flush()
    subprocess.run(["node", "--check", f.name], check=True)

api = open("Sources/FaceOrbWeb/WebAPI.swift").read()
m_sw = re.search(r'serviceWorkerJS = #"""\n(.*?)\n    """#', api, re.S)
assert m_sw, "Missing serviceWorkerJS in WebAPI.swift"
sw_js = m_sw.group(1).replace(r"\#(cardCSS)", "body{}")
with tempfile.NamedTemporaryFile("w", suffix=".js") as f:
    f.write(sw_js); f.flush()
    subprocess.run(["node", "--check", f.name], check=True)

m_lk = re.search(r'lockedPage = #"""(.*?)"""#', api, re.S)
assert m_lk, "Missing lockedPage in WebAPI.swift"
m_lk_js = re.search(r"<script>(.*?)</script>", m_lk.group(1), re.S)
assert m_lk_js, "Missing <script> in lockedPage"
with tempfile.NamedTemporaryFile("w", suffix=".js") as f:
    f.write(m_lk_js.group(1)); f.flush()
    subprocess.run(["node", "--check", f.name], check=True)

print("    JS syntax OK")
PY
else
  echo "==> [E2E] Skipping node --check (node not installed in this container)"
fi

echo "==> [E2E] Building faceorb-sim"
swift build --product faceorb-sim
SIM_BIN="$(swift build --show-bin-path)/faceorb-sim"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/faceorb-e2e.XXXXXX")"
SIM_PID=""
APP_PID=""
cleanup() {
  [[ -n "$SIM_PID" ]] && kill "$SIM_PID" 2>/dev/null || true
  [[ -n "$APP_PID" ]] && kill "$APP_PID" 2>/dev/null || true
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "==> [E2E] Running live HTTP + PWA + Keep-Alive + Decide/Undo checks against faceorb-sim"
python3 - "$SIM_BIN" "$TMP_DIR" <<'PY'
import http.client, json, os, re, socket, subprocess, sys, time

sim_bin, tmp_dir = sys.argv[1], sys.argv[2]
photos_dir = os.path.join(tmp_dir, "photos")
os.makedirs(photos_dir, exist_ok=True)

# Minimal valid 1x1 JPEG (with SOF0 marker so faceorb-sim imageSize reads 1x1)
jpeg = bytes([
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xC0, 0x00, 0x0B,
    0x08, 0x00, 0x64, 0x00, 0x64, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xD9
])
with open(os.path.join(photos_dir, "p1.jpg"), "wb") as f:
    f.write(jpeg)

sig = [1.0] + [0.0] * 127
faces_path = os.path.join(tmp_dir, "faces.json")
with open(faces_path, "w") as f:
    json.dump([{"photo": "p1", "box": [10, 10, 50, 50], "embedding": sig}], f)

# Pick a free loopback port
s = socket.socket()
s.bind(("127.0.0.1", 0))
port = s.getsockname()[1]
s.close()

token = "e2etoken"
env = os.environ.copy()
env["FACEORB_TOKEN"] = token
proc = subprocess.Popen(
    [sim_bin, "serve", faces_path, photos_dir, str(port)],
    env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
)

# Wait until loopback port accepts connections
deadline = time.time() + 15
ready = False
while time.time() < deadline:
    if proc.poll() is not None:
        raise RuntimeError(f"faceorb-sim exited early ({proc.returncode})")
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=0.2):
            ready = True
            break
    except OSError:
        time.sleep(0.05)

try:
    assert ready, f"faceorb-sim did not start listening on 127.0.0.1:{port}"

    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)

    # 1. Unauthenticated / -> 403 lockedPage with auto-unlock + manual key form
    conn.request("GET", "/")
    r = conn.getresponse(); body = r.read().decode()
    assert r.status == 403, r.status
    assert "faceorb_token" in body and "Paste FaceOrb link or key" in body

    # 2. Unauthenticated /sw.js -> 200 JS service worker
    conn.request("GET", "/sw.js")
    r = conn.getresponse(); body = r.read().decode()
    assert r.status == 200, r.status
    assert "application/javascript" in (r.getheader("Content-Type") or "")
    assert "fetch" in body

    # 3. Unauthenticated /icon-192.png -> 200 PNG
    conn.request("GET", "/icon-192.png")
    r = conn.getresponse(); icon = r.read()
    assert r.status == 200 and icon[:8] == b"\x89PNG\r\n\x1a\n"

    # 4. Login via /?t=<token> -> 302 with persistent SameSite=Strict cookie
    conn.request("GET", f"/?t={token}")
    r = conn.getresponse(); r.read()
    assert r.status == 302 and r.getheader("Location") == "/"
    cookie = r.getheader("Set-Cookie") or ""
    assert "Max-Age=31536000" in cookie and "SameSite=Strict" in cookie
    auth_cookie = f"faceorb={token}"

    # 5. Authenticated / -> 200 light-only Liquid Glass + monospace + serviceWorker
    conn.request("GET", "/", headers={"Cookie": auth_cookie})
    r = conn.getresponse(); page = r.read().decode()
    assert r.status == 200
    assert "prefers-color-scheme:dark" not in page
    assert "JetBrains Mono" in page
    assert "serviceWorker" in page

    # 6. Manifest -> standalone light theme + tokenised start_url
    conn.request("GET", f"/manifest.webmanifest?t={token}")
    r = conn.getresponse(); mf = json.loads(r.read().decode())
    assert r.status == 200
    assert mf["display"] == "standalone"
    assert mf["background_color"] == "#eef0f5"
    assert mf["start_url"] == f"/?t={token}"

    # 7. /api/state -> 200 + ETag, then 304 on matching If-None-Match (reusing keep-alive socket!)
    conn.request("GET", "/api/state", headers={"Cookie": auth_cookie})
    r = conn.getresponse(); st_raw = r.read(); etag = r.getheader("ETag")
    assert r.status == 200 and etag
    st = json.loads(st_raw)
    assert len(st["photos"]) == 1
    pid = st["photos"][0]["id"]

    conn.request("GET", "/api/state", headers={"Cookie": auth_cookie, "If-None-Match": etag})
    r = conn.getresponse(); r.read()
    assert r.status == 304, f"Expected 304, got {r.status}"

    # 8. CSRF guard: POST without X-FaceOrb -> 403; with X-FaceOrb -> 200 + new state ETag
    payload = json.dumps({"photoID": pid, "verdict": "approved"})
    conn.request("POST", "/api/decide", body=payload, headers={"Cookie": auth_cookie, "Content-Type": "application/json"})
    r = conn.getresponse(); r.read()
    assert r.status == 403

    conn.request("POST", "/api/decide", body=payload, headers={"Cookie": auth_cookie, "X-FaceOrb": "1", "Content-Type": "application/json"})
    r = conn.getresponse(); res = json.loads(r.read().decode())
    assert r.status == 200 and res["ok"] is True

    conn.request("GET", "/api/state", headers={"Cookie": auth_cookie, "If-None-Match": etag})
    r = conn.getresponse(); st2 = json.loads(r.read().decode()); etag2 = r.getheader("ETag")
    assert r.status == 200 and etag2 != etag
    assert st2["counts"].get("mine") == 1

    # 9. Undo restores bucket
    conn.request("POST", "/api/undo", body=json.dumps({"photoID": pid}), headers={"Cookie": auth_cookie, "X-FaceOrb": "1", "Content-Type": "application/json"})
    r = conn.getresponse(); r.read()
    assert r.status == 200

    # 10. /img + 304 revalidation, and /export.csv
    conn.request("GET", f"/img?id={pid}&px=300", headers={"Cookie": auth_cookie})
    r = conn.getresponse(); img_bytes = r.read(); img_etag = r.getheader("ETag")
    assert r.status == 200 and img_bytes == jpeg and img_etag

    conn.request("GET", f"/img?id={pid}&px=300", headers={"Cookie": auth_cookie, "If-None-Match": img_etag})
    r = conn.getresponse(); r.read()
    assert r.status == 304

    conn.request("GET", "/export.csv", headers={"Cookie": auth_cookie})
    r = conn.getresponse(); r.read()
    assert r.status == 200 and "text/csv" in (r.getheader("Content-Type") or "")

    conn.close()
    print("    faceorb-sim live HTTP + PWA + ETag/304 + keep-alive + decide/undo OK")
finally:
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
PY

if [[ "$(uname -s)" == "Darwin" && -d "build/FaceOrb.app" ]]; then
  echo "==> [E2E] Verifying macOS FaceOrb.app bundle & Core ML model"
  [[ -x "build/FaceOrb.app/Contents/MacOS/FaceOrb" ]]
  [[ -d "build/FaceOrb.app/Contents/Resources/SFace.mlmodelc" ]]
  [[ -f "build/FaceOrb.app/Contents/Resources/AppIcon.icns" ]]
  [[ -f "build/FaceOrb.app/Contents/Resources/MenuBarLogo.png" ]]
  codesign --verify --deep --strict build/FaceOrb.app
  echo "    Bundle structure & signature OK"

  # Only run the live app launch smoke test if port 47615 isn't already held by an active user FaceOrb instance.
  if ! lsof -nP -iTCP:47615 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "==> [E2E] Launching built FaceOrb.app in isolated HOME"
    ISO_HOME="$TMP_DIR/home"
    mkdir -p "$ISO_HOME"
    HOME="$ISO_HOME" build/FaceOrb.app/Contents/MacOS/FaceOrb >/dev/null 2>&1 &
    APP_PID=$!
    TOKEN_FILE="$ISO_HOME/Library/Application Support/FaceOrb/web-token"
    for _ in $(seq 1 40); do
      [[ -f "$TOKEN_FILE" ]] && lsof -nP -iTCP:47615 -sTCP:LISTEN >/dev/null 2>&1 && break
      sleep 0.25
    done
    [[ -f "$TOKEN_FILE" ]]
    TOKEN="$(cat "$TOKEN_FILE")"
    HTTP_CODE="$(curl -s -o /dev/null -w '%{http_code}' -H "Cookie: faceorb=$TOKEN" http://127.0.0.1:47615/api/state)"
    [[ "$HTTP_CODE" == "200" ]]
    kill -TERM "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
    echo "    Isolated FaceOrb.app launch + /api/state OK"
  else
    echo "==> [E2E] Port 47615 already in use (local FaceOrb running); skipping isolated app launch"
  fi
fi

echo "==> [E2E] All E2E checks passed!"
