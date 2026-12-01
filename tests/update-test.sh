#!/bin/bash
# Self-updater tests: a test build of the app (throwaway update key) checks and installs
# from a local server into a temporary folder. Never touches /Applications.
# Usage: bash tests/update-test.sh
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v node >/dev/null || { echo "node not found"; exit 1; }
W=$(mktemp -d); SRV=""
trap '[ -n "$SRV" ] && { kill "$SRV"; wait "$SRV"; } 2>/dev/null; rm -rf "$W"' EXIT
KEYGEN="$ROOT/scripts/signing/keygen.js"
PUB=$(node "$KEYGEN" "$W/key") && node "$KEYGEN" "$W/other" >/dev/null || { echo "keygen failed"; exit 1; }
APP="$W/build/AgentAwake.app"
AGENT_AWAKE_UPDATE_PUBKEY="$PUB" AGENT_AWAKE_APP_OUT="$APP" bash "$ROOT/scripts/build-app.sh" >/dev/null 2>&1 || { echo "build failed"; exit 1; }
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1${2:+: $2}"; }
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
BUILD=$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")
NEXT=$(echo "$VERSION" | awk -F. '{print $1"."$2"."$3+1}')
SERVE="$W/serve"; mkdir -p "$SERVE"

bundle() {  # bundle <version> <build> <zip name>: a re-signed copy of the test app with that version
  local d="$W/b-$3"; rm -rf "$d"; mkdir -p "$d"; ditto "$APP" "$d/AgentAwake.app"
  plutil -replace CFBundleShortVersionString -string "$1" "$d/AgentAwake.app/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$2" "$d/AgentAwake.app/Contents/Info.plist"
  codesign --force -s - "$d/AgentAwake.app" 2>/dev/null
  (cd "$d" && ditto -c -k --sequesterRsrc --keepParent AgentAwake.app "$SERVE/$3")
}
bundle "$NEXT" "$((BUILD + 1))" good.zip
bundle "$((${NEXT%%.*} + 1)).0.0" "$((BUILD + 2))" other.zip   # a valid bundle, but not the version named
bundle 1.0.0 1 old.zip
head -c 20000 "$SERVE/good.zip" > "$SERVE/short.zip"

