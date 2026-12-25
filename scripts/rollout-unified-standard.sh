#!/bin/bash
# =============================================================
# Example Co - unify the x86 packing fleet (IT 2026-12-22: "same tested things on every station").
# Per station, in order, STOP at the first failure:
#   1. deploy-station-standard.sh apply   (scripts, cups-browsed masked, QZ autostart removed, qz-probe)
#   2. pilot-kiosk-fresh.sh apply         (03:30 profile clean, updates 03:40-04:50 ET, needrestart list-only)
#      skipped if the station already has it
#   3. power button short press ignored   (logind drop-in; hold 5 s still forces off)
#   3b. Fleet Console agent: /usr/local/sbin/fleet-action + the console's SSH key locked to it,
#       and /usr/local/sbin/station-doctor (manual diagnose + fixes, works without the console)
#   4. extra QZ java closed               (keeps the one listening on 8182)
#   5. pilot-kiosk-fresh.sh verify        (clean login, ONE Zebra test label, printer idle) + gate:
#      exactly 1 QZ java, 8182 open, printer idle, cups-browsed not active
# Outside the shift only (4 PM-3 AM ET). Log: logs/rollout-unified-<date>.log
# Usage: bash scripts/rollout-unified-standard.sh HOST [HOST...]
# =============================================================
set -u
cd "$(dirname "$0")/.." || exit 1
LOG=logs/rollout-unified-$(date +%Y%m%d).log; mkdir -p logs
say() { echo "$(date +%H:%M:%S) $*" | tee -a "$LOG"; }
h_now=$(TZ=America/New_York date +%-H)
if [ "$h_now" -ge 16 ] || [ "$h_now" -lt 3 ]; then say "REFUSED: inside the shift (4 PM-3 AM ET)"; exit 1; fi
for H in "$@"; do
  h_now=$(TZ=America/New_York date +%-H%M); if [ "$h_now" -ge 1545 ]; then say "STOP: 3:45 PM ET reached, remaining: $*"; exit 0; fi
  say "===== $H ====="
  ssh -o BatchMode=yes -o ConnectTimeout=6 "$H" true 2>/dev/null || { say "$H offline - skipped"; shift; continue; }
  bash scripts/deploy-station-standard.sh apply "$H" >>"$LOG" 2>&1 || { say "FAIL $H: station standard apply (see log) - STOP"; exit 1; }
  if [ "$(ssh -o BatchMode=yes "$H" 'grep -c maybe_clean_profile /home/ubuntu/kiosk-watchdog.sh; systemctl is-enabled kiosk-shift-reset.timer 2>/dev/null' | paste -sd' ')" = "2 enabled" ] \
     && ssh -o BatchMode=yes "$H" 'pgrep -f "^/bin/bash /home/ubuntu/kiosk-watchdog.sh" >/dev/null'; then
    say "$H kiosk clean already installed"
  else
    bash scripts/pilot-kiosk-fresh.sh apply "$H" >>"$LOG" 2>&1 || { say "FAIL $H: kiosk clean apply - STOP"; exit 1; }
  fi
  ssh -o BatchMode=yes "$H" 'sudo -n mkdir -p /etc/systemd/logind.conf.d && printf "%s\n" "# Packing kiosk: short press of the PC power button does nothing (2026-12-22, unified standard). Hold 5 s still forces off." "[Login]" "HandlePowerKey=ignore" "HandlePowerKeyLongPress=ignore" "HandleSuspendKey=ignore" "HandleHibernateKey=ignore" | sudo -n tee /etc/systemd/logind.conf.d/90-kiosk-powerkey.conf >/dev/null && sudo -n systemctl kill -s HUP systemd-logind' || { say "FAIL $H: power key - STOP"; exit 1; }
  # 3a) the standard may have replaced kiosk-watchdog.sh: restart the running watchdog if older than the file,
  #     otherwise the nightly 03:30 clean refuses to run (found 2026-12-24). Chrome/QZ keep running.
  ssh -o BatchMode=yes "$H" 'wd=$(pgrep -o -f "^/bin/bash /home/ubuntu/kiosk-watchdog.sh"); if [ -n "$wd" ] && [ $(( $(date +%s) - $(ps -o etimes= -p $wd) )) -lt $(stat -c %Y /home/ubuntu/kiosk-watchdog.sh) ]; then sudo -n kill $wd; sleep 1; sudo -n -u ubuntu XDG_RUNTIME_DIR=/run/user/1000 DISPLAY=:0 setsid nohup /bin/bash /home/ubuntu/kiosk-watchdog.sh >/dev/null 2>&1 </dev/null & sleep 2; echo "watchdog restarted"; fi' >>"$LOG" 2>&1
  # 3b) Fleet Console: fleet-action + restricted key (config/fleet-console.pub) - 2026-12-23
  KEYLINE="restrict,command=\"sudo -n /usr/local/sbin/fleet-action \\\"\$SSH_ORIGINAL_COMMAND\\\"\" $(cat config/fleet-console.pub)"
  scp -q -o BatchMode=yes scripts/fleet-action.sh "$H:/tmp/fleet-action" && scp -q -o BatchMode=yes scripts/station-doctor.sh "$H:/tmp/station-doctor" && ssh -o BatchMode=yes "$H" "sudo -n install -m 755 -o root -g root /tmp/station-doctor /usr/local/sbin/station-doctor && rm -f /tmp/station-doctor && sudo -n install -m 755 -o root -g root /tmp/fleet-action /usr/local/sbin/fleet-action && rm -f /tmp/fleet-action && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && sed -i '/fleet-console@10.0.50.41/d' ~/.ssh/authorized_keys && echo '$KEYLINE' >> ~/.ssh/authorized_keys" || { say "FAIL $H: fleet-action - STOP"; exit 1; }
  ssh -o BatchMode=yes "$H" 'keep=$(sudo -n ss -ltnp | grep ":8182 " | grep -oE "pid=[0-9]+" | head -1 | cut -d= -f2); for p in $(ps -eo pid,args | awk "/^ *[0-9]+ java -Xms512m/ && /qz/ {print \$1}"); do [ "$p" != "$keep" ] && { pp=$(ps -o ppid= -p $p | tr -d " "); kill $p; ps -o args= -p $pp 2>/dev/null | grep -q qz-tray && kill $pp; echo "closed extra QZ java $p"; }; done; true' >>"$LOG" 2>&1
  out=$(bash scripts/pilot-kiosk-fresh.sh verify "$H" 2>&1); echo "$out" >>"$LOG"
  g=$(ssh -o BatchMode=yes "$H" 'echo "qz=$(ps -eo args | grep -c "^java -Xms512m.*qz") p8182=$(ss -ltn | grep -c ":8182 ") prn=$(lpstat -p "Pack Printer" 2>/dev/null | grep -c "idle\|printing") browsed=$(systemctl is-active cups-browsed 2>/dev/null) pk=$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandlePowerKey | cut -d\" -f2) fa=$(test -x /usr/local/sbin/fleet-action && grep -c fleet-console@10.0.50.41 ~/.ssh/authorized_keys)"')
  label=$(echo "$out" | grep -c "request id is Pack Printer")
  say "$H gate: $g label=$label"
  case "$g" in *"qz=1 p8182=1 prn=1 "*"pk=ignore fa=1"*) ;; *) say "FAIL $H gate - STOP"; exit 1;; esac
  echo "$g" | grep -q "browsed=active" && { say "FAIL $H cups-browsed still active - STOP"; exit 1; }
  [ "$label" -ge 1 ] || { say "FAIL $H no test label - STOP"; exit 1; }
  say "$H OK"
done
say "ROLLOUT DONE: $*"
