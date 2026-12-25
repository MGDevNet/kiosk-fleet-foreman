# Foreman Pi 5 provisioning (network install of kiosk Pis)

_Working end to end: `packing-pi-188b09` rebuilt to NVMe (2026-10-08) and
`packing-pi-0e5de7` (no NVMe) installed to its SD card (2026-10-09)._

## Who does what

| System | Role |
|---|---|
| **Foreman** (VM 104 on pve2, 10.0.50.97, Ubuntu 22.04, Foreman 3.19) | Inventory, Build mode, TFTP, renders per-host cloud-init, serves image + scripts at `http://10.0.50.97/pub/ws/` |
| **pve2** (10.0.50.11 since 2026-12-01; was .3) | NFS root for the netboot installer environment |
| **Meraki** | VLAN 50 DHCP, boot next-server 10.0.50.97 |

## How a (re)build works

1. Foreman: host → **Build** on.
2. `pi5-tftp-sync.timer` (every 15 s) links `/srv/tftp/<pi_serial>` → `pi5-installer`.
3. Pi bootloader (EEPROM `BOOT_ORDER=0xf162`) gets next-server 10.0.50.97 from
   Meraki, fetches firmware + kernel over TFTP, root over NFS from pve2.
4. `pi5-install.service` in the netboot OS:
   - refuses unless root is NFS, the target disk exists (NVMe, else SD) **and**
     Foreman returns the cloud-config for its MAC
     (`/unattended/provision?mac=…` → 200 only in Build mode, 405 otherwise);
   - streams `http://10.0.50.97/pub/ws/pi/ubuntu-pi-arm64.img.xz` to the disk;
   - writes `user-data` + `meta-data` to partition 1;
   - calls `/unattended/built?mac=…`, waits 45 s, reboots.
5. Sync job removes the link → TFTP fails fast → Pi boots its disk →
   cloud-init builds the kiosk (scripts + QZ Tray from Foreman `/pub/ws`). ~30 min.

With Build **off** there is no TFTP folder, so Pis boot their disk normally.

## Key files and paths

| Where | Path | What |
|---|---|---|
| Foreman | `/srv/tftp/pi5-installer/` | Pi OS boot files; `cmdline.txt` → `nfsroot=10.0.50.11:/srv/nfs/pi5-59188b09,vers=3,tcp` (was .3 until 2026-12-19: Pi netboot was broken from the 12-01 pve2 IP change until then) |
| Foreman | `/usr/local/sbin/pi5-tftp-sync` + `pi5-tftp-sync.{service,timer}` | Build mode → TFTP link |
| Foreman | `/usr/local/sbin/pi5-discover` + `pi5-discover.service` | Auto-register new Pis (Build off) |
| Foreman | `/etc/pi5-sync.conf` (600) | Foreman API creds |
| Foreman | `/root/pi5/kiosk-userdata.erb` | Template source, built from `cloud-init/packing-kiosk-pi5-arm64.yaml` |
| Foreman | `/var/www/html/pub/ws/pi/ubuntu-pi-arm64.img.xz`, `raspios-trixie-arm64-desktop.img.xz`, `qz-tray-2.2.6-arm64.run`, scripts | Served to Pis |
| pve2 | `/srv/nfs/pi5-59188b09` (rw to 10.0.50.0/24) | Netboot installer OS root |
| Installer OS | `/usr/local/sbin/pi5-install`, `pi5-install.service` | Disk installer |

Foreman objects: arch `aarch64`, OS `Ubuntu 24.04` (id 2), medium `Ubuntu ports`,
ptable `Pi5 image` (placeholder), template `Pi5 Kiosk user-data`, subnet
`lab-vlan50`, host group `pi5-kiosk`. Host parameter **`pi_serial`** = last 8
hex digits of the Pi serial.

## Runbooks

**Add a new Pi (normal way)** — network-boot it once on VLAN 50. It appears as
`packing-pi-<last 6 of serial>` with Build off. Click **Build**, power-cycle.

**Add a new Pi by hand**
```bash
# RUN ON: Foreman VM   USER: root
hammer host create --name <name> --hostgroup pi5-kiosk \
  --organization "Default Organization" --location "Default Location" \
  --managed true --build true \
  --interface "mac=<MAC>,primary=true,provision=true,managed=true" \
  --parameters pi_serial=<serial8>
```
Serial = last 8 hex of `grep Serial /proc/cpuinfo` (or the folder the Pi asks
for in `journalctl -fu tftpd-hpa`). MAC = `cat /sys/class/net/eth0/address`.

**Rebuild a Pi**
```bash
hammer host update --name <host>.lab.example --build true   # then power-cycle the Pi
```

