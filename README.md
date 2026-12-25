# Foreman_Deploy_Packing

> Generic version of a system I built and run at work. Company names, addresses, hostnames, accounts and keys are examples: change them for your own network.

Zero-touch deployment of Ubuntu kiosk machines for Example Co packing stations
and receiving laptops using **Foreman**. Foreman network-installs Ubuntu;
cloud-init builds a locked-down Chrome kiosk with Zebra label printing,
QZ Tray, self-healing watchdogs, security-only updates and remote
management. Nothing to do by hand after clicking **Build**.

> **Station broken? → [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).** Run `sudo station-doctor` on the
> station: it diagnoses everything and prints the fix command for each problem. It works without the Fleet Console.
>
> **Deploy / rebuild a station →** TROUBLESHOOTING.md section 3. **Put a station on the standard →**
> `bash scripts/rollout-unified-standard.sh HOST`. **Pin Chrome →** `bash scripts/chrome-update.sh apply HOST`.


## Architecture

| Piece | Where | What it does |
|---|---|---|
| **Foreman 3.19** | VM 104 on pve2, **10.0.50.97** | Inventory, Build mode, TFTP (GRUB2 UEFI), autoinstall + cloud-init templates, file server `http://10.0.50.97/pub/ws/` |
| **pve2** | 10.0.50.3 | NFS root for the Pi 5 network installer |
| **Meraki** | VLAN 50 DHCP | Hands out IPs, boot next-server `10.0.50.97`, filename `grub2/grubx64.efi` |
| **MeshCentral** | 10.0.50.30 | Remote desktop / terminal / reboot |
| **monitor-metrics** | 10.0.50.10 | Prometheus + Grafana (node_exporter + kiosk-metrics on stations) |
| Kiosk URL | http://packing.example.com | WMS |
| Printer | Zebra ZD421 USB, "Pack Printer", 4x2 ZPL | |
| OS | Ubuntu 24.04 LTS (x86 autoinstall, Pi 5 noble raspi image) | |
| VLAN 50 (10.0.50.0/24) | provisioning + management | |
| VLAN 70 (10.0.70.0/24) | production; stations move here after install | netplan DHCP on all `en*` |

## Deploy a machine (day to day)

1. Plug it into VLAN 50 and network-boot it once. It registers itself in
   Foreman with **Build off**:
   - PC: `ws-<last 6 of MAC>` (host group `ws-packing`)
   - Pi 5: `packing-pi-<last 6 of serial>` (host group `pi5-kiosk`)
2. In Foreman: rename it if you want, pick the host group
   (`ws-packing`, `ws-receiving` or `pi5-kiosk`), click **⋮ → Build**.
3. Reboot it. HP PC: press **F12** at power-on. Pi: power-cycle.
4. It installs (~20–30 min), reports back, Build turns off. Normal reboots
   never reinstall. Move it to its VLAN 70 port.

Reinstall = Build in Foreman + reboot (F12 on HP).

## Which cloud-init

| Host group | File | Experience |
|---|---|---|
| `ws-packing` | `cloud-init/packing-kiosk-x86.yaml` | Openbox kiosk, Chrome locked to WMS, kiosk-watchdog |
| `ws-receiving` | `cloud-init/receiving-desktop-x86.yaml` | Normal GNOME desktop (GDM auto-login, Xorg), Chrome opens WMS, qz-watchdog |
| `pi5-kiosk` | `cloud-init/packing-kiosk-pi5-arm64.yaml` | Openbox kiosk, Chromium `--app` loop, xbindkeys lockdown, qz-watchdog |

All three install QZ Tray + the custom jar, Zebra fonts, printer scripts,
printer-watchdog cron, qz-probe cron, MeshCentral agent and the security-only
update policy. All three disable **and mask** `cups-browsed` and remove the QZ
installer's `/etc/xdg/autostart/qz-tray.desktop` (only the watchdog launches
QZ). The two x86 YAMLs also mask `systemd-networkd-wait-online` (NetworkManager
runs the network there; it added 2 min to every boot). The Pi keeps it.

**After editing any cloud-init or script** (Foreman VM, root):

