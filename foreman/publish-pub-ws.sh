#!/bin/bash
# =============================================================
# Example Co - Publish this repo to Foreman
#
# RUN ON: Foreman VM 10.0.50.97      USER: root
# USAGE:  cd /root/Foreman_Deploy_Packing && git pull
#         bash foreman/publish-pub-ws.sh
#
# What it does:
#   1. Copies scripts/*.sh to /var/www/html/pub/ws/  (= http://10.0.50.97/pub/ws/)
#   2. Copies the x86 cloud-inits to /root/ws/kiosk.yaml + receiving.yaml
#      and reruns /root/ws-setup.sh (admin script B) so the Foreman
#      "Workstation autoinstall user-data" template picks them up.
#   3. Checks that every file the cloud-inits download is served.
#
# Files NOT in git (binaries, add them to /var/www/html/pub/ws/ once):
#   qz-tray.jar, qz-tray-2.2.6-arm64.run (or qz-tray-arm64.tar.gz),
#   install-chinese-fonts.sh, fonts/{Msung.FNT,Msung24BitMapGB2312.FNT,GB.ZSU,Test-UTF8.txt},
#   monitoring/node_exporter-1.8.2.linux-amd64.tar.gz,
#   ubuntu/noble-live-amd64/casper/{vmlinuz,initrd} + noble-live-amd64.iso,
#   pi/ubuntu-pi-arm64.img.xz
# =============================================================
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
PUB=/var/www/html/pub/ws
URL=http://10.0.50.97/pub/ws

[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }
mkdir -p "$PUB/fonts" "$PUB/monitoring"

echo "== 1. scripts -> $PUB"
for f in "$REPO"/scripts/*.sh; do
  install -m 755 "$f" "$PUB/"
  echo "   $(basename "$f")"
done
install -m 644 "$REPO/config/fleet-console.pub" "$PUB/fleet-console.pub"
install -m 644 "$REPO/config/it-laptop.pub" "$PUB/it-laptop.pub"   # IT laptop public key for new stations
install -m 644 "$REPO/config/90-example-dns.conf" "$PUB/90-example-dns.conf"   # split DNS (station-dns.sh)
install -m 644 "$REPO/config/alloy/station.alloy" "$PUB/station.alloy"         # Alloy config (install-alloy.sh)   # Fleet Console key (public), locked to fleet-action on stations
echo "   fleet-console.pub"

echo "== 2. x86 cloud-init -> /root/ws + Foreman template"
mkdir -p /root/ws
cp "$REPO/cloud-init/packing-kiosk-x86.yaml"     /root/ws/kiosk.yaml
cp "$REPO/cloud-init/receiving-desktop-x86.yaml" /root/ws/receiving.yaml
if [ -s /root/ws-setup.sh ]; then
  bash /root/ws-setup.sh >/tmp/ws-setup.log 2>&1 && echo "   template rebuilt (log /tmp/ws-setup.log)" \
    || echo "   !! ws-setup.sh failed - see /tmp/ws-setup.log"
else
  echo "   !! /root/ws-setup.sh (admin script B) not found - template NOT rebuilt"
fi
echo "   Pi template: run foreman/pi5-update-template.sh separately"

chmod -R a+rX "$PUB"

echo "== 3. served?"
miss=0
for f in qz-tray.jar change-printer.sh printer-watchdog.sh kiosk-check.sh qz-probe.sh \
         kiosk-watchdog.sh qz-watchdog.sh install-chinese-fonts.sh kiosk-metrics.sh update-policy.sh \
         kiosk-clean-profile.sh kiosk-shift-reset.sh fleet-action.sh station-doctor.sh fleet-console.pub it-laptop.pub 90-example-dns.conf station.alloy \
         install-kiosk-metrics.sh install-alloy.sh install-wazuh-agent.sh \
         fonts/Msung.FNT fonts/Msung24BitMapGB2312.FNT fonts/GB.ZSU fonts/Test-UTF8.txt; do
  if curl -fsI "$URL/$f" >/dev/null; then echo "   OK   $f"; else echo "   MISS $f"; miss=1; fi
done
for f in qz-tray-2.2.6-arm64.run qz-tray-arm64.tar.gz; do
  curl -fsI "$URL/$f" >/dev/null && echo "   OK   $f (Pi)"
done
[ $miss -eq 0 ] && echo "All x86 deploy files served from $URL" || echo "Fix the MISS lines before building a machine."
