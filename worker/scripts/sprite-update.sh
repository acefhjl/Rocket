#!/usr/bin/env bash
# Puts Rocket at one commit of the public repo on its Fly.io computer (a Sprite), then restarts it.
# Each commit gets its own folder under releases/, so a failed build never touches the running one.
# With "prepare" as the second word it only puts the new version in place; the next update switches to it at once.
set -euo pipefail
C="$1"; APP="${ROCKET_APP_DIR:-/home/sprite/rocket}"
# A connection that went quiet (the computer slept in the middle) would wait forever: each step gets a limit and two goes.
twice() { local s="$1"; shift; timeout -k 5 "$s" "$@" || { echo "again: $1 ${2:-}"; timeout -k 5 "$s" "$@"; }; }
[[ "$C" =~ ^[0-9a-f]{40}$ ]] || { echo "bad commit"; exit 1; }
R="$APP/releases/$C"
# Two updates over each other once left half a version, and Rocket crashed at every start. So one at a time, whoever
# starts them, and a version without its program counts as missing.
exec 9>"$APP/update.lock"; flock -w 240 9 || { echo "another update is still working"; exit 1; }
whole() { [ -f "$R/COMMIT" ] && [ -f "$R/worker/dist/main.js" ]; }
# Starts the new version once beside the running one, with an empty home, and asks whether it answers.
starts() {
  local port pid ok=1 go
  # A port that happens to be taken says nothing about the new version: another one is tried.
  for go in 1 2 3 4 5; do
    port=$((20000 + RANDOM % 12000)); echo "listen EADDRINUSE $port" > "$T/.try.log"
    # Something else that answers there would pass for the new version.
    if (exec 3<> "/dev/tcp/127.0.0.1/$port") 2>/dev/null; then continue; fi
    PORT=$port NODE_ENV=production ROCKET_HOME="$T/.try/home" node dist/main.js > "$T/.try.log" 2>&1 & pid=$!
    for _ in $(seq 1 60); do
      if curl -fs -m 2 --noproxy '*' "http://127.0.0.1:$port/health" > /dev/null 2>&1; then ok=0; break; fi
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.25
    done
    kill -9 "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
    if [ $ok = 0 ] || ! grep -q EADDRINUSE "$T/.try.log"; then break; fi
  done
  [ $ok = 0 ] || grep -m 3 Error "$T/.try.log" || tail -n 8 "$T/.try.log"
  rm -rf "$T/.try" "$T/.try.log"
  return $ok
}
echo "$(date -u +%FT%TZ) updating to $C"
if ! whole; then
  # Its own folder, so two updates at once never delete each other's files.
  T="$R.tmp.$$"; trap 'rm -rf "$T"' EXIT; mkdir -p "$T"; cd "$T"
  # The AI works on this computer too: its own settings for git and npm (or a cache it made as root) must not stop this.
  export GIT_CONFIG_GLOBAL=/dev/null npm_config_userconfig=/dev/null npm_config_cache="$T/.npm"
  git init -q
  git remote add origin https://github.com/2c2bhdhw9z-cell/Rocket.git
  # Only the folders that run here: the whole repo is over 100 MB, mostly pictures for the app.
  git sparse-checkout set worker skills templates
  twice 45 git fetch -q --depth 1 --filter=blob:none origin "$C"
  twice 45 git checkout -q FETCH_HEAD
  cd worker
  # The service runs with NODE_ENV=production, which would leave out the compiler; the build needs it.
  NODE_ENV=development twice 100 npm ci --include=dev --ignore-scripts --no-audit --no-fund --loglevel=error
  NODE_ENV=development npm run build --silent
  [ -f dist/main.js ] || { echo "build made no dist/main.js"; exit 1; }
  npm prune --omit=dev --loglevel=error
  starts || { echo "the new version doesn't start, so Rocket stays on the one it has"; exit 1; }
  cd "$APP"; rm -rf "$T/.npm"
  echo "$C" > "$T/COMMIT"
  rm -rf "$R" && mv "$T" "$R"
fi
if [ "${2:-}" = prepare ]; then echo "$(date -u +%FT%TZ) ready: $C"; exit 0; fi
ln -sfn "$R" "$APP/current.new" && mv -Tf "$APP/current.new" "$APP/current"
# Keep the newest three releases, and clear what a cut-off update left behind.
find "$APP/releases" -maxdepth 1 -name '*.tmp*' -mmin +60 -exec rm -rf {} + 2>/dev/null || true
ls -1dt "$APP"/releases/*/ 2>/dev/null | grep -v '\.tmp' | tail -n +4 | xargs -r rm -rf
# The launcher the service runs (made once).
if [ ! -x "$APP/run.sh" ]; then
  printf '#!/usr/bin/env bash\nexport PORT=8080 NODE_ENV=production\nexec node %s/current/worker/dist/main.js\n' "$APP" > "$APP/run.sh"
  chmod +x "$APP/run.sh"
fi
echo "$(date -u +%FT%TZ) restarting on $C"
if sprite-env services get rocket >/dev/null 2>&1; then sprite-env services restart rocket
else sprite-env services create rocket --cmd "$APP/run.sh" --dir "$APP" --http-port 8080 --no-stream; fi