```bash
cd /root/Foreman_Deploy_Packing && git pull
bash foreman/pi5-update-template.sh --export   # first: catch template edits made in the Foreman UI (review git diff)
bash foreman/publish-pub-ws.sh        # scripts -> /pub/ws, x86 YAMLs -> Foreman template
bash foreman/pi5-update-template.sh   # Pi YAML -> "Pi5 Kiosk user-data"
```

> **GitLab is back (2026-12-22):** this repo lives at
> `gitlab.example.com/it-team/Foreman_Deploy_Packing` Publishing is the **automatic** CI job `publish-to-foreman`
> on `main`: it runs by itself after the checks pass (LAN handbook guide 10). Emergency without GitLab, publish from a copy:
>
> ```bash
> # RUN ON: WSL, in the repo
> rsync -a --exclude .git --exclude logs ./ itadmin@10.0.50.97:/home/itadmin/Foreman_Deploy_Packing/
> # RUN ON: Foreman VM   USER: itadmin (sudo)
> cd ~/Foreman_Deploy_Packing
> sudo bash foreman/pi5-update-template.sh --export   # compare with the rsynced YAML before going on
> sudo bash foreman/publish-pub-ws.sh
> sudo bash foreman/pi5-update-template.sh
> ```

## QZ Tray — critical notes

1. **Never run the raw jar.** `java -jar qz-tray.jar` dies unpredictably
   (2 hours to 3 days). Install stock QZ Tray **2.2.6** (`qz.sh`, pinned: the
   custom jar needs Java 11), then swap in the custom jar.
2. **Ownership + perms are mandatory.** If `/opt/qz-tray` is owned by root or
   the jar isn't executable, QZ Tray hangs silently and never binds 8182.
   ```bash
   sudo chown -R ubuntu:ubuntu /opt/qz-tray
   sudo chmod 755 /opt/qz-tray/qz-tray.jar
   ```
3. `trayer` must run before QZ Tray; the `/usr/local/bin/gconftool-2` stub is
   needed on 24.04. Launch via `/opt/qz-tray/qz-tray`.

Run `scripts/kiosk-check.sh` on a station to verify all of the above.

## Runtime self-healing

`kiosk-watchdog.sh` (x86 packing) runs from openbox autostart: launches trayer →
QZ Tray → Chrome, then every ~5 s restarts whichever is down.
`qz-watchdog.sh` (receiving, and Pi 5 from openbox autostart) does the same for
QZ Tray only. Both start QZ only when no `qz-tray.jar` process exists; a QZ
that is still starting gets 60 s to open port 8182, then it is killed and
restarted (prevents two QZ instances at boot).
`printer-watchdog.sh` (cron, every 30 s, as ubuntu) reads the Zebra serial from
USB sysfs (vendor `0a5f`, no `lpinfo`), compares it with "Pack Printer" in
printers.conf and on a mismatch runs `change-printer.sh` + the fonts.
`printer-watchdog.sh --check` only reports (`OK` / `WOULD RECONFIGURE`).
`change-printer.sh` stops CUPS, rewrites the queue, starts CUPS, then sets the
label format, speed 6 / darkness 23 and prints a test label. **Any manual
printer/CUPS change follows the same order:** stop CUPS → change → start CUPS →
queue enabled, label settings, fonts, test label.
`qz-probe.sh` (cron, every minute) logs a read-only QZ health line:
`journalctl -t qz-probe`.

## Project structure

