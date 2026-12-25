# Foreman setup — server, file serving and one-time admin steps

Foreman (VM 104 on pve2, **10.0.50.97**, Ubuntu 22.04, Foreman 3.19) is the
only deployment server.  Commands say where to run them and as which user.

## 1. What Foreman serves (`/var/www/html/pub/ws/` = `http://10.0.50.97/pub/ws/`)

| File | Source | Used by |
|---|---|---|
| change-printer.sh, printer-watchdog.sh, kiosk-check.sh, kiosk-watchdog.sh, qz-watchdog.sh, qz-probe.sh, install-chinese-fonts.sh, kiosk-metrics.sh, update-policy.sh (every `scripts/*.sh`) | `scripts/` in this repo (published by `foreman/publish-pub-ws.sh`) | all cloud-inits |
| qz-tray.jar | custom 17 MB jar from the dev team (not in git) | x86 |
| qz-tray-2.2.6-arm64.run (or qz-tray-arm64.tar.gz) | arm64 QZ Tray build (not in git) | Pi |
| fonts/Msung.FNT, fonts/Msung24BitMapGB2312.FNT, fonts/GB.ZSU, fonts/Test-UTF8.txt | Zebra fonts (not in git) | all cloud-inits |
| monitoring/node_exporter-1.8.2.linux-amd64.tar.gz | Prometheus release | monitoring roll-out |
| ubuntu/noble-live-amd64.iso + ubuntu/noble-live-amd64/casper/{vmlinuz,initrd} | Ubuntu 24.04 live server | x86 autoinstall medium |
| pi/ubuntu-pi-arm64.img.xz | Ubuntu noble raspi image | Pi installer |

Check everything is served:

```bash
# RUN ON: Foreman VM   USER: root
cd /root/Foreman_Deploy_Packing && bash foreman/publish-pub-ws.sh
```

Temporary (since 2026-11-13): GitLab's public front is down, so `/root/Foreman_Deploy_Packing` is stale. The repo is rsynced from WSL to `itadmin@10.0.50.97:/home/itadmin/Foreman_Deploy_Packing` and published from there with `sudo bash foreman/publish-pub-ws.sh` and `sudo bash foreman/pi5-update-template.sh` (run `--export` first). The itadmin key and `/etc/sudoers.d/90-itadmin-nopasswd` are temporary; remove the sudoers file once GitLab is back. See README, "After editing any cloud-init or script".

## 2. Host groups and templates

| Host group | Template | Cloud-init in repo |
|---|---|---|
| `ws-packing` | Workstation autoinstall user-data (+ Preseed default PXEGrub2 Autoinstall) | `cloud-init/packing-kiosk-x86.yaml` → `/root/ws/kiosk.yaml` |
| `ws-receiving` | same template, receiving branch | `cloud-init/receiving-desktop-x86.yaml` → `/root/ws/receiving.yaml` |
| `pi5-kiosk` | Pi5 Kiosk user-data | `cloud-init/packing-kiosk-pi5-arm64.yaml` → `/root/pi5/kiosk-userdata.erb` |

The x86 template wraps the cloud-init into Ubuntu autoinstall, adds the
`ubuntu` user and `hostname: <%= @host.shortname %>`, fixes the EFI boot
order and calls `/unattended/built` at the end so Build turns itself off.

## 3. One-time admin setup (done in the lab — keep for rebuilds)

| Step | Run on | User | What |
|---|---|---|---|
| A | Foreman VM | root | Put the Ubuntu 24.04 installer in `/pub/ws/ubuntu/` (below) |
| B | Foreman VM | root | `/root/ws-setup.sh`: x86 template, medium, host groups `ws-packing` / `ws-receiving`, GRUB2 UEFI. Rerun after editing a YAML (`publish-pub-ws.sh` does it for you) |
| C | pve2 10.0.50.3 | root | Pi installer writes NVMe if present, else SD card |
| D | Foreman VM | root | `pi5-discover` service: new Pis register themselves (Build off) |
| E | any Pi 5 on Ubuntu | ubuntu | Bootloader SD card for brand-new Pis (optional) |
| F | Meraki dashboard | — | VLAN 50 DHCP boot options (below) |
| G | Foreman VM | root | `ws-discover` service: new PCs register themselves (Build off) |
| I | any station | root / MeshCentral | `update-policy.sh` for machines installed before the policy was in the cloud-init |
| J | Foreman VM | root | Add the same update policy to the Pi template (already in `packing-kiosk-pi5-arm64.yaml`) |

