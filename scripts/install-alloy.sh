#!/bin/bash
# Install Grafana Alloy on a station and ship journald to Loki (monitor-metrics 10.0.50.10:3100).
# From WSL (copies config/alloy/station.alloy, then runs this on the station):
#   scp config/alloy/station.alloy HOST:/tmp/station.alloy && ssh HOST 'bash -s' < scripts/install-alloy.sh
# Read-only for the station's apps: no change to CUPS, QZ, Chrome or the printer.
set -e
if ! command -v alloy >/dev/null; then
  sudo -n install -d -m 755 /etc/apt/keyrings
  curl -fsSL https://apt.grafana.com/gpg.key | sudo -n gpg --dearmor -o /etc/apt/keyrings/grafana.gpg --yes
  echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" | sudo -n tee /etc/apt/sources.list.d/grafana.list >/dev/null
  sudo -n apt-get update -qq -o Dir::Etc::sourcelist=sources.list.d/grafana.list -o Dir::Etc::sourceparts=- >/dev/null 2>&1
  sudo -n DEBIAN_FRONTEND=noninteractive apt-get install -y -qq alloy >/dev/null 2>&1
fi
sudo -n usermod -aG systemd-journal,adm alloy
[ -s /tmp/station.alloy ] || { echo "missing /tmp/station.alloy - aborting"; exit 1; }
sudo -n install -m 644 /tmp/station.alloy /etc/alloy/config.alloy && rm -f /tmp/station.alloy
sudo -n alloy fmt /etc/alloy/config.alloy >/dev/null
sudo -n systemctl enable alloy >/dev/null 2>&1; sudo -n systemctl restart alloy
sleep 8
echo "alloy $(alloy --version 2>&1 | grep -oE 'v[0-9.]+' | head -1): $(systemctl is-active alloy)/$(systemctl is-enabled alloy)"
logger -t alloy-install "Alloy installed, shipping journald to Loki"
