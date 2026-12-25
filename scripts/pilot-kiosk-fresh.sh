#!/bin/bash
# =============================================================
# Example Co - "fresh WMS login + silent security updates" (2026-12-14)
# Run from WSL:  bash scripts/pilot-kiosk-fresh.sh check|apply|verify|rollback HOST
#   check    read-only: what apply would change
#   apply    backup (.bak-20261214 + ~/backup-20261214), install the kiosk
#            clean/reset scripts + new watchdog, end-of-shift timer, update
#            windows, needrestart list-only; restart ONLY the kiosk (watchdog +
#            Chrome, clean profile). Never touches CUPS config, the queue or QZ.
#   verify   tests (a)-(f) incl. ONE Zebra test label + screenshot to scratch
#   rollback restore everything from the backups (one command)
# Outside the shift only (shift 4 PM-3 AM ET). x86 packing kiosks only.
# =============================================================
set -u
ACTION=${1:-}; HOST=${2:-}
[ -n "$ACTION" ] && [ -n "$HOST" ] || { echo "usage: $0 check|apply|verify|rollback HOST"; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
TAG=20261214
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=8 "ubuntu@$HOST")
OUT=${PILOT_OUT:-/tmp/pilot-kiosk-fresh}; mkdir -p "$OUT"

case "$ACTION" in
check|apply|rollback) ;;
verify) ;;
*) echo "unknown action $ACTION"; exit 1;;
esac

if [ "$ACTION" = apply ]; then
  h=$(TZ=America/New_York date +%-H)
  if [ "$h" -ge 16 ] || [ "$h" -lt 3 ]; then echo "refusing: inside the shift (${h}h ET)"; exit 1; fi
  for f in kiosk-watchdog.sh kiosk-clean-profile.sh kiosk-shift-reset.sh; do
    bash -n "$HERE/$f" || { echo "syntax error in $f"; exit 1; }
  done
  scp -q -o BatchMode=yes "$HERE/kiosk-watchdog.sh" "$HERE/kiosk-clean-profile.sh" "$HERE/kiosk-shift-reset.sh" "ubuntu@$HOST:/tmp/" || exit 1
fi

"${SSH[@]}" "sudo -n bash -s -- $ACTION $TAG" <<'REMOTE'
set -u
ACTION=$1; TAG=$2
U=/home/ubuntu; BK=$U/backup-$TAG
SD=/etc/systemd/system
say(){ echo "[$(hostname)] $*"; }
as_u(){ sudo -u ubuntu env DISPLAY=:0 XAUTHORITY=$U/.Xauthority XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "$@"; }
main_wd(){ pgrep -o -f "^/bin/bash $U/kiosk-watchdog.sh"; }
restart_watchdog(){
  local pids; pids=$(pgrep -f "^/bin/bash $U/kiosk-watchdog.sh" | tr '\n' ' ')
  # main loop + its trayer subshell; Chrome, QZ Tray and trayer keep running
  [ -n "$pids" ] && { kill $pids; say "stopped kiosk-watchdog pids $pids (Chrome/QZ keep running)"; }
  sleep 1
  as_u setsid -f "$U/kiosk-watchdog.sh" </dev/null >/dev/null 2>&1
  sleep 2; say "kiosk-watchdog now pid $(main_wd)"
}
bak(){ [ -e "$1" ] && [ ! -e "$1.bak-$TAG" ] && cp -a "$1" "$1.bak-$TAG" && say "backup $1.bak-$TAG"; return 0; }

UPD_DESKTOP=/etc/xdg/autostart/update-notifier.desktop

