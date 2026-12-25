#!/bin/bash
# =============================================================
# Example Co - Kiosk Watchdog
# Keeps QZ Tray and Chrome alive. If either dies (crash or an
# accidental close), it relaunches them in the correct order.
#
# Runs as the ubuntu user inside the openbox session.
# Launch from openbox autostart:  /home/ubuntu/kiosk-watchdog.sh &
# =============================================================

export DISPLAY=:0
export XAUTHORITY=/home/ubuntu/.Xauthority

KIOSK_URL="http://packing.example.com"
CHECK_EVERY=5          # seconds between checks
QZ_PORT=8182

log() { logger -t kiosk-watchdog "$1"; }

start_qz() {
  log "QZ Tray down — starting"
  # trayer must exist for QZ Tray to attach a system tray
  pgrep -f trayer >/dev/null 2>&1 || \
    trayer --edge top --align right --widthtype request --alpha 0 --tint 0x000000 &
  sleep 2
  /opt/qz-tray/qz-tray &
  sleep 5
}

CLEAN_SCRIPT=/home/ubuntu/kiosk-clean-profile.sh
CLEAN_REQUEST=/home/ubuntu/.kiosk-clean-request        # written by kiosk-shift-reset.sh (end of shift)
BOOT_MARK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/kiosk-profile-cleaned"   # tmpfs: gone after reboot/logout

# Clean the Chrome profile (cookies, site data, cache, history) before a
# start, but only on the first start since boot or when the end-of-shift
# job asked for it. A Chrome crash during the shift does NOT clean, so the
# packer's login and the 03:05 WMS-user report data survive the shift.
maybe_clean_profile() {
  [ -x "$CLEAN_SCRIPT" ] || return 0
  if [ -e "$CLEAN_REQUEST" ] || [ ! -e "$BOOT_MARK" ]; then
    local why="first start since boot"; [ -e "$CLEAN_REQUEST" ] && why="end-of-shift request"
    if "$CLEAN_SCRIPT"; then
      rm -f "$CLEAN_REQUEST"; touch "$BOOT_MARK" 2>/dev/null
      log "Chrome profile cleaned before start ($why)"
    else
      log "Chrome profile clean skipped ($why, rc=$?)"
    fi
  fi
}

start_chrome() {
  log "Chrome down — starting"
  maybe_clean_profile
  google-chrome \
    --kiosk \
    --no-sandbox \
    --password-store=basic \
    --disable-infobars \
    --disable-session-crashed-bubble \
    --disable-restore-session-state \
    --noerrdialogs \
    --disable-translate \
    --no-first-run \
    --disable-save-password-bubble \
    --disable-features=TranslateUI,PasswordManager,PasswordLeakDetection,AutofillServerCommunication \
    --disk-cache-dir=/dev/null \
    "$KIOSK_URL" &
  sleep 3
}

qz_up()     { ss -tlnp 2>/dev/null | grep -q ":$QZ_PORT "; }
qz_running() { pgrep -f "qz-tray.jar" >/dev/null 2>&1; }
QZ_GRACE=60            # seconds a starting QZ Tray gets to open its port
qz_wait=0
chrome_up() { pgrep -f "chrome .*--kiosk" >/dev/null 2>&1; }

# Give the desktop session a moment on first launch
sleep 10

while true; do
  # QZ Tray first — Chrome's page depends on it
  # Only start QZ when NO QZ process exists. A QZ that is still starting
  # (port not open yet) gets QZ_GRACE seconds; if it never opens the port,
  # kill it and start a clean one. Prevents two QZ Tray instances at boot.
  if qz_up; then
    qz_wait=0
  elif ! qz_running; then
    start_qz; qz_wait=0
  else
    qz_wait=$((qz_wait + CHECK_EVERY))
    if [ "$qz_wait" -ge "$QZ_GRACE" ]; then
      log "QZ Tray running but port $QZ_PORT closed for ${QZ_GRACE}s — restarting"
      pkill -f "qz-tray.jar"; sleep 3
      start_qz; qz_wait=0
    fi
  fi

  if ! chrome_up; then
    start_chrome
  fi

  sleep "$CHECK_EVERY"
done
