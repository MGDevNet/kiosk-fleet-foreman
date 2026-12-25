#!/bin/bash
# =============================================================
# Example Co - update policy for every Ubuntu station (x86 + Pi 5)
#   SECURITY updates only, in the background, never rebooting.
#   Everything else stays on the version that was installed.
#   No "new Ubuntu release" (26.04) prompts, banners or pop-ups.
# Runs automatically at the end of first-boot setup (cloud-init).
# For machines already deployed: run once as root, or push it as a
# MeshCentral command. Idempotent - safe to run again.
# Log: /var/log/update-policy.log
# =============================================================
set -u
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
LOG=/var/log/update-policy.log
say(){ echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }
export DEBIAN_FRONTEND=noninteractive
say "=== update policy starting on $(hostname) ==="

# 1) unattended-upgrades applies the security updates
dpkg -s unattended-upgrades >/dev/null 2>&1 || { apt-get update -qq; apt-get install -y unattended-upgrades; }

# 2) Security pocket only, never reboot, never touch kiosk-critical packages
cat > /etc/apt/apt.conf.d/50unattended-upgrades <<'UAU'
// Example Co stations - security-only policy (update-policy.sh)
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}-security";
    "${distro_id}ESMApps:${distro_codename}-apps-security";
    "${distro_id}ESM:${distro_codename}-infra-security";
};
// Kiosk-critical: only change these by redeploying from Foreman
Unattended-Upgrade::Package-Blacklist {
    "google-chrome-stable";
    "chromium";
    "openjdk-11-";
    "lightdm";
    "cups";
    "openbox";
    "linux-";          // kernels: no boot or driver surprises
};
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "false";
Unattended-Upgrade::Remove-Unused-Dependencies "false";
Unattended-Upgrade::MinimalSteps "true";
UAU

cat > /etc/apt/apt.conf.d/20auto-upgrades <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::Download-Upgradeable-Packages "0";
APT::Periodic::AutocleanInterval "7";
APT
systemctl enable --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1 || true
say "security-only unattended-upgrades: on"

# 3) Hold kiosk-critical packages so even a manual 'apt upgrade' skips them
for pkg in google-chrome-stable chromium-browser openjdk-11-jdk openjdk-11-jre openjdk-11-jre-headless lightdm cups cups-daemon openbox; do
  dpkg -s "$pkg" >/dev/null 2>&1 && apt-mark hold "$pkg" >/dev/null && say "held $pkg"
done

# 4) Google Chrome's own updater (separate from unattended-upgrades)
rm -f /etc/cron.daily/google-chrome
echo 'repo_add_once="false"' > /etc/default/google-chrome
for f in /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/google-chrome.sources; do
  [ -f "$f" ] && mv "$f" "$f.disabled" && say "disabled Chrome repo $f"
done

# 5) Snaps (Chromium on the Pi, any desktop snaps) refresh on their own - hold them
if command -v snap >/dev/null 2>&1; then
  snap refresh --hold >/dev/null 2>&1 && say "snap auto-refresh: held" || say "snap hold FAILED"
fi

# 6) No 'new Ubuntu release' prompts (e.g. 26.04) - anywhere
mkdir -p /etc/update-manager
if [ -f /etc/update-manager/release-upgrades ]; then
  sed -i 's/^Prompt=.*/Prompt=never/' /etc/update-manager/release-upgrades
else
  printf '[DEFAULT]\nPrompt=never\n' > /etc/update-manager/release-upgrades
fi
#    clear any cached "new release available" notice
rm -f /var/lib/ubuntu-release-upgrader/release-upgrade-available \
      /var/lib/update-notifier/release-upgrade-available \
      /var/lib/update-notifier/updates-available
#    silence the login / SSH banner (MOTD)
for f in /etc/update-motd.d/91-release-upgrade /etc/update-motd.d/90-updates-available; do
  [ -f "$f" ] && chmod -x "$f"
done
#    Ubuntu Pro / ESM adverts in apt output
command -v pro >/dev/null 2>&1 && pro config set apt_news=false >/dev/null 2>&1 || true
say "release-upgrade prompts: off ($(grep ^Prompt /etc/update-manager/release-upgrades))"

#    no firmware auto-refresh
systemctl mask --now fwupd-refresh.timer >/dev/null 2>&1 || true

# 7) No update pop-ups on ANY desktop
#    update-notifier autostart (Openbox/lightdm kiosks AND GNOME laptops)
if [ -f /etc/xdg/autostart/update-notifier.desktop ]; then
  grep -q '^Hidden=true' /etc/xdg/autostart/update-notifier.desktop \
    || echo 'Hidden=true' >> /etc/xdg/autostart/update-notifier.desktop
  say "update-notifier autostart: hidden"
fi
pkill -f update-notifier 2>/dev/null || true
#    GNOME Software downloads/notifications (receiving laptops)
if command -v dconf >/dev/null 2>&1; then
  mkdir -p /etc/dconf/profile /etc/dconf/db/local.d
  [ -f /etc/dconf/profile/user ] || printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
  cat > /etc/dconf/db/local.d/00-no-updates <<'DCONF'
[org/gnome/software]
download-updates=false
download-updates-notify=false
allow-updates=false

[com/ubuntu/update-notifier]
no-show-notifications=true
DCONF
  dconf update && say "desktop update pop-ups: off"
fi

# 8) Report
say "held packages: $(apt-mark showhold | tr '\n' ' ')"
unattended-upgrade --dry-run 2>&1 | grep -iE 'Allowed origins|Packages that will be upgraded|No packages' | tee -a "$LOG" || true
say "unattended-upgrades: $(systemctl is-enabled unattended-upgrades 2>/dev/null || echo missing)"
say "=== update policy done: security only, no auto-reboot, no release prompts, versions frozen ==="
