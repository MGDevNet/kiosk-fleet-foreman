#!/bin/bash
# Bring existing stations to the cloud-init standard: sysfs-based printer-watchdog,
# cups-browsed masked, qz-probe installed with its cron line.
# Run from WSL in ~/vscode/Foreman_deploy_packing.  NEEDS IT'S APPROVAL.
#
#   bash scripts/deploy-watchdog-browsed.sh pilot            # WS-Pack-DRY01 only (or: pilot HOST)
#   bash scripts/deploy-watchdog-browsed.sh fleet            # every reachable TP* host
#   bash scripts/deploy-watchdog-browsed.sh rollback HOST..  # restore old watchdog, unmask+enable cups-browsed
#
# Per station: backs up /home/ubuntu/printer-watchdog.sh -> .bak-20261111, installs the new one,
# runs it in --check mode (must not want to reconfigure), then stops/disables/masks cups-browsed,
# then installs /home/ubuntu/qz-probe.sh (read-only) and adds its cron line if missing.
# Labels/queues are not touched. Safe mid-shift: the queue is never removed or reconfigured.
set -u
cd "$(dirname "$0")/.."
NEW=scripts/printer-watchdog.sh
case "${1:-}" in
  pilot)    HOSTS="${2:-WS-Pack-DRY01}" ;;
  fleet)    HOSTS=$(grep -oP '^\s*Host\s+\KTP\S+' ~/.ssh/config | grep -v '\*') ;;
  rollback) shift; for h in "$@"; do
              echo "== rollback $h"
              ssh -o BatchMode=yes "$h" 'cp -a /home/ubuntu/printer-watchdog.sh.bak-20261111 /home/ubuntu/printer-watchdog.sh &&
                sudo systemctl unmask cups-browsed && sudo systemctl enable --now cups-browsed &&
                { [ -f /home/ubuntu/qz-probe.sh.preinstalled ] || { (crontab -l | grep -v qz-probe) | crontab - ; rm -f /home/ubuntu/qz-probe.sh; }; } && echo restored' </dev/null
            done; exit ;;
  *) sed -n 2,11p "$0"; exit 1 ;;
esac

for h in $HOSTS; do
  echo -n "== $h: "
  if ! ssh -o BatchMode=yes -o ConnectTimeout=5 "$h" true </dev/null 2>/dev/null; then echo "unreachable, skipped"; continue; fi
  ssh -o BatchMode=yes "$h" 'set -e
    W=/home/ubuntu/printer-watchdog.sh
    [ -f $W.bak-20261111 ] || cp -a $W $W.bak-20261111
    cat > $W.new && chmod 755 $W.new && bash -n $W.new
    if ! out=$(bash $W.new --check); then echo "ABORT ($out) - old watchdog kept"; rm -f $W.new; exit 1; fi
    mv $W.new $W
    sudo systemctl disable --now cups-browsed >/dev/null 2>&1 || true
    sudo systemctl mask cups-browsed >/dev/null 2>&1
    echo -n "$out | cups-browsed $(systemctl is-active cups-browsed)/$(systemctl is-enabled cups-browsed) | queues: $(lpstat -p | grep -c ^printer)"' < "$NEW" || continue
  ssh -o BatchMode=yes "$h" 'set -e
    Q=/home/ubuntu/qz-probe.sh
    [ -f $Q ] && [ ! -f $Q.preinstalled ] && touch $Q.preinstalled
    cat > $Q.new && bash -n $Q.new && chmod 755 $Q.new && mv $Q.new $Q
    crontab -l 2>/dev/null | grep -q qz-probe || (crontab -l 2>/dev/null; echo "* * * * * /home/ubuntu/qz-probe.sh") | crontab -
    echo " | qz-probe: $(crontab -l | grep -c qz-probe) cron line"' < scripts/qz-probe.sh
done
