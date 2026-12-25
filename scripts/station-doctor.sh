#!/bin/bash
# =============================================================
# station-doctor - diagnose and fix a packing station BY HAND (works even if the Fleet Console is down)
#
# ON THE STATION (keyboard/monitor, MeshCentral terminal, or ssh):
#   sudo station-doctor                 # = diagnose: every check, with the fix command for each problem
#   sudo station-doctor <fix>           # run one fix (list below)
# FROM THE IT LAPTOP (no install needed):
#   ssh WS-Pack-Fresh07 'sudo bash -s' < scripts/station-doctor.sh            # diagnose
#   ssh WS-Pack-Fresh07 'sudo bash -s -- printer' < scripts/station-doctor.sh # a fix
#
# FIXES                     SAFE IN SHIFT?  WHAT IT DOES
#   printer        yes   re-enable + accept the "Pack Printer" queue, show Zebra/USB state
#   clear-queue    yes   cancel all stuck labels (packers reprint)
#   test-label     yes   print one small test label
#   printer-reset  NO    stop CUPS, run printer-watchdog (re-creates the Zebra queue by serial), start CUPS
#   qz             NO    restart QZ Tray (printing stops ~10 s)
#   chrome         NO    clean the browser profile + restart Chrome on the WMS login (logs the packer out)
#   kiosk          NO    restart the kiosk watchdog (Chrome + QZ come back)
#   dns            yes   show DNS/WMS reachability; re-apply split DNS (scripts/station-dns.sh logic)
#   disk           yes   show what fills the disk; remove old Chrome/backup leftovers
#   reboot         NO    reboot in 1 minute
# "NO" = the script asks for confirmation between 4 PM and 3 AM (add --force to skip the question).
# Log: journalctl -t station-doctor
# =============================================================
set -u
Q="Pack Printer"; U=ubuntu; H=/home/$U
CMD="${1:-diagnose}"; FORCE=0; [ "${2:-}" = "--force" ] && FORCE=1
R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'
[ -t 1 ] || { R=; G=; Y=; B=; N=; }
log() { logger -t station-doctor "$CMD: $*"; }
ok()   { printf "  ${G}OK${N}    %-28s %s\n" "$1" "${2:-}"; }
bad()  { printf "  ${R}FAIL${N}  %-28s %s\n     ${B}fix:${N} %s\n" "$1" "${2:-}" "$3"; problems=$((problems+1)); }
warn() { printf "  ${Y}WARN${N}  %-28s %s\n     ${B}fix:${N} %s\n" "$1" "${2:-}" "$3"; warns=$((warns+1)); }
as_u() { sudo -u $U XDG_RUNTIME_DIR=/run/user/$(id -u $U) DISPLAY=:0 "$@"; }
in_shift() { h=$(TZ=America/New_York date +%-H); [ "$h" -ge 16 ] || [ "$h" -lt 3 ]; }
need_ok() {
  if in_shift && [ "$FORCE" = 0 ]; then
    echo "${Y}It is the packing shift (4 PM-3 AM ET). '$CMD' interrupts the packer at this station.${N}"
    read -r -p "Is the station free (nobody packing)? type YES to continue: " a </dev/tty; [ "$a" = YES ] || { echo "cancelled"; exit 1; }
  fi
}
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }

