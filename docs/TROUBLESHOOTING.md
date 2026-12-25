# Packing station troubleshooting: by hand, station by station

This guide works **even if the Fleet Console, Prometheus or the IT laptop are down**. Everything runs on the station itself.

## 0. How to get a terminal on the station
| Way | How |
|---|---|
| At the station | `Ctrl+Alt+T` usually does not work in the kiosk. Press `Ctrl+Alt+F3`, log in as `ubuntu` (password: ask IT / 1Password). `Ctrl+Alt+F1`/`F7` goes back to the kiosk screen. |
| MeshCentral | https://10.0.50.30:4430 → the station → **Terminal** |
| From the IT laptop | `ssh WS-Pack-Fresh07` (aliases in `~/.ssh/config`) |
| From any Linux PC | `ssh ubuntu@<station IP>`. The IPs are in the handbook, guide 1. |

## 1. Always start with the diagnosis
```bash
sudo station-doctor
```
- It checks the network/WMS, the Zebra, the queue, stuck labels, Chrome, QZ Tray, the watchdog, the nightly clean, memory, disk and the standard.
- **Every FAIL/WARN prints the exact fix command under it.**
- Not installed yet (older station)? Run it from the IT laptop:
  `ssh WS-Pack-Fresh07 'sudo bash -s' < scripts/station-doctor.sh`

**Shift rule (4 PM – 3 AM):** `printer`, `clear-queue`, `test-label` and `dns` are safe anytime. `printer-reset`, `qz`, `chrome`, `kiosk` and `reboot` interrupt the packer, so the script asks **"Is the station free? type YES"** first.

---

## 2. Problems and fixes

### Labels do not print
1. `sudo station-doctor` and look at the **Printer (Zebra)** block.
2. **"Zebra on USB: not detected"**:
   - Turn the Zebra on.
   - Reseat the USB cable at **both** ends, or try another USB port on the PC.
   - Then run `sudo station-doctor printer`.
3. **"Queue DISABLED"**: run `sudo station-doctor printer`. It re-enables and accepts the queue.
4. **"Labels waiting: N stuck"**:
   - Check paper and ribbon. Check the Zebra is not paused (press the PAUSE button once).
   - Then run `sudo station-doctor clear-queue`. The packer has to reprint those labels.
5. **Test the printer:** `sudo station-doctor test-label`.
6. **Still nothing, or the queue is missing or wrong**, outside the shift or when the station is free:
   - Run `sudo station-doctor printer-reset`. It stops CUPS, re-creates the Zebra queue by serial and starts CUPS.
7. **Zebra keeps disconnecting** ("USB drops 24 h" ≥ 4): replace the USB cable, use another port, and check the Zebra power cable.

### Login page does not appear / WMS stuck / "white page"
1. `sudo station-doctor`. Is the **WMS** check HTTP 200?
   - **No** → run `sudo station-doctor dns`. If every station fails, it is a network or WMS outage: call IT.
2. **Yes** → the browser holds old cookies. When the packer is free, run `sudo station-doctor chrome`.
   - It cleans the profile and Chrome reopens on the WMS login.
   - This is what the **03:30 nightly clean** does automatically.

### Screen shows a desktop / no kiosk / Chrome closed
- Run `sudo station-doctor kiosk`. It restarts the kiosk watchdog, which brings Chrome and QZ back.
- If Chrome stays down, run `sudo station-doctor reboot`.

### "Cannot connect to QZ" / printing errors in the WMS
- Run `sudo station-doctor qz`. QZ restarts and port 8182 comes back in about 10 s.
- **"2 copies running"** → the same command, then have IT re-run the unified standard (it removes the second autostart).

### Station very slow / freezes
- `sudo station-doctor` → look at **Memory free**. Under 10 % means Chrome has grown. Outside the shift, run `sudo station-doctor chrome`.
- **Disk used** over 90 % → run `sudo station-doctor disk`.

### The PC turns off by itself
- A short press of the power button is **ignored on purpose**, so packers cannot turn it off by mistake.
- Sudden power-offs come from **power**: check the power cord, the power strip or the outlet. Fresh05's power supply died this way in December 2026.
- After boot, check whether the last shutdown was clean: `journalctl -b -1 -n 5`. A log that just ends means power loss.

### Station offline (no network)
- Check the network cable and the link light on the PC and the switch.
- If the PC is on but has no IP (`hostname -I` empty), reboot it.
- **VLAN:** production stations live on **VLAN 70**. A port on VLAN 50 gives a 10.0.50.x address; that port is only used to rebuild.

---

## 3. When nothing helps: rebuild the station (about 30 min, same table, same peripherals)
Outside the shift:
1. **Foreman** (https://10.0.50.97):
   - Find the host (`ws-pack-<name>`).
   - If it is missing, create it in host group `ws-packing` with the PC's MAC (`ip link` on the station).
   - Turn **Build ON**.
2. Move the station's switch port to **VLAN 50**.
3. Reboot the PC → **F12 / boot menu → UEFI IPv4 network boot**. Ubuntu, the kiosk, QZ, Zebra, the unified standard, Chrome, fleet-action, station-doctor and the IT laptop SSH key all install automatically.
   - **If it flashes and boots the old disk:** **Secure Boot** is on. Turn it off in the BIOS (HP: F10 → Security/Advanced → Secure Boot Configuration → Secure Boot **Disable**, Legacy Support **Disable**, UEFI IPv4 PXE **Enable**, then F10 save and type the 4-digit code if asked). This was Fresh16 on 2026-12-24.
   - **Do not move the port back** until the first-boot kiosk setup finishes: about 10–15 min after "built". `cloud-init status` must show done; the station then shows the WMS login.
4. When it shows the WMS login, move the port back to **VLAN 70** and reboot once. Check that the Zebra and scanner are plugged in (`lsusb`).
5. **IT afterwards:**
   - Since 2026-12-24 the install already adds split DNS, node_exporter + kiosk metrics, Alloy and Wazuh, and the Zebra gets speed 6 / darkness 23 by itself when plugged in.
   - Add the new IP to Prometheus (`/etc/prometheus/targets/packing-stations.yml` on 10.0.50.10; file_sd reloads by itself).
   - Add it to `~/.ssh/config` and the inventory.
   - Run `sudo station-doctor` → 0 problems.

## 4. IT: put an existing station on the standard
From the IT laptop, in this repo:
```bash
bash scripts/rollout-unified-standard.sh WS-Pack-Fresh07     # one station; checks itself, stops at the first failure
bash scripts/chrome-update.sh apply WS-Pack-Fresh07          # pinned Chrome (outside the shift)
```

## 5. Where the logs are (on the station)
| What | Command |
|---|---|
| station-doctor / Fleet Console actions | `journalctl -t station-doctor -t fleet-action` |
| kiosk watchdog (Chrome/QZ restarts) | `journalctl -t kiosk-watchdog --since today` |
| nightly clean | `journalctl -t kiosk-shift-reset -t kiosk-clean --since -2d` |
| printer | `journalctl -u cups --since today`, `lpstat -t` |
| QZ Tray | `journalctl -t qz-probe --since -1h` |
