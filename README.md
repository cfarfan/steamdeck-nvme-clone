<div align="center">

# 🎮 steamdeck-nvme-clone

**Interactive [`gum`](https://github.com/charmbracelet/gum)-powered wizard to upgrade your Steam Deck SSD via a USB-C NVMe enclosure — no SteamOS reinstall, no redownloading games.**

*Clones your entire SteamOS drive (all 8 partitions, games, shader caches, Flatpaks, EmuDeck, and settings) directly onto a larger 2230 NVMe SSD and automatically expands `/home` to 100%.*

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![SteamOS](https://img.shields.io/badge/SteamOS-3.x-1A9FFF.svg?logo=steam)](https://store.steampowered.com/steamos)
[![Bash](https://img.shields.io/badge/Shell-Bash%20%2B%20Gum-89E051.svg?logo=gnubash)](deck-clone.sh)
[![Safe](https://img.shields.io/badge/Safety-USB--only%20%2B%20Dry%20Run-2ea44f.svg)](#-safety-guarantees)

</div>

---

## ✨ Why Use This?

Upgrading your Steam Deck's internal SSD normally means either flashing a recovery USB and re-downloading hundreds of gigabytes of games, or carefully typing destructive `dd`, `sgdisk`, `parted`, `e2fsck`, and `resize2fs` commands on a tiny on-screen keyboard.

`steamdeck-nvme-clone` wraps the entire workflow into a **safe, interactive terminal wizard** you can drive comfortably from your **laptop over SSH** (or locally in Konsole):

- **🧭 Guided `gum` TUI** — clean interactive prompts, drive picker, and confirmations (gracefully falls back to plain Bash if `gum` isn't installed).
- **🖥️ Remote SSH mode** — run from your Linux/macOS laptop so you never have to type long commands on the Steam Deck's on-screen keyboard.
- **🛡️ Multi-layer safety checks** — only shows USB drives (`TRAN=usb`), verifies the target is unmounted and ≥ source size, inhibits sleep during `dd`, and requires typing the target device name before writing a single byte.
- **📈 Automatic `/home` expansion** — relocates the backup GPT header (`sgdisk -e`), resizes partition 8 to `100%`, checks the `ext4` journal (`e2fsck`), and grows the filesystem (`resize2fs`) so the full 1 TB / 2 TB is ready on first boot.
- **♻️ Idempotent & re-runnable** — if you run `./deck-clone.sh` again on an already-cloned drive, it detects the existing SteamOS partitions and lets you exit cleanly, resume expansion only, or do a fast incremental `rsync` of `/home` instead of rewriting the whole disk.

---

## 🔄 Workflow Overview

```mermaid
flowchart LR
    A["1. Enable SSH\non Steam Deck"] --> B["2. Plug 2230 NVMe\nin USB-C Enclosure"]
    B --> C["3. Run ./deck-clone.sh\n(dd + GPT + resize2fs)"]
    C --> D["4. Shut Down &\nEject microSD Card!"]
    D --> E["5. Swap Internal SSD\n& Boot SteamOS"]
```

---

## 🧰 What You Need

- A **M.2 2230 NVMe SSD** (1 TB or 2 TB, single-sided)
- An **external USB-C NVMe enclosure** (USB 3.2 Gen 2 recommended for 350–600 MB/s)
- A **PH1 screwdriver** + plastic opening pick (for the physical swap)
- **Battery ≥ 60%** on the Steam Deck (or a USB-C hub with Power Delivery passthrough)
- *(Optional, for remote mode)* A Linux or macOS computer on the same Wi-Fi network

### ⏱️ Estimated Time & Battery Usage (512 GB → 2 TB)

| Enclosure Speed | Approx. Clone Time | Approx. Battery Used (Screen Dimmed) |
| :--- | :--- | :--- |
| **USB 3.2 Gen 2** (350–600 MB/s) | **15 – 25 min** | ~15 – 20% |
| **USB 3.0** (200–300 MB/s) | **30 – 45 min** | ~25 – 35% |

---

## 📖 Step-by-Step Guide

### Step 1: Prepare your Steam Deck (Desktop Mode + SSH)

1. Switch to **Desktop Mode**: press the **STEAM** button → **Power** → **Switch to Desktop**.
2. Open **Konsole** from the application launcher.
   > **Tip:** Press **`STEAM + X`** anytime in Desktop Mode to open the on-screen keyboard.
3. Set a password for the `deck` user (skip if you already set one):
   ```bash
   passwd
   ```
4. Enable SSH and note your Steam Deck's `wlan0` IP address:
   ```bash
   sudo systemctl enable --now sshd
   ip -br addr
   ```
5. Close Steam / games / browsers so `/home` is quiet, dim the screen to save battery, and plug in your **USB-C NVMe enclosure** with the new SSD inside.

---

### Step 2: Run the Cloner Wizard

Clone this repo on your **laptop** (recommended) or directly on the **Steam Deck**:

```bash
git clone https://github.com/cfarfan/steamdeck-nvme-clone.git
cd steamdeck-nvme-clone
./deck-clone.sh
```

#### Useful Flags

```bash
# Connect directly to a known Steam Deck IP
./deck-clone.sh --host 10.168.168.165

# Inspect drives and battery without writing anything
./deck-clone.sh --host 10.168.168.165 --dry-run

# Run directly on the Steam Deck inside Konsole
./deck-clone.sh --local
```

When the script finishes, you'll see `CLONE COMPLETE!` along with the final `lsblk` output showing all 8 SteamOS partitions and your expanded `/home` partition (`sda8`).

---

### Step 3: Swap the Physical SSD

> [!CAUTION]
> **EJECT YOUR MICROSD CARD BEFORE OPENING THE STEAM DECK!**
> Leaving a microSD card in the slot when prying off the back shell will snap it in half.

1. **Shut down** the Steam Deck completely (*Power → Shut Down* — do not just put it to sleep).
2. **Unplug** the USB-C enclosure and **remove your microSD card**.
3. Follow [iFixit's Steam Deck SSD Replacement Guide](https://www.ifixit.com/Guide/Steam+Deck+SSD+Replacement/148989) to swap the new 2230 NVMe into the internal slot (remember to move the foil EMI shield from the old SSD to the new one).
4. Reassemble, plug in your charger, and power on — SteamOS will boot straight into your exact setup with all your extra free space ready!

---

## 🛡️ Safety Guarantees

| Check | What It Prevents |
| :--- | :--- |
| **USB-only filter (`TRAN=usb`)** | Never lists your internal `/dev/nvme0n1` as a target |
| **Mount check** | Aborts if the target drive has any mounted partitions |
| **Capacity check** | Aborts if the target drive is smaller than `/dev/nvme0n1` |
| **Double confirmation** | Requires both a confirmation prompt **and** typing the device name (e.g. `sda`) |
| **`systemd-inhibit`** | Prevents the Steam Deck from sleeping mid-clone |
| **`e2fsck -f -y`** | Cleans any live-clone dirty journal bits on `/home` before resizing |
| **`--dry-run`** | Lets you verify everything safely before cloning |

---

## 🛠️ Troubleshooting

- **SSH connection refused**: Re-run `sudo systemctl enable --now sshd` in Konsole on the Steam Deck, and confirm both devices are on the same Wi-Fi subnet.
- **Enclosure not detected**: Unplug and re-seat the USB-C cable, or check `lsblk` in Konsole. Some enclosures draw too much power when battery is very low (<20%).
- **First boot takes ~30 seconds longer**: Normal! SteamOS runs a quick filesystem check on the newly resized `/home` partition on first boot.
- **Want to disable SSH afterwards?** In Konsole on the Steam Deck:
  ```bash
  sudo systemctl disable --now sshd
  ```

---

## 🤝 Contributing

Issues and pull requests are welcome!

## 📄 License

Distributed under the **MIT License**. See [LICENSE](LICENSE) for details.