# Port 0: the OS picks a free one; the server prints it. /cut/<name> sends half the file, then drops the connection.
cat > "$W/server.py" <<'PY'
import http.server, os, sys
root = sys.argv[1]
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=root, **k)
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path.startswith('/cut/'):
            data = open(os.path.join(root, self.path[5:]), 'rb').read()
            self.send_response(200); self.send_header('Content-Length', str(len(data))); self.end_headers()
            self.wfile.write(data[:len(data) // 2]); self.wfile.flush(); self.connection.close(); return
        super().do_GET()
s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
print(s.server_address[1], flush=True)
s.serve_forever()
PY
python3 -I "$W/server.py" "$SERVE" > "$W/port" 2>/dev/null & SRV=$!
for _ in $(seq 50); do [ -s "$W/port" ] && break; sleep 0.1; done
PORT=$(cat "$W/port"); BASE="http://127.0.0.1:$PORT"
[ -n "$PORT" ] || { echo "server did not start"; exit 1; }

sha() { shasum -a 256 "$SERVE/$1" | cut -d' ' -f1; }
size() { stat -f %z "$SERVE/$1"; }
manifest() {  # manifest <version> <build> <url path> <sha256> <size> [key] [minOS]: writes latest.json
  local tok
  tok=$(node "$ROOT/scripts/signing/sign.js" "${6:-$W/key}" \
    "{\"t\":\"update\",\"version\":\"$1\",\"build\":\"$2\",\"url\":\"$BASE/$3\",\"sha256\":\"$4\",\"size\":$5,\"minOS\":\"${7:-14.0}\",\"notes\":{\"ru\":\"р\",\"en\":\"e\"},\"iat\":1}")
  printf '{"manifest":"%s"}\n' "$tok" > "$SERVE/latest.json"
}
good() { manifest "$NEXT" "$((BUILD + 1))" good.zip "$(sha good.zip)" "$(size good.zip)" "$@"; }

DEST="$W/dest"; MARK="$W/marker"
fresh() { rm -rf "$DEST" "$MARK"; mkdir -p "$DEST"; ditto "$APP" "$DEST/AgentAwake.app"; }
destver() { plutil -extract CFBundleShortVersionString raw "$DEST/AgentAwake.app/Contents/Info.plist" 2>/dev/null; }
# The fake `open` plays the relaunched app: it writes the build it finds in the bundle to the marker.
cat > "$W/open-ok" <<SH
#!/bin/sh
plutil -extract CFBundleVersion raw "\$1/Contents/Info.plist" > "$MARK"
SH
chmod +x "$W/open-ok"
upd() {  # upd check|install: run the test app against the local server
  AGENT_AWAKE_UPDATE_URL="$BASE/latest.json" AGENT_AWAKE_UPDATE_DEST="$DEST/AgentAwake.app" \
  AGENT_AWAKE_UPDATE_MARKER="$MARK" AGENT_AWAKE_UPDATE_OPEN="${OPEN:-$W/open-ok}" AGENT_AWAKE_UPDATE_WAIT=30 \
    "$APP/Contents/MacOS/AgentAwake" --update-test "$1" 2>/dev/null
}
expect() {  # expect <name> <wanted output> <mode>
  local out; out=$(upd "$3")
  [ "$out" = "$2" ] && ok "$1" || bad "$1" "got '$out', want '$2'"
}
unchanged() { [ "$(destver)" = "$VERSION" ] && codesign --verify --deep --strict "$DEST/AgentAwake.app" 2>/dev/null && ok "$1: app untouched" || bad "$1: app untouched" "$(destver)"; }
waithelper() { for _ in $(seq 80); do pgrep -f "$DEST/AgentAwake.app" >/dev/null 2>&1 || pgrep -f relaunch.sh >/dev/null || return 0; sleep 0.1; done; }

# The release signer (package-release.sh) makes a manifest the app accepts.
fresh; echo '{"ru":"р","en":"e"}' > "$W/notes.json"
node "$ROOT/scripts/sign-update.js" "$W/key" "$SERVE/good.zip" "$NEXT" "$((BUILD + 1))" 14.0 "$BASE/good.zip" "$W/notes.json" "$SERVE/latest.json" >/dev/null
expect "release manifest from sign-update.js" "ok:$NEXT" check

fresh; good
expect "check finds the newer version" "ok:$NEXT" check

fresh; good
expect "install: downloads, verifies, swaps" installed install
waithelper
[ "$(destver)" = "$NEXT" ] && ok "install: new version in place" || bad "install: new version in place" "$(destver)"
codesign --verify --deep --strict "$DEST/AgentAwake.app" 2>/dev/null && ok "install: signature valid" || bad "install: signature valid"
[ "$(cat "$MARK" 2>/dev/null)" = "$((BUILD + 1))" ] && ok "install: new app relaunched" || bad "install: new app relaunched"

fresh; good; OPEN=/usr/bin/true
expect "rollback: install reports done" installed install
OPEN=""
for _ in $(seq 80); do [ "$(destver)" = "$VERSION" ] && break; sleep 0.1; done
unchanged "rollback: new app never started, old one restored"

fresh; manifest "$NEXT" "$((BUILD + 1))" good.zip "$(sha good.zip)" "$(size good.zip)" "$W/other"
expect "manifest signed by another key" "error:signature" install; unchanged "other key"

fresh; good
tok=$(sed 's/.*"manifest":"\([^"]*\)".*/\1/' "$SERVE/latest.json"); sig=${tok#*.}
body=$(printf '{"a":"agent-awake","v":1,"t":"update","version":"%s","build":"%s","url":"%s/old.zip","sha256":"%s","size":%s,"minOS":"14.0","notes":{},"iat":1}' \
  "$NEXT" "$((BUILD + 1))" "$BASE" "$(sha old.zip)" "$(size old.zip)" | base64 | tr '+/' '-_' | tr -d '=\n')
printf '{"manifest":"%s.%s"}\n' "$body" "$sig" > "$SERVE/latest.json"
expect "tampered payload, original signature" "error:signature" install; unchanged "tampered payload"

fresh; manifest "$NEXT" "$((BUILD + 1))" good.zip "$(sha old.zip)" "$(size good.zip)"
expect "wrong sha256" "error:checksum" install; unchanged "wrong sha256"

fresh; manifest "$NEXT" "$((BUILD + 1))" short.zip "$(sha good.zip)" "$(size good.zip)"
expect "short download" "error:size" install; unchanged "short download"

fresh; manifest "$NEXT" "$((BUILD + 1))" cut/good.zip "$(sha good.zip)" "$(size good.zip)"
expect "connection drops mid-download" "error:network" install; unchanged "dropped download"

fresh; manifest 1.0.0 1 old.zip "$(sha old.zip)" "$(size old.zip)"
expect "downgrade is refused" uptodate install; unchanged "downgrade"

fresh; manifest "$VERSION" "$BUILD" good.zip "$(sha good.zip)" "$(size good.zip)"
expect "same version and build is not an update" uptodate install

fresh; manifest "$NEXT" "$((BUILD + 1))" other.zip "$(sha other.zip)" "$(size other.zip)"
expect "zip holds another version than signed" "error:bundle" install; unchanged "version mismatch"

fresh; good "" 99.0
expect "needs a newer macOS" "error:os" install

fresh; good; AGENT_AWAKE_UPDATE_FAIL_SWAP=1 expect "failed check after swap is undone" "error:install" install
unchanged "undo after swap"

fresh; echo '{"manifest":"x"}' > "$SERVE/latest.json"
expect "garbage manifest" "error:signature" check

fresh; rm -f "$SERVE/latest.json"
expect "no manifest on the server" "error:network" check

fresh; good; chmod a-w "$DEST"
expect "folder not writable" "error:not_writable" install
chmod u+w "$DEST"

echo; echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
