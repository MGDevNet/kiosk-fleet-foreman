#!/bin/bash
# =============================================================
# Example Co - Kiosk metrics for Prometheus (node_exporter textfile)
# Runs as root every 30s from kiosk-metrics.timer.
# Output: /var/lib/node_exporter/textfile/kiosk.prom
# Tested on WS-Pack-DRY01 (10.0.70.46) 2026-10-20; sysfs serial + new swap pattern 2026-11-14.
# Served by Foreman at http://10.0.50.97/pub/ws/kiosk-metrics.sh
# =============================================================
OUT_DIR=/var/lib/node_exporter/textfile
OUT="$OUT_DIR/kiosk.prom"
PRINTER="Pack Printer"
KIOSK_URL="http://packing.example.com"
QZ_PORT=8182

ok() { if "$@" >/dev/null 2>&1; then echo 1; else echo 0; fi; }

chrome=$(ok pgrep -f "chrome.*--kiosk")
qz_proc=$(ok pgrep -f qz-tray.jar)
qz_port=$(ok bash -c "ss -tln | grep -q ':$QZ_PORT '")
watchdog=$(ok pgrep -f kiosk-watchdog.sh)
lightdm=$(ok systemctl is-active lightdm)
mesh=$( (systemctl is-active meshagent || pgrep -f meshagent) >/dev/null 2>&1 && echo 1 || echo 0)

# Printer
usb=$(ok bash -c "lsusb | grep -qi zebra")
if lpstat -p "$PRINTER" >/dev/null 2>&1; then
  configured=1
  lpstat -p "$PRINTER" 2>/dev/null | grep -qi disabled && enabled=0 || enabled=1
else
  configured=0; enabled=0
fi
queue=$(lpstat -o "$PRINTER" 2>/dev/null | wc -l)
CONF=$(grep -i DeviceURI /etc/cups/printers.conf 2>/dev/null | grep -oP 'serial=\K[^&\s]+')
# Serial from USB sysfs (Zebra vendor 0a5f). Not `lpinfo -v`: every call makes CUPS run all
# backends/drivers (thousands of junk error_log lines per shift) and re-probe the USB printer.
LIVE=""
for d in /sys/bus/usb/devices/*; do
  [ "$(cat "$d/idVendor" 2>/dev/null)" = "0a5f" ] && [ -r "$d/serial" ] && { LIVE=$(cat "$d/serial"); break; }
done
[ -n "$CONF" ] && [ "$CONF" = "$LIVE" ] && serial_ok=1 || serial_ok=0

# Watchdog activity (journal)
r_chrome=$(journalctl -t kiosk-watchdog --since "1 hour ago" -o cat --no-pager 2>/dev/null | grep -c "Chrome down")
r_qz=$(journalctl -t kiosk-watchdog --since "1 hour ago" -o cat --no-pager 2>/dev/null | grep -c "QZ Tray down")
swaps=$(journalctl --since "24 hours ago" -o cat --no-pager --grep "Printer watchdog: (serial changed|Pack Printer serial .* reconfiguring)" 2>/dev/null | wc -l)

# Packing web app reachability
read -r code rtime <<< "$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 5 "$KIOSK_URL")"
code=${code:-0}; rtime=${rtime:-0}
[ "$code" -ge 200 ] 2>/dev/null && [ "$code" -lt 400 ] && web=1 || web=0

TMP=$(mktemp "$OUT_DIR/.kiosk.prom.XXXXXX")
cat > "$TMP" << PROM
# HELP kiosk_chrome_up Chrome kiosk process running
# TYPE kiosk_chrome_up gauge
kiosk_chrome_up $chrome
# HELP kiosk_qz_process_up QZ Tray process running
# TYPE kiosk_qz_process_up gauge
kiosk_qz_process_up $qz_proc
# HELP kiosk_qz_port_up QZ Tray listening on 8182
# TYPE kiosk_qz_port_up gauge
kiosk_qz_port_up $qz_port
# HELP kiosk_watchdog_running kiosk-watchdog.sh running
# TYPE kiosk_watchdog_running gauge
kiosk_watchdog_running $watchdog
# HELP kiosk_watchdog_restarts_1h Relaunches by kiosk-watchdog in the last hour
# TYPE kiosk_watchdog_restarts_1h gauge
kiosk_watchdog_restarts_1h{component="chrome"} ${r_chrome:-0}
kiosk_watchdog_restarts_1h{component="qz_tray"} ${r_qz:-0}
# HELP kiosk_printer_usb_present Zebra printer detected on USB
# TYPE kiosk_printer_usb_present gauge
kiosk_printer_usb_present $usb
# HELP kiosk_printer_configured Pack Printer exists in CUPS
# TYPE kiosk_printer_configured gauge
kiosk_printer_configured $configured
# HELP kiosk_printer_enabled Pack Printer enabled (not disabled)
# TYPE kiosk_printer_enabled gauge
kiosk_printer_enabled $enabled
# HELP kiosk_printer_serial_match printers.conf serial equals connected Zebra serial
# TYPE kiosk_printer_serial_match gauge
kiosk_printer_serial_match $serial_ok
# HELP kiosk_printer_queue_jobs Jobs waiting in the Pack Printer queue
# TYPE kiosk_printer_queue_jobs gauge
kiosk_printer_queue_jobs ${queue:-0}
# HELP kiosk_printer_swaps_24h Printer reconfigurations by printer-watchdog in 24h
# TYPE kiosk_printer_swaps_24h gauge
kiosk_printer_swaps_24h ${swaps:-0}
# HELP kiosk_web_up packing.example.com reachable (HTTP 2xx/3xx)
# TYPE kiosk_web_up gauge
kiosk_web_up $web
# HELP kiosk_web_http_code Last HTTP status code from packing.example.com
# TYPE kiosk_web_http_code gauge
kiosk_web_http_code $code
# HELP kiosk_web_response_seconds Response time of packing.example.com
# TYPE kiosk_web_response_seconds gauge
kiosk_web_response_seconds $rtime
# HELP kiosk_meshagent_up MeshCentral agent running
# TYPE kiosk_meshagent_up gauge
kiosk_meshagent_up $mesh
# HELP kiosk_lightdm_up LightDM display manager active
# TYPE kiosk_lightdm_up gauge
kiosk_lightdm_up $lightdm
# HELP kiosk_metrics_last_run_timestamp_seconds Last run of kiosk-metrics.sh
# TYPE kiosk_metrics_last_run_timestamp_seconds gauge
kiosk_metrics_last_run_timestamp_seconds $(date +%s)
PROM
chmod 644 "$TMP"
mv -f "$TMP" "$OUT"
