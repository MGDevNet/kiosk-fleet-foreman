#!/bin/bash
# =============================================================
# Example Co - QZ Tray Watchdog (Receiving laptops + Pi 5 kiosks)
# Same self-healing as kiosk-watchdog.sh, but ONLY for QZ Tray.
# The browser is handled elsewhere (receiving: free desktop;
# Pi: kiosk.sh restart loop).
#
# Receiving: runs as ubuntu inside the GNOME (X11) session, from
#   ~/.config/autostart/qz-watchdog.desktop.
# Pi 5: started from ~/.config/openbox/autostart after QZ Tray.
# DISPLAY/XAUTHORITY are inherited from the session (do not
# hardcode :0 on GNOME).
# =============================================================

CHECK_EVERY=5          # seconds between checks
QZ_PORT=8182

log() { logger -t qz-watchdog "$1"; }

qz_up()      { ss -tlnp 2>/dev/null | grep -q ":$QZ_PORT "; }
qz_running() { pgrep -f "qz-tray.jar" >/dev/null 2>&1; }
QZ_GRACE=60            # seconds a starting QZ Tray gets to open its port
qz_wait=0

start_qz() {
  log "QZ Tray down — starting"
  /opt/qz-tray/qz-tray &
  sleep 5
}

# Let the desktop session finish loading first
sleep 15

while true; do
  # Only start QZ when NO QZ process exists; a QZ that is still starting
  # gets QZ_GRACE seconds to open the port, else kill it and start clean.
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
  sleep "$CHECK_EVERY"
done
