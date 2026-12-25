#!/bin/bash
# =============================================================
# Example Co - Push the Pi 5 kiosk cloud-init into Foreman
#
# RUN ON: Foreman VM 10.0.50.97      USER: root
# USAGE:  bash foreman/pi5-update-template.sh            # repo file -> Foreman
#         bash foreman/pi5-update-template.sh --export   # Foreman -> repo file
#         add --office (first) for the clean office desktop template
#
# Template: "Pi5 Kiosk user-data" (host group pi5-kiosk), or with --office
#   "Pi5 Office Desktop user-data" (host group pi5-office, OS RaspberryPiOS 13;
#   each "#__PASSWD__" line in the repo YAML becomes passwd: <Foreman root password hash>,
#   only when a root password is set on the host).
# Foreman injects hostname + manage_etc_hosts after #cloud-config.
# Run --export first if someone edited the template in the Foreman UI,
# so the repo keeps the version that actually works.
# =============================================================
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO/cloud-init/packing-kiosk-pi5-arm64.yaml"
T="Pi5 Kiosk user-data"; ERB=/root/pi5/kiosk-userdata.erb
if [ "${1:-}" = "--office" ]; then
  SRC="$REPO/cloud-init/office-desktop-pi5-arm64.yaml"; T="Pi5 Office Desktop user-data"; ERB=/root/pi5/office-userdata.erb; shift
fi
mkdir -p /root/pi5

if [ "${1:-}" = "--export" ]; then
  hammer template dump --name "$T" > "$ERB"
  sed -e '/^hostname: <%= @host.shortname %>$/d' -e '/^manage_etc_hosts: true$/d' \
      "$ERB" | perl -0pe 's/<% if \@host\.root_pass\.present\? -%>\n( *)passwd: <%= \@host\.root_pass %>\n<% end -%>\n/$1#__PASSWD__\n/g' > "$SRC"
  echo "exported live template to $SRC - review with git diff, then commit"
  exit 0
fi

sed -e '1a hostname: <%= @host.shortname %>\nmanage_etc_hosts: true' \
    "$SRC" | perl -pe 's/^( *)#__PASSWD__$/<% if \@host.root_pass.present? -%>\n$1passwd: <%= \@host.root_pass %>\n<% end -%>/' > "$ERB"
hammer template update --name "$T" --file "$ERB"
echo "updated Foreman template \"$T\" from $SRC"
