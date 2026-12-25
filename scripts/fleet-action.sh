#!/bin/bash
# =============================================================
# fleet-action - the ONLY commands the Fleet Console can run on a packing station.
# Installed as /usr/local/sbin/fleet-action (root:root 755). The console's SSH key is restricted in
# ~ubuntu/.ssh/authorized_keys to:  command="sudo -n /usr/local/sbin/fleet-action \"$SSH_ORIGINAL_COMMAND\"",restrict
# so the key cannot open a shell or run anything else. Every call is logged (journal tag fleet-action).
#
#   status          read-only summary (printer, queue, chrome, qz)
#   test_label      print one small test label on "Pack Printer"
#   printer_enable  cupsenable + cupsaccept "Pack Printer"
#   clear_queue     cancel all jobs in "Pack Printer"
#   restart_qz      stop QZ Tray; kiosk-watchdog starts it again (~10 s)
#   clean_chrome    end-of-shift clean now (logs the packer out!), Chrome reopens on the WMS login
#   reboot          reboot the station in 1 minute
#   netboot         reboot ONCE into network boot (UEFI IPv4 PXE) to rebuild from Foreman. Needs the port on VLAN 50
#                   and Build ON in Foreman; otherwise Foreman's menu just boots the local disk again.
# FLEET_ACTION_TEST=1 only prints what it would do (used to test the console end to end).
# =============================================================
set -u
ACTION="${1:-}"; ACTION="${ACTION%% *}"
Q="Pack Printer"
T=${FLEET_ACTION_TEST:-0}
log() { logger -t fleet-action "$ACTION: $*"; echo "$*"; }
run() { if [ "$T" = 1 ]; then echo "[test] $*"; else "$@"; fi; }
case "$ACTION" in
  status)
    echo "host=$(hostname)"
    echo "printer=$(lpstat -p "$Q" 2>/dev/null | head -1 | grep -oE 'idle|printing|disabled|stopped')"
    echo "queue=$(lpstat -o "$Q" 2>/dev/null | wc -l)"
    echo "zebra_usb=$(lsusb 2>/dev/null | grep -ci zebra)"
    echo "chrome=$(pgrep -fc '^/opt/google/chrome/chrome --kiosk')"
    echo "qz_8182=$(ss -ltn 2>/dev/null | grep -c ':8182 ')"
    exit 0 ;;
  test_label)
    lsusb | grep -qi zebra || [ "$T" = 1 ] || { log "FAIL: Zebra not on USB"; exit 3; }
    ZPL="^XA^CF0,30^FO30,30^FDFleet Console test^FS^CF0,24^FO30,75^FD$(hostname) $(date '+%m-%d %H:%M')^FS^XZ"
    if [ "$T" = 1 ]; then echo "[test] lp -d '$Q' -o raw <ZPL>"; else printf '%s' "$ZPL" | lp -d "$Q" -o raw >/dev/null || { log "FAIL: lp"; exit 4; }; fi
    log "test label sent" ;;
  printer_enable)
    run cupsenable "$Q"; run cupsaccept "$Q"
    log "queue enabled: $(lpstat -p "$Q" 2>/dev/null | head -1 | cut -c1-80)" ;;
  clear_queue)
    n=$(lpstat -o "$Q" 2>/dev/null | wc -l); run cancel -a "$Q"
    log "cancelled $n job(s)" ;;
  restart_qz)
    pids=$(pgrep -f 'java -Xms512m.*qz' | tr '\n' ' ')
    [ -n "$pids" ] && run kill $pids
    log "QZ stopped ($pids); kiosk-watchdog restarts it" ;;
  clean_chrome)
    if [ "$T" = 1 ]; then echo "[test] sudo -u ubuntu /home/ubuntu/kiosk-shift-reset.sh --force"; else
      sudo -u ubuntu /home/ubuntu/kiosk-shift-reset.sh --force >/dev/null 2>&1; rc=$?; log "profile cleaned, Chrome restarted on WMS login (rc=$rc)"; exit $rc; fi
    log "profile clean (test)" ;;
  reboot)
    run shutdown -r +1 "Fleet Console reboot"
    log "reboot in 1 minute" ;;
  netboot)
    if [ -d /sys/firmware/efi ] && command -v efibootmgr >/dev/null; then
      id=$(efibootmgr | grep -iE 'IPv4|PXE|Network' | grep -viE 'IPv6|HTTP' | head -1 | grep -oE 'Boot[0-9A-F]{4}' | cut -c5-)
      [ -n "$id" ] || { log "FAIL: no IPv4 network boot entry in UEFI"; exit 5; }
      run efibootmgr -n "$id" >/dev/null && log "next boot = network ($id)"
    else
      log "no UEFI/efibootmgr (Pi?): plain reboot; the Pi bootloader tries the network first"
    fi
    run shutdown -r +1 "Fleet Console: network rebuild"
    log "rebooting into network boot in 1 minute" ;;
  *)
    logger -t fleet-action "REFUSED: '${1:-}'"; echo "refused: unknown action"; exit 2 ;;
esac