case "$ACTION" in
check)
  say "watchdog hook: $(grep -c maybe_clean_profile $U/kiosk-watchdog.sh) (0 = old)"
  for f in kiosk-clean-profile.sh kiosk-shift-reset.sh; do say "$f: $([ -e $U/$f ] && echo present || echo missing)"; done
  for t in apt-daily apt-daily-upgrade logrotate; do say "$t.timer: $(systemctl show $t.timer -p TimersCalendar --value | head -c 120)"; done
  say "kiosk-shift-reset.timer: $(systemctl is-enabled kiosk-shift-reset.timer 2>&1)"
  say "needrestart restart mode: $(grep -h "nrconf{restart}" /etc/needrestart/conf.d/*.conf 2>/dev/null | grep -v '^#' || echo default)"
  say "update-notifier Hidden: $(grep -c '^Hidden=true' $UPD_DESKTOP 2>/dev/null); running: $(pgrep -c update-notifier)"
  say "release prompt: $(grep ^Prompt /etc/update-manager/release-upgrades)"
  say "chrome repo files: $(ls /etc/apt/sources.list.d/ | grep -i chrome | tr '\n' ' ')"
  say "holds: $(apt-mark showhold | tr '\n' ' ')"
  say "snap hold: $(snap refresh --time 2>/dev/null | grep ^hold || echo none)"
  say "chrome main started: $(ps -o lstart= -p $(pgrep -o -x chrome) 2>/dev/null)"
  say "WMS user live in Local Storage: see shift report (not read here)"
  ;;
apply)
  install -d -m 700 -o ubuntu -g ubuntu "$BK"
  # 0) one-time safety copy of the Chrome profile (station-local, 0600; delete after the pilot passes)
  [ -e "$BK/chrome-Default.tgz" ] || { tar -C $U/.config/google-chrome -czf "$BK/chrome-Default.tgz" Default 2>/dev/null; chown ubuntu:ubuntu "$BK/chrome-Default.tgz"; chmod 600 "$BK/chrome-Default.tgz"; say "profile safety copy $BK/chrome-Default.tgz ($(du -h $BK/chrome-Default.tgz | cut -f1))"; }
  # 1) kiosk scripts (atomic rename; running bash is not affected until restart)
  bak $U/kiosk-watchdog.sh
  for f in kiosk-watchdog.sh kiosk-clean-profile.sh kiosk-shift-reset.sh; do
    install -m 755 -o ubuntu -g ubuntu /tmp/$f $U/.$f.new && mv -f $U/.$f.new $U/$f && rm -f /tmp/$f
  done
  say "installed kiosk-watchdog.sh (clean hook), kiosk-clean-profile.sh, kiosk-shift-reset.sh"
  # 2) end-of-shift timer 03:30 ET, retry 04:30 ET (no catch-up: Persistent=false)
  cat > $SD/kiosk-shift-reset.service <<'EOF'
[Unit]
Description=Kiosk end-of-shift reset: close Chrome, clean profile, reopen WMS login
After=graphical.target
[Service]
Type=oneshot
User=ubuntu
ExecStart=/home/ubuntu/kiosk-shift-reset.sh
TimeoutStartSec=180
EOF
  cat > $SD/kiosk-shift-reset.timer <<'EOF'