### A. Ubuntu installer on Foreman

```bash
# RUN ON: Foreman VM   USER: root
mkdir -p /var/www/html/pub/ws/ubuntu && cd /var/www/html/pub/ws/ubuntu
ISO=$(curl -s https://releases.ubuntu.com/noble/ | grep -o 'ubuntu-24\.04\.[0-9]*-live-server-amd64\.iso' | sort -uV | tail -1); echo "$ISO"
wget -c "https://releases.ubuntu.com/noble/$ISO" -O noble-live-amd64.iso
apt-get install -y libarchive-tools
mkdir -p noble-live-amd64 && bsdtar -xf noble-live-amd64.iso -C noble-live-amd64 casper/vmlinuz casper/initrd
chmod -R a+rX /var/www/html/pub/ws
for u in ubuntu/noble-live-amd64.iso ubuntu/noble-live-amd64/casper/vmlinuz ubuntu/noble-live-amd64/casper/initrd; do
  printf '%-50s ' "$u"; curl -s -o /dev/null -w '%{http_code}\n' "http://10.0.50.97/pub/ws/$u"
done
```

The installation medium in Foreman must point to Foreman:

```bash
hammer medium update --name "Ubuntu 24.04 live amd64" --path "http://10.0.50.97/pub/ws/ubuntu/noble-live-amd64/"
hammer medium info --name "Ubuntu 24.04 live amd64" | grep -i path
```

### B. Workstation template

`/root/ws-setup.sh` (admin script B) needs `/root/ws/kiosk.yaml` and
`/root/ws/receiving.yaml`. `foreman/publish-pub-ws.sh` copies them from the
repo and reruns it. In the script the medium line must use
`--path "http://10.0.50.97/pub/ws/ubuntu/noble-live-amd64/"`.

### C. pve2 — Pi installer to NVMe or SD

```bash
# RUN ON: pve2   USER: root
F=/srv/nfs/pi5-59188b09/usr/local/sbin/pi5-install
cp -n "$F" "$F.bak"
sed -i 's|^DISK=/dev/nvme0n1$|if [ -b /dev/nvme0n1 ]; then DISK=/dev/nvme0n1; else DISK=/dev/mmcblk0; fi|' "$F"
bash -n "$F" && grep -n 'DISK=' "$F"
```

The Pi image URL inside `pi5-install` must be
`http://10.0.50.97/pub/ws/pi/ubuntu-pi-arm64.img.xz`:

```bash
grep -n 'http://' "$F"
# if it still shows 10.0.50.99, edit that one URL by hand (nano "$F"), then:
bash -n "$F" && grep -n 'http://' "$F"
```

### D / G. Auto-registration

New Pis (`pi5-discover`) and PCs (`ws-discover`) that network-boot on VLAN 50
appear in Foreman with Build off. Nothing installs until someone clicks Build.
With Build off a PC gets the default GRUB menu and boots its own disk; a Pi
gets no TFTP folder and boots NVMe/SD.

```bash
journalctl -t ws-discover -t pi5-discover -f
```

### F. Meraki — VLAN 50 DHCP

- Boot options: **enabled**
- **Boot next-server: `10.0.50.97`** (the Pi bootloader uses this; option 66 alone is not enough)
- Boot filename: `grub2/grubx64.efi` (PCs use it; Pis ignore it)
- Option 66 (text) `10.0.50.97` may stay; no custom option 67
- Fixed server IPs (10.0.50.1–10.0.50.100) outside the pool

### Per machine, once

- **Pi:** `BOOT_ORDER=0xf162`, no `TFTP_IP`. On a Pi already running Ubuntu:
  `sudo -E rpi-eeprom-config --edit`, then reboot. Blank Pi: boot once from
  the bootloader card (step E).
- **HP PC (BIOS F10):** UEFI mode, UEFI IPv4 PXE on, Secure Boot off, and
  **Advanced → Boot Options → UEFI Boot Order: OS Boot Manager above Network
  Boot**. Reinstall = Build in Foreman + **F12** at power-on.

## 4. Useful checks (Foreman VM, root)

```bash
hammer host list                                 # all machines
hammer host update --name <host>.lab.example --build true   # reinstall from CLI
journalctl -fu tftpd-hpa                         # what booting machines request
ls /srv/tftp/grub2/ | grep <mac-with-dashes>     # PC install menu exists only while Build is on
systemctl is-active tftpd-hpa pi5-discover ws-discover pi5-tftp-sync.timer
```

