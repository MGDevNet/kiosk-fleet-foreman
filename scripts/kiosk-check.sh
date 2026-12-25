#!/bin/bash
# =============================================================
# Example Co Kiosk - Health Check
# Usage: bash kiosk-check.sh
# Flags the known silent-failure causes: /opt/qz-tray owned by
# root or jar not executable (QZ Tray hangs, never binds 8182).
# =============================================================
PASS="[OK]"; FAIL="[!!]"; WARN="[--]"

# Station type decides which checks apply:
#   kiosk     = x86 packing kiosk (openbox + lightdm, Chrome --kiosk, kiosk-watchdog)
#   pi        = Pi 5 packing kiosk (openbox + lightdm, Chromium via kiosk.sh, qz-watchdog)
#   receiving = receiving desktop (GNOME/gdm3, normal Chrome, qz-watchdog)
if [ "$(uname -m)" = "aarch64" ]; then TYPE=pi
elif [ -f /home/ubuntu/.config/autostart/qz-watchdog.desktop ]; then TYPE=receiving
else TYPE=kiosk; fi

echo "=================================================="
echo "  KIOSK HEALTH CHECK — $(hostname)   $(date)"
echo "=================================================="

echo "-- SYSTEM --"
echo "OS:     $(lsb_release -ds 2>/dev/null || grep PRETTY_NAME /etc/os-release | cut -d'\"' -f2)"
echo "Arch:   $(uname -m)   Type: $TYPE"
echo "Uptime: $(uptime -p)"
echo "IP:     $(hostname -I | awk '{print $1}')"

echo "-- QZ TRAY INSTALL --"
if [ -d /opt/qz-tray ]; then
  echo "$PASS proper install at /opt/qz-tray"
  OWNER=$(stat -c '%U' /opt/qz-tray)
  [ "$OWNER" = "root" ] && echo "$FAIL owned by root — WILL HANG (chown -R ubuntu:ubuntu /opt/qz-tray)" || echo "$PASS owned by $OWNER"
  [ -x /opt/qz-tray/qz-tray.jar ] && echo "$PASS jar executable" || echo "$FAIL jar NOT executable — WILL HANG (chmod 755)"
  [ -d /opt/qz-tray/runtime ] && echo "$PASS bundled runtime present" || echo "$FAIL no bundled runtime"
else
  echo "$FAIL NO /opt/qz-tray — raw jar method (UNSTABLE)"
fi

echo "-- QZ TRAY RUNTIME --"
pgrep -f qz-tray.jar >/dev/null && echo "$PASS QZ Tray running" || echo "$FAIL QZ Tray NOT running"
ss -tlnp 2>/dev/null | grep -qE ":8181|:8182" && echo "$PASS listening on 8181/8182" || echo "$FAIL not listening on 8181/8182"

echo "-- DEPENDENCIES --"
[ -x /usr/local/bin/gconftool-2 ] && echo "$PASS gconftool-2 stub" || echo "$WARN gconftool-2 stub missing"
if [ "$TYPE" != receiving ]; then   # GNOME has its own tray
  pgrep trayer >/dev/null && echo "$PASS trayer running" || echo "$WARN trayer not running"
fi

echo "-- PRINTER --"
lsusb 2>/dev/null | grep -qi zebra && echo "$PASS Zebra on USB" || echo "$FAIL no Zebra on USB"
if lpstat -p 2>/dev/null | grep -q "Pack Printer"; then
  lpstat -p "Pack Printer" 2>/dev/null | grep -qi disabled && echo "$FAIL Pack Printer disabled (cupsenable \"Pack Printer\")" || echo "$PASS Pack Printer enabled"
else
  echo "$FAIL Pack Printer not configured"
fi
CONF=$(sudo grep -i DeviceURI /etc/cups/printers.conf 2>/dev/null | grep -oP 'serial=\K[^&\s]+')
LIVE=""   # read from USB sysfs (Zebra vendor 0a5f): lpinfo floods the CUPS log
for d in /sys/bus/usb/devices/*; do
  [ "$(cat "$d/idVendor" 2>/dev/null)" = "0a5f" ] && [ -r "$d/serial" ] && { LIVE=$(cat "$d/serial"); break; }
done
if [ -n "$CONF" ] && [ -n "$LIVE" ]; then
  [ "$CONF" = "$LIVE" ] && echo "$PASS serial matches ($LIVE)" || echo "$FAIL serial mismatch conf:$CONF live:$LIVE"
fi

echo "-- BROWSER --"
case $TYPE in
  kiosk)     pgrep -f "chrome.*kiosk" >/dev/null && echo "$PASS Chrome kiosk running" || echo "$FAIL no Chrome kiosk" ;;
  pi)        pgrep -f "chromium.*--app=" >/dev/null && echo "$PASS Chromium kiosk running" || echo "$FAIL no Chromium kiosk"
             pgrep -f kiosk.sh >/dev/null && echo "$PASS kiosk.sh restart loop" || echo "$WARN kiosk.sh not running" ;;
  receiving) pgrep -f "chrome" >/dev/null && echo "$PASS Chrome running" || echo "$WARN Chrome not open" ;;
esac

echo "-- WATCHDOGS --"
QZN=$(pgrep -fc qz-tray.jar)
[ "$QZN" -le 1 ] && echo "$PASS single QZ Tray instance" || echo "$FAIL $QZN QZ Tray instances (duplicate launch)"
if [ "$TYPE" = kiosk ]; then
  pgrep -f kiosk-watchdog >/dev/null && echo "$PASS kiosk-watchdog running" || echo "$FAIL kiosk-watchdog not running"
else
  pgrep -f qz-watchdog >/dev/null && echo "$PASS qz-watchdog running" || echo "$FAIL qz-watchdog not running (QZ will not restart if it dies)"
fi
crontab -l 2>/dev/null | grep -q printer-watchdog && echo "$PASS printer-watchdog cron" || echo "$WARN no printer-watchdog cron"
crontab -l 2>/dev/null | grep -q qz-probe && echo "$PASS qz-probe cron" || echo "$WARN no qz-probe cron"
[ "$(systemctl is-enabled cups-browsed 2>/dev/null)" = "masked" ] && echo "$PASS cups-browsed masked" || echo "$FAIL cups-browsed not masked (creates duplicate Zebra queues)"

echo "-- DISPLAY MANAGER --"
if [ "$TYPE" = receiving ]; then
  systemctl is-active gdm3 &>/dev/null && echo "$PASS gdm3 active" || echo "$WARN gdm3 not active"
else
  systemctl is-active lightdm &>/dev/null && echo "$PASS lightdm active" || echo "$WARN lightdm not active"
  systemctl is-enabled gdm3 &>/dev/null && echo "$WARN gdm3 still enabled" || echo "$PASS gdm3 masked"
fi

echo "-- REMOTE MGMT --"
(systemctl is-active meshagent &>/dev/null || pgrep -f meshagent >/dev/null) && echo "$PASS MeshCentral agent" || echo "$WARN MeshCentral not running"
echo "=================================================="