[Unit]
Description=Kiosk end-of-shift reset 03:30 ET (retry 04:30 ET)
[Timer]
OnCalendar=*-*-* 03:30:00 America/New_York
OnCalendar=*-*-* 04:30:00 America/New_York
Persistent=false
AccuracySec=1min
[Install]
WantedBy=timers.target
EOF
  # 3) apt + logrotate windows (logrotate restarts CUPS via cups-daemon postrotate)
  for t in apt-daily apt-daily-upgrade logrotate; do install -d $SD/$t.timer.d; done
  printf '[Timer]\nOnCalendar=\nOnCalendar=*-*-* 03:40:00 America/New_York\nRandomizedDelaySec=10min\nPersistent=false\n' > $SD/apt-daily.timer.d/90-kiosk-window.conf
  printf '[Timer]\nOnCalendar=\nOnCalendar=*-*-* 04:10:00 America/New_York\nRandomizedDelaySec=20min\nPersistent=false\n' > $SD/apt-daily-upgrade.timer.d/90-kiosk-window.conf
  printf '[Timer]\nOnCalendar=\nOnCalendar=*-*-* 04:50:00 America/New_York\nRandomizedDelaySec=0\nPersistent=false\n' > $SD/logrotate.timer.d/90-kiosk-window.conf
  say "apt-daily 03:40-03:50 ET, apt-daily-upgrade 04:10-04:30 ET, logrotate 04:50 ET (was 00:00 UTC = 7 PM ET, mid-shift)"
  # 4) needrestart: list only, never restart services (cups, etc.) after an update
  install -d /etc/needrestart/conf.d
  printf '# kiosk %s: never restart services or prompt after updates\n$nrconf{restart} = '"'"'l'"'"';\n$nrconf{kernelhints} = 0;\n$nrconf{ucodehints} = 0;\n' "$TAG" > /etc/needrestart/conf.d/90-kiosk-no-restart.conf
  say "needrestart: list-only"
  # 5) pop-ups / prompts (only if not already compliant)
  if [ -f $UPD_DESKTOP ] && ! grep -q '^Hidden=true' $UPD_DESKTOP; then bak $UPD_DESKTOP; echo 'Hidden=true' >> $UPD_DESKTOP; say "update-notifier autostart hidden"; fi
  pgrep -x update-notifier >/dev/null && { pkill -x update-notifier; say "update-notifier stopped"; }
  if ! grep -q '^Prompt=never' /etc/update-manager/release-upgrades 2>/dev/null; then bak /etc/update-manager/release-upgrades; sed -i 's/^Prompt=.*/Prompt=never/' /etc/update-manager/release-upgrades; say "release prompt: never"; fi
  for f in /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/google-chrome.sources; do
    [ -f "$f" ] && { mv "$f" "$f.disabled"; echo "$f" >> $BK/chrome-repo-disabled; say "disabled $f"; }
  done
  snap refresh --time 2>/dev/null | grep -q '^hold: forever' || { snap refresh --hold >/dev/null 2>&1 && touch $BK/snap-held-by-pilot && say "snap refresh held"; }
  systemctl daemon-reload
  systemctl enable --now kiosk-shift-reset.timer >/dev/null 2>&1
  systemctl restart apt-daily.timer apt-daily-upgrade.timer logrotate.timer
  # 6) restart ONLY the kiosk: new watchdog, then end-of-shift reset now (--force)
  restart_watchdog
  sleep 12
  as_u $U/kiosk-shift-reset.sh --force; rc=$?
  say "kiosk-shift-reset --force rc=$rc"
  journalctl -t kiosk-shift-reset -t kiosk-clean -t kiosk-watchdog --since "-3 min" --no-pager -q | tail -8
  ;;
verify)
  P=$U/.config/google-chrome/Default
  say "(a) Chrome main started: $(ps -o lstart= -p $(pgrep -o -x chrome))"
  say "    profile: Cookies=$(du -h $P/Cookies 2>/dev/null | cut -f1) History=$(du -h $P/History 2>/dev/null | cut -f1) LocalStorage=$(du -sh "$P/Local Storage" 2>/dev/null | cut -f1)"
  python3 -I - <<'PY'
import sqlite3, shutil, tempfile, os, re
P = "/home/ubuntu/.config/google-chrome/Default"
d = tempfile.mkdtemp()
try:
    shutil.copyfile(P + "/History", d + "/h")
    rows = sqlite3.connect(d + "/h").execute("select u.url from visits v join urls u on u.id=v.url order by v.visit_time").fetchall()
    print("    history visits since clean:", len(rows))
    for (u,) in rows[-6:]:
        print("     ", re.sub(r"[?#].*$", "", u)[:110])   # host+path only, no query (tickets/state)
    shutil.copyfile(P + "/Cookies", d + "/c")
    print("    cookie hosts:", sqlite3.connect(d + "/c").execute("select group_concat(host_key||':'||n) from (select host_key,count(*) n from cookies group by host_key)").fetchone()[0])
except Exception as e:
    print("    read error", type(e).__name__)
finally:
    shutil.rmtree(d)