```
Foreman_Deploy_Packing/
├── README.md
├── .gitignore
├── .gitlab-ci.yml                     # lint + publish to Foreman (company GitLab)
├── cloud-init/
│   ├── packing-kiosk-x86.yaml         # host group ws-packing  (Foreman: /root/ws/kiosk.yaml)
│   ├── receiving-desktop-x86.yaml     # host group ws-receiving (Foreman: /root/ws/receiving.yaml)
│   └── packing-kiosk-pi5-arm64.yaml   # host group pi5-kiosk   (template "Pi5 Kiosk user-data")
├── foreman/
│   ├── publish-pub-ws.sh              # publish scripts + x86 cloud-init to Foreman, check /pub/ws
│   └── pi5-update-template.sh         # push / --export the Pi template
├── scripts/                           # all served at http://10.0.50.97/pub/ws/
│   ├── change-printer.sh              # printer swap (stop CUPS -> queue -> start CUPS -> settings -> test label)
│   ├── printer-watchdog.sh            # auto printer detection via USB sysfs (cron, 30 s; --check)
│   ├── install-chinese-fonts.sh       # load Zebra fonts, speed 6 / darkness 23
│   ├── change-speed.sh                # set speed 6 / darkness 23 only
│   ├── kiosk-watchdog.sh              # self-healing Chrome + QZ Tray (x86 packing)
│   ├── qz-watchdog.sh                 # self-healing QZ Tray only (receiving, Pi 5)
│   ├── deploy-watchdog-browsed.sh     # bring EXISTING stations to the watchdog/cups-browsed/qz-probe standard (pilot|fleet|rollback)
│   ├── qz-probe.sh                    # read-only QZ health line every minute (all stations)
│   ├── kiosk-check.sh                 # health check / diagnostics
│   ├── kiosk-metrics.sh               # Prometheus textfile collector
│   └── update-policy.sh               # security-only updates, no auto-reboot
├── docs/
│   ├── foreman-setup.md               # Foreman server, file serving, admin setup A–J
│   ├── foreman-pi5-provisioning.md    # Pi 5 network install details
│   ├── architecture.html              # one-page architecture view
```

Not in git (binaries, keep them on Foreman in `/var/www/html/pub/ws/`):
`qz-tray.jar`, `qz-tray-2.2.6-arm64.run` / `qz-tray-arm64.tar.gz`,
`fonts/*`, Ubuntu installer files, Pi image. (`install-chinese-fonts.sh` is in
`scripts/` and published like the other scripts.)

## Known issues & fixes

| Symptom | Fix |
|---|---|
| QZ Tray hangs, never binds 8182 | /opt/qz-tray owned by root or jar not executable → chown ubuntu + chmod 755 |
| QZ Tray dies after hours | raw java -jar → proper install + launcher |
| QZ Tray jar crashes on new install | QZ newer than 2.2.6 bundles Java 25 → keep `qz.sh` pinned to 2.2.6 |
| gconftool-2 not found | gconf2 removed in 24.04 → stub (in cloud-init) |
| chromium needs snap store (x86) | use Google Chrome .deb from dl.google.com |
| lpadmin rejects "Pack Printer" | names with spaces → edit printers.conf directly |
| Printer swap not detected | watchdog needs sudo to read printers.conf; run `printer-watchdog.sh --check` |
| Duplicate Zebra queues appear | cups-browsed running → `systemctl disable --now cups-browsed && systemctl mask cups-browsed`; remove the extra queue with the stop-CUPS procedure above |
| Two QZ Tray JVMs after boot | old kiosk-watchdog + `/etc/xdg/autostart/qz-tray.desktop` → new watchdog, remove the autostart entry |
| x86 boot takes ~2 min longer than needed | `systemd-networkd-wait-online` timing out → mask it (x86 only) |
| Machine keeps VLAN 50 IP after move | cloud-init rewrites netplan to DHCP on `e*` |
| Pi never reaches Foreman (Server-IP 10.0.50.1) | Meraki **boot next-server 10.0.50.97** (option 66 alone is not enough) |
| HP PC always network-boots / reinstall order lost | BIOS: OS Boot Manager above Network Boot; reinstall with F12 |
| Machine reinstalls on every reboot | Build is still on → turn Build off in Foreman |
| Edited script/YAML not reaching machines | rerun `foreman/publish-pub-ws.sh` (and `pi5-update-template.sh` for Pi) |
| cloud-init `degraded done` | deprecated `chpasswd: list:` → use `chpasswd: users:` |

## Pre-build checklist (Foreman VM, root)

```bash
bash foreman/publish-pub-ws.sh          # ends with "All x86 deploy files served"
hammer host list                        # machine is there, correct host group
journalctl -t ws-discover -t pi5-discover -f   # auto-registration log
journalctl -fu tftpd-hpa                       # what a booting machine requests
```
