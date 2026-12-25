#!/bin/bash
# Install node_exporter (:9100, textfile collector) + kiosk-metrics (every 30 s) on an x86 packing kiosk,
# identical to WS-Pack-DRY01 (Prometheus pilot, 2026-10-20). Needs /tmp/node_exporter (1.8.2 binary) and
# /tmp/kiosk-metrics.sh copied first. From WSL:
#   scp <node_exporter> scripts/kiosk-metrics.sh HOST:/tmp/ && ssh HOST 'bash -s' < scripts/install-kiosk-metrics.sh
# Read-only for the station's apps (no change to CUPS, QZ, Chrome or the printer). Then add HOST to
# /etc/prometheus/targets/packing-stations.yml on monitor-metrics.
set -e
[ -x /tmp/node_exporter ] && [ -s /tmp/kiosk-metrics.sh ] || { echo "missing /tmp/node_exporter or /tmp/kiosk-metrics.sh"; exit 1; }
sudo -n install -o root -g root -m 755 /tmp/node_exporter /usr/local/bin/node_exporter
sudo -n install -o root -g root -m 755 /tmp/kiosk-metrics.sh /usr/local/bin/kiosk-metrics.sh
rm -f /tmp/node_exporter /tmp/kiosk-metrics.sh
id node_exporter >/dev/null 2>&1 || sudo -n useradd -rs /bin/false node_exporter
sudo -n install -d -o root -g root -m 755 /var/lib/node_exporter/textfile
sudo -n tee /etc/systemd/system/node_exporter.service >/dev/null <<'U'
[Unit]
Description=Prometheus Node Exporter
After=network-online.target

[Service]
User=node_exporter
ExecStart=/usr/local/bin/node_exporter \
  --collector.textfile.directory=/var/lib/node_exporter/textfile
Restart=always

[Install]
WantedBy=multi-user.target
U
sudo -n tee /etc/systemd/system/kiosk-metrics.service >/dev/null <<'U'
[Unit]
Description=Kiosk health metrics for Prometheus

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kiosk-metrics.sh
U
sudo -n tee /etc/systemd/system/kiosk-metrics.timer >/dev/null <<'U'
[Unit]
Description=Run kiosk-metrics every 30s

[Timer]
OnBootSec=30s
OnUnitActiveSec=30s
AccuracySec=1s
Unit=kiosk-metrics.service

[Install]
WantedBy=timers.target
U
sudo -n systemctl daemon-reload
sudo -n systemctl enable --now node_exporter kiosk-metrics.timer >/dev/null 2>&1
sleep 35
echo "$(hostname): node_exporter=$(systemctl is-active node_exporter) timer=$(systemctl is-active kiosk-metrics.timer) last-run=$(systemctl show kiosk-metrics -p Result --value) kiosk_metrics=$(curl -s localhost:9100/metrics | grep -c '^kiosk_') ip=$(hostname -I | cut -d' ' -f1)"