PY
  sleep 20  # let the WMS page finish loading (blank screenshots on 12-22)
  as_u scrot -o /tmp/pilot-screen.png 2>/dev/null && chmod 644 /tmp/pilot-screen.png && say "    screenshot /tmp/pilot-screen.png"
  say "(b) QZ java instances: $(pgrep -x java -a | grep -c qz-tray.jar), port 8182: $(ss -tln | grep -c ':8182 ')"
  journalctl -t qz-probe -n 1 --no-pager -q
  say "(c) test label -> Pack Printer (raw ZPL, same CUPS queue QZ/WMS use)"
  printf '^XA^PW812^LL406^CF0,40^FO40,60^FDKIOSK PILOT TEST^FS^CF0,30^FO40,130^FD%s^FS^FO40,180^FD%s^FS^XZ' "$(hostname)" "$(TZ=America/New_York date '+%F %H:%M ET')" | as_u lp -d "Pack Printer" -o raw -t kiosk-pilot-test -
  sleep 8; lpstat -W completed -o "Pack Printer" 2>/dev/null | tail -1; lpstat -o "Pack Printer" 2>/dev/null | head -3
  say "(d) $(lpstat -p 'Pack Printer' | head -1); $(lpstat -a 'Pack Printer')"
  say "(e) update-notifier/update-manager/gnome-software running: $(pgrep -c -x update-notifier)/$(pgrep -fc '^/usr/bin/python3 /usr/bin/update-manager')/$(pgrep -c -x gnome-software); notifier autostart hidden: $(grep -c '^Hidden=true' /etc/xdg/autostart/update-notifier.desktop)"
  say "(f) unattended-upgrade --dry-run:"
  unattended-upgrade --dry-run -v 2>&1 | grep -E "Allowed origins|Initial blacklist|Packages that will be upgraded|No packages found" | cut -c1-240
  systemctl list-timers kiosk-shift-reset.timer apt-daily.timer apt-daily-upgrade.timer logrotate.timer --no-pager | head -6
  ;;
rollback)
  systemctl disable --now kiosk-shift-reset.timer >/dev/null 2>&1
  rm -f $SD/kiosk-shift-reset.service $SD/kiosk-shift-reset.timer
  rm -f $SD/apt-daily.timer.d/90-kiosk-window.conf $SD/apt-daily-upgrade.timer.d/90-kiosk-window.conf $SD/logrotate.timer.d/90-kiosk-window.conf
  rmdir $SD/apt-daily.timer.d $SD/apt-daily-upgrade.timer.d $SD/logrotate.timer.d 2>/dev/null
  rm -f /etc/needrestart/conf.d/90-kiosk-no-restart.conf
  for f in /etc/xdg/autostart/update-notifier.desktop /etc/update-manager/release-upgrades; do [ -e "$f.bak-$TAG" ] && cp -a "$f.bak-$TAG" "$f" && say "restored $f"; done
  [ -f $BK/chrome-repo-disabled ] && while read -r f; do [ -f "$f.disabled" ] && mv "$f.disabled" "$f" && say "re-enabled $f"; done < $BK/chrome-repo-disabled && rm -f $BK/chrome-repo-disabled
  [ -e $BK/snap-held-by-pilot ] && snap refresh --unhold >/dev/null 2>&1 && rm -f $BK/snap-held-by-pilot && say "snap unheld"
  systemctl daemon-reload
  systemctl restart apt-daily.timer apt-daily-upgrade.timer logrotate.timer
  if [ -e $U/kiosk-watchdog.sh.bak-$TAG ]; then cp -a $U/kiosk-watchdog.sh.bak-$TAG $U/.kiosk-watchdog.sh.rb && mv -f $U/.kiosk-watchdog.sh.rb $U/kiosk-watchdog.sh; say "restored kiosk-watchdog.sh"; fi
  rm -f $U/kiosk-clean-profile.sh $U/kiosk-shift-reset.sh $U/.kiosk-clean-request $U/.kiosk-shift-reset.last
  restart_watchdog
  say "rollback done (Chrome left running; the deleted browsing data stays deleted - safety copy in $BK/chrome-Default.tgz)"
  ;;
esac
REMOTE
rc=$?
if [ "$ACTION" = verify ]; then
  scp -q -o BatchMode=yes "ubuntu@$HOST:/tmp/pilot-screen.png" "$OUT/screen-$HOST.png" 2>/dev/null && echo "screenshot: $OUT/screen-$HOST.png"
fi
exit $rc