**Change the kiosk cloud-init** — edit `cloud-init/packing-kiosk-pi5-arm64.yaml`, then:
```bash
# RUN ON: Foreman VM   USER: root
cd /root/Foreman_Deploy_Packing && git pull
bash foreman/pi5-update-template.sh
```
While GitLab is down (since 2026-11-13) use the rsync copy instead: `cd /home/itadmin/Foreman_Deploy_Packing && sudo bash foreman/pi5-update-template.sh` (see README).
If someone changed the template in the Foreman UI, first pull it back into
the repo: `bash foreman/pi5-update-template.sh --export`.

**Return a Pi to plain disk boot (no network attempt)**: EEPROM `BOOT_ORDER=0xf416`.

## Clean office Pi (Raspberry Pi OS desktop), added 2026-12-19

A second build option for **non-kiosk** Pis (office staff, tests): stock Raspberry Pi OS 13
"trixie" 64-bit **desktop** (labwc + Chromium), nothing from the packing kiosk.

| Foreman object | Value |
|---|---|
| Host group | **`pi5-office`** (lab-vlan50, lab.example, aarch64) |
| OS | `RaspberryPiOS` 13 trixie (id 3), medium `Raspberry Pi OS image`, ptable `Pi5 image` |
| Template | **`Pi5 Office Desktop user-data`** (id 163, default provision template of that OS) |
| Repo source | `cloud-init/office-desktop-pi5-arm64.yaml` → `sudo bash foreman/pi5-update-template.sh --office` |
| Image | `/pub/ws/pi/raspios-trixie-arm64-desktop.img.xz` (2026-12-18 release, sha256 in `.sha256`, origin in `.SOURCE`) |

How the image is chosen: the template's 2nd comment line `# pi5-image: <url>` tells
`pi5-install` which image to write (only `http://10.0.50.97/pub/ws/*.img.xz` accepted).
No such line (the kiosk template) = the Ubuntu kiosk image, as before.

**Build a clean office Pi**
1. Network-boot the Pi once on VLAN 50 → it appears as `packing-pi-<serial6>` (host group pi5-kiosk).
2. Foreman → the host → Edit → **Host group `pi5-office`** (rename it if you like, e.g. `office-pi-01`).
   ⚠ Also open the **Operating System** tab and check it says **RaspberryPiOS 13** (medium "Raspberry Pi OS image",
   ptable "Pi5 image"). Changing only the host group kept Ubuntu 24.04 on 2026-12-21 = the KIOSK would be installed.
   CLI: `hammer host update --name <host> --operatingsystem-id 3 --medium "Raspberry Pi OS image" --partition-table "Pi5 image"`
   Foreman also refuses Build (HTTP 500, "root_pass should not be blank / 8 characters") until a **Root password**
   (8+ chars) is set on host group pi5-office or on the host. → Submit.
3. **Build** → power-cycle. Image write ~5 min, then first boot (updates + Chromium) ~10-15 min, one reboot, desktop.

**What it sets up**
- `office`: desktop auto-login, no sudo. `itadmin`: sudo without password, SSH key of the IT laptop only
  (password SSH is off).
- Passwords: a **Root password** on host group pi5-office is REQUIRED by Foreman to Build; it (Foreman UI → Host group →
  Operating System). Then both users get it (Foreman puts only the hash in the user-data). Without it there
  are no password logins; set one later with `sudo passwd office`.
- Security updates automatic (unattended-upgrades), timezone America/New_York, US keyboard, IPv6 off,
  first-run wizard removed. Log: `/var/log/example-build.log`, cloud-init: `cloud-init status --long`.

**New image release**: download the newest `raspios_arm64` image to `/pub/ws/pi/`, check its sha256,
replace `raspios-trixie-arm64-desktop.img.xz` (keep the name, update `.sha256` + `.SOURCE`).

## Gotchas

- Pi 5 netboot ≠ PXE: the bootloader fetches `<serial8>/config.txt`,
  `kernel_2712.img`, dtb, `cmdline.txt` over TFTP; option 67 is ignored.
- Meraki **boot next-server must be 10.0.50.97**. With only option 66 the Pi got
  `Server-IP 10.0.50.1` and never reached Foreman.
- `rpi-eeprom-config` with no args shows the **running** config; changes appear after reboot.
- Foreman in an unprivileged LXC failed (no loop devices, no kernel NFS) — it must be a VM.
- Check `systemctl is-active tftpd-hpa` and `ss -ulnp | grep :69` if nothing boots.
- Foreman injects `hostname:` — the repo YAML must **not** contain its own `hostname:` line.
- QZ Tray on arm64 needs the arm64 build on `/pub/ws`; if it is missing cloud-init finishes but 8182 never listens.
- `degraded done` was the deprecated `chpasswd: list:` — use `chpasswd: users:`.
- Pi 5 has no RTC battery: cloud-init timestamps can show 1970; harmless.

## Open items

- Rename `/srv/nfs/pi5-59188b09` → `pi5-installer`, make it read-only (overlay)
  so several Pis can install at once; update `cmdline.txt`.
- Back up the Foreman VM (`vzdump 104`).