diagnose() {
  problems=0; warns=0
  echo "${B}station-doctor $(hostname) — $(TZ=America/New_York date '+%F %H:%M ET') $(in_shift && echo '(IN SHIFT)')${N}"
  echo "${B}Network / WMS${N}"
  ip=$(hostname -I | cut -d' ' -f1); ok "IP" "$ip"
  code=$(curl -s -m 8 -o /dev/null -w '%{http_code}' https://packing.example.com/)
  [ "$code" = 200 ] && ok "WMS packing.example.com" "HTTP 200" || bad "WMS packing.example.com" "HTTP $code" "sudo station-doctor dns   (if all stations fail: network/WMS outage, call IT)"
  echo "${B}Printer (Zebra)${N}"
  if lsusb | grep -qi zebra; then ok "Zebra on USB" "$(lsusb | grep -i zebra | grep -oE 'ZD[0-9]+[^ ]*' | head -1)"
  else bad "Zebra on USB" "not detected" "turn the Zebra ON, reseat the USB cable at both ends / other USB port, then: sudo station-doctor printer"; fi
  st=$(lpstat -p "$Q" 2>/dev/null | head -1)
  if [ -z "$st" ]; then bad "Queue 'Pack Printer'" "missing" "sudo station-doctor printer-reset"
  elif echo "$st" | grep -q disabled; then bad "Queue 'Pack Printer'" "DISABLED: $(lpstat -p "$Q" | sed -n 2p | sed 's/^ *//')" "sudo station-doctor printer"
  else ok "Queue 'Pack Printer'" "$(echo "$st" | grep -oE 'idle|printing')"; fi
  n=$(lpstat -o "$Q" 2>/dev/null | wc -l)
  [ "$n" -lt 3 ] && ok "Labels waiting" "$n" || warn "Labels waiting" "$n stuck" "check paper/ribbon, Zebra not paused (pause button), then: sudo station-doctor clear-queue"
  d=$(lpstat -d 2>/dev/null | grep -c "$Q"); [ "$d" = 1 ] && ok "Default printer" "$Q" || warn "Default printer" "not Pack Printer" "sudo station-doctor printer-reset"
  ex=$(lpstat -p 2>/dev/null | grep -c '^printer'); [ "$ex" -le 1 ] && ok "Extra printer queues" "none" || warn "Extra printer queues" "$((ex-1))" "sudo lpadmin -x <name>   (names: lpstat -p)"
  drops=$(journalctl -k --since -24h --no-pager | grep -cE 'usblp[0-9]+: removed')
  [ "$drops" -lt 4 ] && ok "Zebra USB drops 24 h" "$drops" || warn "Zebra USB drops 24 h" "$drops" "replace the Zebra USB cable / use another port; check the printer power cable"
  echo "${B}Kiosk${N}"
  pgrep -f '^/opt/google/chrome/chrome --kiosk' >/dev/null && ok "Chrome kiosk" "$(google-chrome --version | grep -oE '[0-9]+(\.[0-9]+)+')" || bad "Chrome kiosk" "not running" "sudo station-doctor kiosk   (if it stays down: sudo station-doctor reboot)"
  qzn=$(ps -eo args | grep -c '^java -Xms512m.*qz'); p8=$(ss -ltn | grep -c ':8182 ')
  if [ "$p8" = 1 ] && [ "$qzn" = 1 ]; then ok "QZ Tray" "1 copy, port 8182"
  elif [ "$p8" = 0 ]; then bad "QZ Tray" "port 8182 closed ($qzn running)" "sudo station-doctor qz"
  else warn "QZ Tray" "$qzn copies running" "sudo station-doctor qz"; fi
  pgrep -f '^/bin/bash /home/ubuntu/kiosk-watchdog.sh' >/dev/null && ok "kiosk-watchdog" "running" || bad "kiosk-watchdog" "not running" "sudo station-doctor kiosk"
  lc=$(journalctl -t kiosk-shift-reset --since -30h --no-pager -o cat | grep -E 'done:' | tail -1)
  [ -n "$lc" ] && ok "Nightly 03:30 clean" "ran in the last 30 h" || warn "Nightly 03:30 clean" "not in the last 30 h" "IT: re-run the unified standard on this station (rollout-unified-standard.sh)"
  echo "${B}System${N}"
  mem=$(free | awk '/Mem:/{printf "%d", $7*100/$2}'); [ "$mem" -ge 10 ] && ok "Memory free" "$mem%" || warn "Memory free" "$mem%" "outside the shift: sudo station-doctor chrome   (Chrome grows when never restarted)"
  dk=$(df --output=pcent / | tail -1 | tr -dc 0-9); [ "$dk" -le 90 ] && ok "Disk used" "$dk%" || warn "Disk used" "$dk%" "sudo station-doctor disk"
  up=$(uptime -p); ok "Uptime" "$up"
  echo "${B}Standard${N}"
  [ "$(systemctl is-enabled kiosk-shift-reset.timer 2>/dev/null)" = enabled ] && ok "Clean timer" "enabled" || warn "Clean timer" "missing" "IT: rollout-unified-standard.sh"
  [ "$(systemctl is-active cups-browsed 2>/dev/null)" = active ] && warn "cups-browsed" "running" "sudo systemctl disable --now cups-browsed && sudo systemctl mask cups-browsed" || ok "cups-browsed" "off"
  [ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)" = 1 ] && ok "IPv6" "off" || warn "IPv6" "on" "IT: scripts/station-dns.sh apply"
  echo
  echo "${B}Result: $problems problem(s), $warns warning(s).${N} Run the 'fix:' command shown under each item."
  log "diagnose: $problems problems, $warns warnings"
}

case "$CMD" in
  diagnose|"") diagnose ;;
  printer)
    cupsenable "$Q" 2>/dev/null; cupsaccept "$Q" 2>/dev/null
    lsusb | grep -qi zebra || echo "${Y}Zebra NOT seen on USB: turn it on / reseat the cable, the queue will work once it is back.${N}"
    lpstat -p "$Q" | head -2; log "queue enabled" ;;
  clear-queue)
    n=$(lpstat -o "$Q" 2>/dev/null | wc -l); cancel -a "$Q"; echo "cancelled $n label(s) — packers must reprint them"; log "cancelled $n" ;;
  test-label)
    printf '%s' "^XA^CF0,30^FO30,30^FDstation-doctor test^FS^CF0,24^FO30,75^FD$(hostname) $(date '+%m-%d %H:%M')^FS^XZ" | lp -d "$Q" -o raw && echo "test label sent"; log "test label" ;;
  printer-reset)
    need_ok
    [ -x $H/printer-watchdog.sh ] || { echo "printer-watchdog.sh missing — IT: rollout-unified-standard.sh"; exit 1; }
    systemctl stop cups; sleep 2; systemctl start cups; sleep 3
    sudo -u $U $H/printer-watchdog.sh 2>&1 | tail -5
    lpstat -p "$Q"; lpstat -d; log "printer reset" ;;
  qz)
    need_ok
    pkill -f 'java -Xms512m.*qz'; echo "QZ stopped; kiosk-watchdog restarts it in ~10 s"; sleep 15
    echo "port 8182: $(ss -ltn | grep -c ':8182 ') (1 = OK)"; log "qz restart" ;;
  chrome)
    need_ok
    [ -x $H/kiosk-shift-reset.sh ] && sudo -u $U $H/kiosk-shift-reset.sh --force || { pkill -f '^/opt/google/chrome/chrome --kiosk'; echo "Chrome closed; watchdog restarts it"; }
    log "chrome clean+restart" ;;
  kiosk)
    need_ok
    pkill -f '^/bin/bash /home/ubuntu/kiosk-watchdog.sh'; sleep 1
    as_u setsid nohup /bin/bash $H/kiosk-watchdog.sh >/dev/null 2>&1 < /dev/null &
    sleep 15; pgrep -f '^/opt/google/chrome/chrome --kiosk' >/dev/null && echo "Chrome up" || echo "${R}Chrome still down — sudo station-doctor reboot${N}"
    log "kiosk watchdog restarted" ;;
  dns)
    resolvectl status 2>/dev/null | grep -E "DNS Servers|DNS Domain" | head -6
    for h in packing.example.com cas.example.com; do echo "$h -> $(getent hosts $h | awk '{print $1}' | head -1)"; done
    [ -f /etc/systemd/resolved.conf.d/90-example-dns.conf ] && { systemctl restart systemd-resolved; echo "resolver restarted"; } || echo "split DNS file missing — IT: scripts/station-dns.sh apply"
    log "dns check" ;;
  disk)
    df -h / | tail -1; du -sh /var/log $H/.config/google-chrome $H/backup-* /var/cache/apt 2>/dev/null | sort -rh | head
    journalctl --vacuum-size=200M >/dev/null 2>&1; apt-get -qq clean; echo "journal trimmed to 200 MB, apt cache cleaned"; df -h / | tail -1; log "disk cleanup" ;;
  reboot)
    need_ok; shutdown -r +1 "station-doctor reboot"; echo "rebooting in 1 minute"; log "reboot" ;;
  -h|--help|help) sed -n 2,27p "$0" 2>/dev/null || echo "see header of station-doctor.sh" ;;
  *) echo "unknown: $CMD   (run without arguments to diagnose, or 'help')"; exit 2 ;;
esac
