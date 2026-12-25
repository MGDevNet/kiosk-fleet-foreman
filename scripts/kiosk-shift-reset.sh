#!/bin/bash
# =============================================================
# Example Co - end-of-shift kiosk reset (packing x86 kiosk)
# Run by kiosk-shift-reset.timer at 03:30 ET (retry 04:30 ET), AFTER the
# 03:05 shift-report collector has read the WMS user from Local Storage.
#   1. refuses outside 03:00-05:59 ET (unless --force) and if the WMS was
#      used in the last 20 min (someone still working)
#   2. writes the clean request, closes the kiosk Chrome cleanly (SIGTERM,
#      Chrome flushes and exits; SIGKILL only after 30 s)
#   3. kiosk-watchdog.sh sees Chrome down within 5 s, runs
#      kiosk-clean-profile.sh, and starts Chrome on a clean WMS login.
# Never touches CUPS, QZ Tray or the printer. Journal tag: kiosk-shift-reset.
# Usage: kiosk-shift-reset.sh [--force]   (run as ubuntu)
# =============================================================
set -u
FORCE=0; [ "${1:-}" = "--force" ] && FORCE=1
REQ=/home/ubuntu/.kiosk-clean-request
STAMP=/home/ubuntu/.kiosk-shift-reset.last
HIST=/home/ubuntu/.config/google-chrome/Default/History
log() { logger -t kiosk-shift-reset "$1"; [ -t 1 ] && echo "$1"; return 0; }

today=$(TZ=America/New_York date +%F); hour=$(TZ=America/New_York date +%-H)
if [ "$FORCE" -eq 0 ]; then
  if [ "$hour" -lt 3 ] || [ "$hour" -gt 5 ]; then log "skip: ${hour}h ET is outside 03:00-05:59"; exit 0; fi
  [ "$(cat "$STAMP" 2>/dev/null)" = "$today" ] && { log "skip: already reset today"; exit 0; }
  # Idle check: last WMS page visit in History (count/time only, no URLs read out)
  if [ -f "$HIST" ]; then
    last=$(python3 -I - "$HIST" <<'PY' 2>/dev/null
import sqlite3, shutil, sys, os, tempfile
d = tempfile.mkdtemp(); t = os.path.join(d, "h")
shutil.copyfile(sys.argv[1], t)
v = sqlite3.connect(t).execute("select max(visit_time) from visits").fetchone()[0] or 0
shutil.rmtree(d); print(int(v / 1e6 - 11644473600))
PY
)
    if [ -n "$last" ] && [ $(( $(date +%s) - last )) -lt 1200 ]; then
      log "skip: WMS used $(( ($(date +%s) - last) / 60 )) min ago - station not idle (retry at 04:30 ET)"; exit 0
    fi
  fi
fi
grep -q maybe_clean_profile /home/ubuntu/kiosk-watchdog.sh 2>/dev/null \
  || { log "abort: running kiosk-watchdog.sh has no profile-clean hook"; exit 1; }
[ -x /home/ubuntu/kiosk-clean-profile.sh ] || { log "abort: kiosk-clean-profile.sh missing"; exit 1; }
# The RUNNING watchdog must be the new version (bash keeps the old code in memory)
wd=$(pgrep -o -f '^/bin/bash /home/ubuntu/kiosk-watchdog.sh')
[ -n "$wd" ] || { log "abort: kiosk-watchdog.sh not running"; exit 1; }
if [ $(( $(date +%s) - $(ps -o etimes= -p "$wd") )) -lt "$(stat -c %Y /home/ubuntu/kiosk-watchdog.sh)" ]; then
  log "abort: running kiosk-watchdog (pid $wd) is older than kiosk-watchdog.sh - restart the kiosk session first"; exit 1
fi

touch "$REQ"
main=$(pgrep -o -f '^/opt/google/chrome/chrome --kiosk')
if [ -n "$main" ]; then
  t0=$(date +%s)
  log "closing kiosk Chrome (pid $main) for end-of-shift clean"
  kill -TERM "$main"
  # Wait for THIS Chrome only: the watchdog starts the fresh one within ~1 s, never touch that one
  for _ in $(seq 30); do kill -0 "$main" 2>/dev/null || break; sleep 1; done
  if kill -0 "$main" 2>/dev/null; then log "Chrome pid $main still up after 30 s - SIGKILL"; pkill -KILL -P "$main"; kill -KILL "$main"; sleep 2; fi
fi
# Wait for the watchdog to clean + restart (it consumes the request file)
for _ in $(seq 60); do
  [ ! -e "$REQ" ] && pgrep -f 'chrome .*--kiosk' >/dev/null && break
  sleep 1
done
if [ -e "$REQ" ]; then
  log "WARN: watchdog did not consume the clean request within 60 s"; exit 1
fi
echo "$today" > "$STAMP"
log "done: profile cleaned, kiosk Chrome restarted on WMS login"
exit 0
