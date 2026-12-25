#!/bin/bash
# Station DNS change (IT, 2026-11-17): split DNS for example.com/.it to the AWS internal DNS + IPv6 off (persistent since 2026-11-18).
#   bash scripts/station-dns.sh apply    HOST..   # one host at a time; verifies the WMS; auto-rolls back that host if the WMS fails
#   bash scripts/station-dns.sh rollback HOST..   # remove split DNS + IPv6 sysctl file, IPv6 back on
#   bash scripts/station-dns.sh check    HOST..   # read-only status
# Persistent files: /etc/systemd/resolved.conf.d/90-example-dns.conf (split DNS), /etc/sysctl.d/90-disable-ipv6.conf (IPv6 off).
#   bash scripts/station-dns.sh persist-ipv6 HOST.. # install only the IPv6 sysctl file (no resolved restart)
cd "$(dirname "$0")/.."; CONF=config/90-example-dns.conf; V6=config/90-disable-ipv6.conf; SSH="ssh -o BatchMode=yes -o ConnectTimeout=6"
st(){ $SSH "$1" 'echo "split-dns=$([ -f /etc/systemd/resolved.conf.d/90-example-dns.conf ] && echo yes || echo no) ipv6=$( [ "$(sysctl -n net.ipv6.conf.all.disable_ipv6)" = 1 ] && echo off || echo on) v6persist=$([ -f /etc/sysctl.d/90-disable-ipv6.conf ] && echo yes || echo no) wms=$(curl -s -o /dev/null -w %{http_code}/%{time_total}s --max-time 8 http://packing.example.com) dns=$(resolvectl status 2>/dev/null | grep -m1 "Current DNS" | awk "{print \$NF}")"' </dev/null 2>&1 | tail -1; }
rb(){ $SSH "$1" 'sudo -n rm -f /etc/systemd/resolved.conf.d/90-example-dns.conf /etc/sysctl.d/90-disable-ipv6.conf; sudo -n systemctl restart systemd-resolved; sudo -n sysctl -w net.ipv6.conf.all.disable_ipv6=0 net.ipv6.conf.default.disable_ipv6=0 >/dev/null; logger -t it-tools "station-dns rollback"' </dev/null; }
case "${1:-}" in
  check) shift; for h in "$@"; do echo "$h: $(st $h)"; done ;;
  rollback) shift; for h in "$@"; do rb $h; echo "$h rolled back: $(st $h)"; done ;;
  apply) shift; for h in "$@"; do
      if ! $SSH "$h" true </dev/null 2>/dev/null; then echo "$h: unreachable, skipped"; continue; fi
      scp -q -o BatchMode=yes "$CONF" "$h":/tmp/90-example-dns.conf; scp -q -o BatchMode=yes "$V6" "$h":/tmp/90-disable-ipv6.conf
      $SSH "$h" 'set -e; sudo -n install -d -m 755 /etc/systemd/resolved.conf.d
        sudo -n install -m 644 /tmp/90-example-dns.conf /etc/systemd/resolved.conf.d/90-example-dns.conf; rm -f /tmp/90-example-dns.conf
        sudo -n systemctl restart systemd-resolved
        sudo -n install -m 644 /tmp/90-disable-ipv6.conf /etc/sysctl.d/90-disable-ipv6.conf; rm -f /tmp/90-disable-ipv6.conf
        sudo -n sysctl -p /etc/sysctl.d/90-disable-ipv6.conf >/dev/null
        logger -t it-tools "station-dns applied: split DNS example.com/.it -> AWS internal DNS, IPv6 off (persistent)"' </dev/null
      ok=0; for i in 1 2 3; do c=$($SSH "$h" 'curl -s -o /dev/null -w %{http_code} --max-time 8 http://packing.example.com' </dev/null); [ "$c" = 200 ] && { ok=1; break; }; sleep 3; done
      if [ $ok = 1 ]; then echo "$h: OK  $(st $h)"; else echo "$h: WMS FAILED after change -> rolling back and STOPPING"; rb $h; echo "  $(st $h)"; exit 1; fi
    done ;;
  persist-ipv6) shift; for h in "$@"; do
      scp -q -o BatchMode=yes "$V6" "$h":/tmp/90-disable-ipv6.conf || { echo "$h: unreachable, skipped"; continue; }
      $SSH "$h" 'set -e; sudo -n install -m 644 /tmp/90-disable-ipv6.conf /etc/sysctl.d/90-disable-ipv6.conf; rm -f /tmp/90-disable-ipv6.conf
        sudo -n sysctl -p /etc/sysctl.d/90-disable-ipv6.conf >/dev/null; logger -t it-tools "IPv6 off made persistent (/etc/sysctl.d/90-disable-ipv6.conf)"' </dev/null
      echo "$h: $(st $h)"; done ;;
  *) sed -n 2,8p "$0"; exit 1 ;;
esac
