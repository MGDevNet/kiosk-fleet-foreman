#!/bin/bash
# =============================================================
# Bring an EXISTING x86 packing kiosk to the current cloud-init standard
# (what a fresh Foreman install gets). Run from WSL in ~/vscode/Foreman_deploy_packing.
# NEEDS IT'S APPROVAL for apply/rollback. Rollout plan: knowledge/station-standard-2026-11.md
#
#   bash scripts/deploy-station-standard.sh check    HOST..   # read-only: show what would change
#   bash scripts/deploy-station-standard.sh apply    HOST..   # back up + install
#   bash scripts/deploy-station-standard.sh rollback HOST..   # restore the backup
#
# apply, per station (x86 kiosks only; refuses Pi/receiving):
#   1. backup ~/backup-<date>/ : the 7 scripts, crontab, xdg qz-tray.desktop
#   2. scripts installed by atomic rename (running watchdogs keep their old copy
#      until the next reboot -> nothing is restarted, safe outside the shift)
#   3. printer-watchdog --check gate: aborts if it would reconfigure the printer
#   4. cups-browsed disabled+masked, xdg QZ autostart removed,
#      systemd-networkd-wait-online masked, qz-probe cron added
# Does NOT touch CUPS config, the queue, or printer speed/darkness.
# QZ single-instance + faster boot take effect at the station's next reboot.
# =============================================================
set -u
cd "$(dirname "$0")/.."
SCRIPTS="printer-watchdog.sh change-printer.sh kiosk-watchdog.sh qz-probe.sh kiosk-check.sh install-chinese-fonts.sh change-speed.sh"
TAG=$(date +%Y%m%d)
SSH="ssh -o BatchMode=yes -o ConnectTimeout=6"

state() {  # print the station's current state vs the repo
  local h=$1
  local want; want=$(for f in $SCRIPTS; do echo -n "$f=$(md5sum < scripts/$f | cut -c1-8) "; done)
  $SSH "$h" "WANT='$want'; S='$SCRIPTS'"'
    [ "$(uname -m)" = x86_64 ] && [ ! -f ~/.config/autostart/qz-watchdog.desktop ] || { echo "  NOT an x86 kiosk - skip"; exit 3; }
    n=0; for kv in $WANT; do f=${kv%%=*}; w=${kv#*=}; h=$( [ -f ~/$f ] && md5sum < ~/$f | cut -c1-8 || echo missing)
      [ "$h" = "$w" ] || { echo "  script  $f: $h -> $w"; n=$((n+1)); }; done
    [ -f /etc/xdg/autostart/qz-tray.desktop ] && { echo "  remove  /etc/xdg/autostart/qz-tray.desktop (2nd QZ at boot)"; n=$((n+1)); }
    [ "$(systemctl is-enabled cups-browsed 2>&1)" = masked ] || { echo "  mask    cups-browsed (now $(systemctl is-active cups-browsed)/$(systemctl is-enabled cups-browsed 2>&1))"; n=$((n+1)); }
    [ "$(systemctl is-enabled systemd-networkd-wait-online 2>&1)" = masked ] || { echo "  mask    systemd-networkd-wait-online (+2 min boot)"; n=$((n+1)); }
    crontab -l 2>/dev/null | grep -q qz-probe || { echo "  cron    add qz-probe every minute"; n=$((n+1)); }
    echo "  now: QZ instances=$(pgrep -c -f "[q]z-tray.jar") queued=$(lpstat -o 2>/dev/null | wc -l) uptime=$(uptime -p | cut -c4-)"
    [ $n -eq 0 ] && echo "  UP TO DATE" || echo "  $n change(s)"' </dev/null
}

case "${1:-}" in
  check) shift; for h in "$@"; do echo "== $h"; state "$h"; done ;;

  apply) shift; for h in "$@"; do
    echo "== $h"
    state "$h" >/dev/null; [ $? -eq 3 ] && { echo "  not an x86 kiosk - skipped"; continue; }
    tar -C scripts -cf - $SCRIPTS | $SSH "$h" "TAG=$TAG; S='$SCRIPTS'"'
      set -e; B=~/backup-$TAG; mkdir -p $B ~/.stage-$TAG
      for f in $S; do [ -f ~/$f ] && cp -a ~/$f $B/ || true; done
      crontab -l > $B/crontab.txt 2>/dev/null || true
      [ -f /etc/xdg/autostart/qz-tray.desktop ] && cp -a /etc/xdg/autostart/qz-tray.desktop $B/ || true
      systemctl is-enabled cups-browsed > $B/cups-browsed.state 2>&1 || true
      systemctl is-enabled systemd-networkd-wait-online > $B/wait-online.state 2>&1 || true
      tar -C ~/.stage-$TAG -xf -
      for f in $S; do bash -n ~/.stage-$TAG/$f; done
      chmod 755 ~/.stage-$TAG/*.sh
      out=$(bash ~/.stage-$TAG/printer-watchdog.sh --check) || { echo "  ABORT: $out - nothing installed"; rm -rf ~/.stage-$TAG; exit 1; }
      for f in $S; do mv -f ~/.stage-$TAG/$f ~/$f; done; rmdir ~/.stage-$TAG
      sudo -n systemctl disable --now cups-browsed >/dev/null 2>&1 || true
      sudo -n systemctl mask cups-browsed >/dev/null 2>&1
      sudo -n rm -f /etc/xdg/autostart/qz-tray.desktop
      sudo -n systemctl mask systemd-networkd-wait-online.service >/dev/null 2>&1
      crontab -l 2>/dev/null | grep -q qz-probe || (crontab -l 2>/dev/null; echo "* * * * * /home/ubuntu/qz-probe.sh") | crontab -
      logger "deploy-station-standard: applied (backup $B); QZ fix + boot fix active at next reboot"
      echo "  applied, backup $B | $out"'
    state "$h" | tail -2
  done ;;

  rollback) shift; for h in "$@"; do
    echo "== rollback $h"
    $SSH "$h" "TAG=$TAG; S='$SCRIPTS'"'
      B=$(ls -d ~/backup-* 2>/dev/null | sort | tail -1); [ -n "$B" ] || { echo "  no backup found"; exit 1; }
      for f in $S; do [ -f $B/$f ] && cp -a $B/$f ~/$f; done
      [ -f $B/crontab.txt ] && crontab $B/crontab.txt
      [ -f $B/qz-tray.desktop ] && sudo -n cp -a $B/qz-tray.desktop /etc/xdg/autostart/
      grep -q masked $B/wait-online.state 2>/dev/null || sudo -n systemctl unmask systemd-networkd-wait-online.service
      grep -q masked $B/cups-browsed.state 2>/dev/null || { sudo -n systemctl unmask cups-browsed; grep -q enabled $B/cups-browsed.state && sudo -n systemctl enable --now cups-browsed; }
      logger "deploy-station-standard: rolled back from $B"; echo "  restored from $B"' </dev/null
  done ;;

  *) sed -n 3,20p "$0"; exit 1 ;;
esac
