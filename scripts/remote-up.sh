#!/usr/bin/env bash
# One command to get the learning app ready for phone access over Tailscale.
#   npm run remote        update everything, restart the app detached, check Tailscale
#   npm run remote:stop   stop the app
# Safe to run any time. It only touches this project's own server on port 3000.
set -u
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
LOG=/tmp/learnharness.log
PORT=3000

say() { printf '\n== %s\n' "$*"; }

# PID of whatever is listening on the port (empty if nothing).
listener_pid() { ss -ltnp 2>/dev/null | grep -E "[:.]${PORT}[[:space:]]" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' | head -1; }

stop_server() {
  local pid; pid="$(listener_pid)"
  [ -z "$pid" ] && { echo "Nothing is running on port ${PORT}."; return 0; }
  local cwd; cwd="$(readlink "/proc/${pid}/cwd" 2>/dev/null || true)"
  case "$cwd" in
    "$ROOT"|"$ROOT"/*) ;;
    *) echo "Port ${PORT} is used by something else (pid ${pid}, in ${cwd:-unknown}). Not touching it."; return 1 ;;
  esac
  echo "Stopping the app (pid ${pid})..."
  kill "$pid" 2>/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -z "$(listener_pid)" ] && break; sleep 1; done
  if [ -n "$(listener_pid)" ]; then kill -9 "$pid" 2>/dev/null; sleep 1; fi
  [ -z "$(listener_pid)" ] && echo "Stopped." || { echo "Could not stop it."; return 1; }
}

if [ "${1:-}" = "stop" ]; then stop_server; exit $?; fi

say "Updating the app"
git pull --ff-only || echo "(could not update the app; continuing with what is here)"

say "Updating the Houdini plugin"
if [ -d data/plugins/houdini-nodes/.git ]; then
  (cd data/plugins/houdini-nodes && git pull --ff-only) || echo "(could not update the plugin; continuing)"
else
  echo "(plugin folder not found, skipping)"
fi

say "Stopping the old app"
stop_server || exit 1

say "Starting the app"
: > "$LOG"
# setsid: keeps running after this terminal closes. systemd-inhibit: asks the PC not to sleep while it runs.
if command -v systemd-inhibit >/dev/null 2>&1 && systemd-inhibit --what=sleep --who=LearnHarness --why=test true >/dev/null 2>&1; then
  setsid systemd-inhibit --what=sleep --who="LearnHarness" --why="Learning app is serving your phone" npm run dev:ts >"$LOG" 2>&1 < /dev/null &
else
  echo "(sleep protection is not available here; the PC may still go to sleep)"
  setsid npm run dev:ts >"$LOG" 2>&1 < /dev/null &
fi
echo "Waiting for it to be ready (up to 2 minutes)..."
ready=""
for _ in $(seq 1 120); do
  if ss -ltn 2>/dev/null | grep -qE "127\.0\.0\.1:${PORT}[[:space:]]" && grep -q "Ready in" "$LOG" 2>/dev/null; then ready=yes; break; fi
  sleep 1
done
if [ -z "$ready" ]; then
  echo "The app did not come up. Last lines of the log:"; tail -n 20 "$LOG"; exit 1
fi
echo "The app is running on 127.0.0.1:${PORT}."

say "Checking Tailscale"
host="$(sed -n 's/^LH_ALLOWED_HOSTS=\([^,]*\).*/\1/p' .env.local 2>/dev/null | head -1)"
if ! command -v tailscale >/dev/null 2>&1; then
  echo "Tailscale is not installed."
elif ! tailscale status >/dev/null 2>&1; then
  echo "Tailscale is not connected. Open the Tailscale app or run: sudo tailscale up"
elif tailscale serve status 2>/dev/null | grep -q "127.0.0.1:${PORT}"; then
  echo "Tailscale is sharing the app."
else
  echo "Tailscale is NOT sharing the app yet. Run once: sudo tailscale serve --bg ${PORT}"
fi
[ -z "$host" ] && echo "No LH_ALLOWED_HOSTS in .env.local, so the phone link will be refused. Add your Tailscale name there."

say "Done"
[ -n "$host" ] && echo "On your phone open: https://${host}"
echo "Log: ${LOG}   Stop it with: npm run remote:stop"
