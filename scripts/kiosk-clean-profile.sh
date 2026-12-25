#!/bin/bash
# =============================================================
# Example Co - kiosk Chrome profile clean (packing x86 kiosk)
# Deletes browsing data from the kiosk Chrome profile so the next
# Chrome start opens a clean WMS (Keycloak / cas.example.com) login:
#   cookies (cas.example.com, .example.org, google...), Local/Session
#   Storage, IndexedDB, service workers + their caches, HTTP/code/GPU
#   caches, history + download history, favicons, top sites, sessions.
# Keeps: Preferences / Secure Preferences / Local State (kiosk settings),
#   managed policies (/etc/opt/chrome), QZ Tray trust (~/.qz, /opt/qz-tray).
#
# Only runs while NO Chrome process exists (else exit 2, nothing deleted).
# Called by kiosk-watchdog.sh right before it starts Chrome when
#   - it is the first Chrome start since boot/login, or
#   - kiosk-shift-reset.sh asked for it (end of shift, ~03:30 ET).
# Never run it on a timer during the shift: the 03:05 shift report reads
# the WMS user from Local Storage (key "user") of packing.example.com.
# Journal tag: kiosk-clean. Run as ubuntu.
# =============================================================
set -u
PROFILE_ROOT="${KIOSK_PROFILE_ROOT:-/home/ubuntu/.config/google-chrome}"
P="$PROFILE_ROOT/Default"
log() { logger -t kiosk-clean "$1"; [ -t 1 ] && echo "$1"; return 0; }

if pgrep -x chrome >/dev/null 2>&1; then
  log "Chrome is running - nothing deleted"
  exit 2
fi
[ -d "$P" ] || { log "no profile at $P - nothing to do"; exit 0; }

# Option: keep Local Storage (WMS keeps work_station_id / whname / whnumber there).
# Create /home/ubuntu/.kiosk-clean-keep-localstorage if re-selecting the station
# after each clean is a problem; cookies + everything else are still cleared.
KEEP_LS=0; [ -e /home/ubuntu/.kiosk-clean-keep-localstorage ] && KEEP_LS=1
if [ "$KEEP_LS" -eq 1 ] && [ -d "$P/Local Storage" ]; then
  mv "$P/Local Storage" "$PROFILE_ROOT/.keep-local-storage.$$" || KEEP_LS=0
fi
before=$(du -sk "$P" 2>/dev/null | cut -f1)
cd "$P" || exit 1
# Files/dirs relative to Default/. Globs cover -journal / -wal files.
rm -rf -- \
  Cookies Cookies-journal Network/Cookies Network/Cookies-journal \
  "Network/Trust Tokens" "Network/Trust Tokens-journal" \
  "Network/Reporting and NEL" "Network/Reporting and NEL-journal" \
  "Network/Network Persistent State" "Network/SCT Auditing Pending Reports" \
  "Local Storage" "Session Storage" IndexedDB "Service Worker" \
  "File System" blob_storage databases "Shared Dictionary" WebStorage "Storage/ext" \
  Cache "Code Cache" GPUCache DawnCache DawnGraphiteCache DawnWebGPUCache \
  History History-journal "History Provider Cache" \
  Favicons Favicons-journal "Top Sites" "Top Sites-journal" "Visited Links" \
  Shortcuts Shortcuts-journal "Network Action Predictor" "Network Action Predictor-journal" \
  DIPS DIPS-journal DIPS-wal "Media History" "Media History-journal" \
  Sessions "Current Session" "Current Tabs" "Last Session" "Last Tabs" \
  "Download Service" "Platform Notifications" 2>/dev/null
# Profile-level caches outside Default/
rm -rf -- "$PROFILE_ROOT/GrShaderCache" "$PROFILE_ROOT/ShaderCache" "$PROFILE_ROOT/GraphiteDawnCache" \
          /home/ubuntu/.cache/google-chrome 2>/dev/null
[ "$KEEP_LS" -eq 1 ] && [ -d "$PROFILE_ROOT/.keep-local-storage.$$" ] && mv "$PROFILE_ROOT/.keep-local-storage.$$" "$P/Local Storage"
after=$(du -sk "$P" 2>/dev/null | cut -f1)
log "profile cleaned: Default ${before:-?} KB -> ${after:-?} KB (cookies, site data, service workers, caches, history removed; settings kept; local storage kept=$KEEP_LS)"
exit 0
