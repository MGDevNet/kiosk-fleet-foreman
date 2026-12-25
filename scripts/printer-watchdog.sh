#!/bin/bash
# =============================================================
# Example Co - Printer Watchdog
# Runs every 30s via cron (as ubuntu). Reconfigures when:
#   - the connected Zebra's USB serial differs from printers.conf, or
#   - "Pack Printer" does not exist (e.g. CUPS auto-created its own
#     queue for the Zebra with the same serial).
# After reconfiguring, reloads the Chinese fonts into the printer.
#
# The connected serial is read from USB sysfs (Zebra vendor 0a5f),
# NOT from `lpinfo -v`: lpinfo makes cupsd run every backend and scan
# every driver, which logged ~4,400 useless errors per station per day
# (cups-brf / "Bad driver information file"). sysfs is free and gives
# the same iSerialNumber that CUPS puts in the usb:// URI.
#
# NOTE: needs sudo to read printers.conf (root-only).
# =============================================================

# One run at a time: a reconfigure (CUPS restart + fonts) can outlast the
# 30-second cron interval.
exec 9>/tmp/printer-watchdog.lock
flock -n 9 || exit 0

CURRENT_SERIAL=""
for d in /sys/bus/usb/devices/*; do
  if [ "$(cat "$d/idVendor" 2>/dev/null)" = "0a5f" ] && [ -r "$d/serial" ]; then
    CURRENT_SERIAL=$(cat "$d/serial"); break
  fi
done

[ -z "$CURRENT_SERIAL" ] && exit 0

CONFIGURED_SERIAL=$(sudo grep -A10 -E '<(Default)?Printer Pack Printer>' /etc/cups/printers.conf 2>/dev/null | grep -oP 'serial=\K[^&\s]+' | head -1)

if [ "$CURRENT_SERIAL" != "$CONFIGURED_SERIAL" ]; then
  [ "$1" = "--check" ] && { echo "WOULD RECONFIGURE: '${CONFIGURED_SERIAL:-missing}' -> '$CURRENT_SERIAL'"; exit 1; }
  logger "Printer watchdog: Pack Printer serial '${CONFIGURED_SERIAL:-missing}' != connected '$CURRENT_SERIAL' - reconfiguring"
  if sudo bash /home/ubuntu/change-printer.sh "$CURRENT_SERIAL"; then
    [ -x /home/ubuntu/install-chinese-fonts.sh ] && sudo bash /home/ubuntu/install-chinese-fonts.sh
  else
    logger "Printer watchdog: change-printer failed (rc=$?) - will retry on the next run"
  fi
fi
[ "$1" = "--check" ] && echo "OK: serial $CURRENT_SERIAL matches"
exit 0
