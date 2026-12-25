#!/bin/bash
# =============================================================
# Example Co - Change Zebra Printer Script
# Usage: sudo bash change-printer.sh
# Run after physically swapping the Zebra printer.
# =============================================================
set -e
echo "=== Zebra Printer Swap Script ==="

# Optional: the serial the printer-watchdog saw on USB. Right after a swap,
# CUPS can take ~1 min to list the new printer; wait for it (up to 90 s)
# instead of failing, and pick the URI with that serial.
WANT_SERIAL="${1:-}"
echo "Detecting Zebra printer${WANT_SERIAL:+ (serial $WANT_SERIAL)}..."
ZEBRA_URI=""
for i in $(seq 1 18); do
  ZEBRA_URI=$(sudo lpinfo -v 2>/dev/null | grep -i zebra | awk '{print $2}' | grep -F "${WANT_SERIAL}" | head -1)
  [ -n "$ZEBRA_URI" ] && break
  sleep 5
done
if [ -z "$ZEBRA_URI" ]; then
  echo "ERROR: No Zebra printer detected. Check USB connection and power."
  logger "change-printer: CUPS did not list Zebra ${WANT_SERIAL:-printer} after 90 s - nothing changed"
  exit 1
fi
echo "Found: $ZEBRA_URI"

echo "Updating CUPS config..."
sudo systemctl stop cups
sudo tee /etc/cups/printers.conf << PRINTERS
<DefaultPrinter Pack Printer>
Info Pack Printer
DeviceURI $ZEBRA_URI
State Idle
StateTime 0
Type 8
Accepting Yes
Shared No
JobSheets none none
QuotaPeriod 0
PageLimit 0
KLimit 0
OpPolicy default
ErrorPolicy stop-printer
</DefaultPrinter>
PRINTERS
sudo systemctl start cups
sleep 3

# ZPL label config: 4x2 in, thermal transfer.
# Example Co standard for every station (ZD421 203 dpi max = 6 ips):
#   speed 6, darkness 23 - saved in the printer with setvar so it survives power cycles.
#   install-chinese-fonts.sh and change-speed.sh set the same values; keep all three in sync.
PRINT_SPEED=6
PRINT_TONE=23
echo "Configuring label settings (speed $PRINT_SPEED, darkness $PRINT_TONE)..."
printf '^XA\n^PW812\n^LL406\n^MNY\n^MTT\n^PR%s\n^LH0,0\n^PON\n^XZ' "$PRINT_SPEED" | lp -d "Pack Printer" -o raw
sleep 2
printf '! U1 setvar "media.speed" "%s"\r\n' "$PRINT_SPEED" | lp -d "Pack Printer" -o raw -
sleep 2
printf '! U1 setvar "print.tone" "%s"\r\n' "$PRINT_TONE" | lp -d "Pack Printer" -o raw -
sleep 2

echo "Printing test label..."
printf '^XA^FO50,50^ADN,36,20^FDPack Printer OK^FS^XZ' | lp -d "Pack Printer" -o raw
echo "=== Done! Printer is ready. ==="
