#!/bin/bash
# =============================================================
# qz-probe - READ-ONLY health probe for QZ Tray (diagnostic only)
# Changes nothing. Logs one line per run to syslog (tag qz-probe):
#   is QZ answering on :8182, plus its CPU, memory, uptime, threads
#   and how many browser connections it has.
# Installed by cloud-init on every station; runs every minute from
# the ubuntu crontab. Read it with:
#   journalctl -t qz-probe --since "today"
# The daily shift report counts its FAIL lines as QZ outages.
# =============================================================

PID=$(ss -ltnp 2>/dev/null | grep ':8182 ' | grep -oP 'pid=\K[0-9]+' | head -1)

if [ -z "$PID" ]; then
  logger -t qz-probe "FAIL port 8182 not listening"
  exit 0
fi

CODE=$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://localhost:8182 2>/dev/null)
read -r CPU RSS ETIME <<<"$(ps -o %cpu=,rss=,etime= -p "$PID")"
THREADS=$(ls /proc/"$PID"/task 2>/dev/null | wc -l)
CONNS=$(ss -tn state established '( sport = :8182 )' 2>/dev/null | tail -n +2 | wc -l)

if [ "$CODE" = "000" ]; then
  logger -t qz-probe "FAIL no answer pid=$PID cpu=$CPU rss=${RSS}KB up=$ETIME threads=$THREADS conns=$CONNS"
else
  logger -t qz-probe "ok http=$CODE pid=$PID cpu=$CPU rss=${RSS}KB up=$ETIME threads=$THREADS conns=$CONNS"
fi
