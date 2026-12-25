#!/bin/bash
# =============================================================
# Example Co - put a packing kiosk on the fleet's pinned Google Chrome
# Run from WSL:  bash scripts/chrome-update.sh check|apply|rollback HOST [VERSION]
#   check     read-only: installed version, hold, repo state, target served by Foreman
#   apply     outside the shift only. Saves the CURRENT Chrome as a .deb on the station
#             (~/backup-chrome/, dpkg-repack) for rollback, installs the pinned .deb from
#             Foreman (sha256 checked), keeps it held, keeps Google's repo off, restarts
#             only the kiosk on a clean profile (kiosk-shift-reset --force).
#   rollback  reinstall the saved .deb (--allow-downgrades), hold, restart the kiosk.
# Default VERSION = the pin below. Never touches CUPS, QZ or the printer.
# =============================================================
set -u
PIN=${3:-159.0.8154.112-1}
ACTION=${1:-}; HOST=${2:-}
[ -n "$ACTION" ] && [ -n "$HOST" ] || { echo "usage: $0 check|apply|rollback HOST [VERSION]"; exit 1; }
URL=http://10.0.50.97/pub/ws/chrome/google-chrome-stable_${PIN}_amd64.deb
if [ "$ACTION" != check ]; then
  h=$(TZ=America/New_York date +%-H); if [ "$h" -ge 16 ] || [ "$h" -lt 3 ]; then echo "REFUSED: inside the shift (4 PM-3 AM ET)"; exit 1; fi
fi
ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" "sudo -n bash -s -- '$ACTION' '$PIN' '$URL'" <<'REMOTE'
ACTION=$1; PIN=$2; URL=$3
say() { echo "[$(hostname)] $*"; logger -t chrome-update "$*"; }
cur=$(dpkg-query -W -f='${Version}' google-chrome-stable 2>/dev/null)
BK=/home/ubuntu/backup-chrome; DEFAULTS=/etc/default/google-chrome
# Restart Chrome on the new binary. kiosk-shift-reset refuses if the running watchdog is older than its script
# (2026-12-24: the rollout had just replaced it), so restart a stale watchdog first, then verify the RUNNING Chrome.
restart_kiosk() {
  wd=$(pgrep -o -f '^/bin/bash /home/ubuntu/kiosk-watchdog.sh')
  if [ -z "$wd" ] || [ $(( $(date +%s) - $(ps -o etimes= -p "$wd") )) -lt "$(stat -c %Y /home/ubuntu/kiosk-watchdog.sh)" ]; then
    [ -n "$wd" ] && kill "$wd"; sleep 1
    sudo -u ubuntu XDG_RUNTIME_DIR=/run/user/$(id -u ubuntu) DISPLAY=:0 setsid nohup /bin/bash /home/ubuntu/kiosk-watchdog.sh >/dev/null 2>&1 </dev/null &
    say "kiosk-watchdog restarted (was stale)"; sleep 8
  fi
  sudo -u ubuntu /home/ubuntu/kiosk-shift-reset.sh --force >/dev/null 2>&1; rc=$?
  for i in $(seq 24); do p=$(ps -C chrome -o pid= --sort=start_time | head -1 | tr -d ' '); [ -n "$p" ] && ! ls -l /proc/$p/exe | grep -q deleted && break; sleep 5; done
  if [ -n "$p" ] && ! ls -l /proc/$p/exe | grep -q deleted; then say "kiosk restarted, running Chrome = new binary (reset rc=$rc)"
  else say "FAIL: running Chrome is still the OLD binary or not running - reboot the station outside the shift"; exit 1; fi
}
case "$ACTION" in
check)
  say "installed: $cur  target: $PIN  held: $(apt-mark showhold | grep -c google-chrome-stable)"
  say "repo files: $(ls /etc/apt/sources.list.d/ | grep -i chrome | paste -sd' ')  defaults: $(cat $DEFAULTS 2>/dev/null | paste -sd' ')"
  say "target served: $(curl -s -o /dev/null -w '%{http_code}' -I $URL)  backups: $(ls $BK 2>/dev/null | paste -sd' ')"
  ;;
apply)
  [ "$cur" = "$PIN" ] && { say "already on $PIN"; exit 0; }
  install -d -o ubuntu -g ubuntu -m 700 $BK
  if [ ! -f "$BK/google-chrome-stable_${cur}_amd64.deb" ]; then
    command -v dpkg-repack >/dev/null || { apt-get -qq update >/dev/null 2>&1; DEBIAN_FRONTEND=noninteractive apt-get -y -qq install dpkg-repack >/dev/null 2>&1; }
    ( cd $BK && dpkg-repack google-chrome-stable >/dev/null 2>&1 ) || { say "FAIL: could not save current Chrome $cur for rollback - nothing changed"; exit 1; }
    say "saved current Chrome $cur -> $BK/$(ls -t $BK | head -1)"
  fi
  T=/tmp/chrome-$PIN.deb
  curl -sf -o $T "$URL" && curl -sf "$URL.sha256" | awk '{print $1"  '"$T"'"}' | sha256sum -c - >/dev/null || { say "FAIL: download/sha256 - nothing changed"; rm -f $T; exit 1; }
  # keep Google's repo off for good (the .deb's cron.daily re-adds it unless told not to)
  printf 'repo_add_once="false"\nrepo_reenable_on_distupgrade="false"\n' > $DEFAULTS
  apt-mark unhold google-chrome-stable >/dev/null
  DEBIAN_FRONTEND=noninteractive dpkg -i $T >/dev/null 2>&1 || { DEBIAN_FRONTEND=noninteractive apt-get -y -qq -f install >/dev/null 2>&1; }
  apt-mark hold google-chrome-stable >/dev/null; rm -f $T
  for f in /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/google-chrome.sources; do [ -f "$f" ] && mv -f "$f" "$f.disabled"; done
  new=$(dpkg-query -W -f='${Version}' google-chrome-stable)
  [ "$new" = "$PIN" ] || { say "FAIL: installed version is $new, expected $PIN - run rollback"; exit 1; }
  say "Chrome $cur -> $new (held, repo off)"
  restart_kiosk
  ;;
rollback)
  d=$(ls -t $BK/google-chrome-stable_*_amd64.deb 2>/dev/null | grep -v "_${PIN}_" | head -1)
  [ -n "$d" ] || { say "FAIL: no saved Chrome .deb in $BK"; exit 1; }
  apt-mark unhold google-chrome-stable >/dev/null
  DEBIAN_FRONTEND=noninteractive dpkg -i --force-downgrade "$d" >/dev/null 2>&1
  apt-mark hold google-chrome-stable >/dev/null
  for f in /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/google-chrome.sources; do [ -f "$f" ] && mv -f "$f" "$f.disabled"; done
  say "rolled back to $(dpkg-query -W -f='${Version}' google-chrome-stable) from $d"
  restart_kiosk
  ;;
*) echo "unknown action"; exit 1;;
esac
REMOTE
