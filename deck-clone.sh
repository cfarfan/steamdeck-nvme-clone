#!/usr/bin/env bash
# Interactive Gum-powered Steam Deck NVMe SSD cloner & /home expander.
# Clones SteamOS from the internal NVMe (/dev/nvme0n1) onto a larger NVMe in a
# USB-C enclosure, fixes the GPT header, and expands /home (p8) to 100%.
#
# Run from your Linux/macOS laptop over SSH, or directly on the Steam Deck.
#
# Usage:
#   ./deck-clone.sh [--host IP] [--user deck] [--local] [--dry-run]

set -euo pipefail

MODE=""
DECK_HOST=""
DECK_USER="deck"
DRY_RUN=false
HAS_GUM=false
[[ -t 0 && -t 1 ]] && command -v gum >/dev/null 2>&1 && HAS_GUM=true

usage() {
  cat <<'EOF'
Usage: deck-clone.sh [OPTIONS]

Interactive wizard to clone a Steam Deck's internal NVMe SSD onto a larger
NVMe in a USB-C enclosure and expand /home automatically.

Options:
  --host IP       Steam Deck IP address or hostname (runs in SSH mode)
  --user USER     SSH username on Steam Deck (default: deck)
  --local         Run directly on the Steam Deck (skip SSH)
  --dry-run       Inspect drives and print planned steps without writing
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      DECK_HOST="${2:?Missing value for --host}"
      MODE="ssh"
      shift 2
      ;;
    --user)
      DECK_USER="${2:?Missing value for --user}"
      shift 2
      ;;
    --local)
      MODE="local"
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# ---------- UI Helpers (Gum with plain fallback) ----------

banner() {
  if [[ "$HAS_GUM" == true ]]; then
    gum style \
      --border double --border-foreground 212 --padding "1 2" --margin "1 0" \
      --bold --foreground 212 \
      "Steam Deck NVMe Cloner & /home Expander" \
      "Direct USB-C SSD Upgrade Wizard"
  else
    echo "============================================================"
    echo "  Steam Deck NVMe Cloner & /home Expander"
    echo "============================================================"
  fi
}

info() {
  if [[ "$HAS_GUM" == true ]]; then
    gum style --foreground 117 "▸ $*"
  else
    echo "▸ $*"
  fi
}

warn() {
  if [[ "$HAS_GUM" == true ]]; then
    gum style --foreground 214 --bold "⚠ $*"
  else
    echo "WARNING: $*"
  fi
}

err() {
  if [[ "$HAS_GUM" == true ]]; then
    gum style --foreground 196 --bold "✖ $*" >&2
  else
    echo "ERROR: $*" >&2
  fi
}

ok() {
  if [[ "$HAS_GUM" == true ]]; then
    gum style --foreground 82 --bold "✔ $*"
  else
    echo "✔ $*"
  fi
}

ask_input() {
  local prompt="$1" placeholder="$2" default_val="${3:-}"
  if [[ "$HAS_GUM" == true ]]; then
    gum input --prompt "$prompt " --placeholder "$placeholder" --value "$default_val"
  else
    local ans
    read -r -p "$prompt [$default_val]: " ans
    echo "${ans:-$default_val}"
  fi
}

ask_choose() {
  local header="$1"
  shift
  if [[ "$HAS_GUM" == true ]]; then
    gum choose --header "$header" "$@"
  else
    echo "$header" >&2
    local i=1
    for opt in "$@"; do
      printf "  %d) %s\n" "$i" "$opt" >&2
      i=$((i + 1))
    done
    local pick
    read -r -p "> " pick
    local idx=$((pick - 1))
    local arr=("$@")
    echo "${arr[$idx]}"
  fi
}

ask_confirm() {
  local prompt="$1"
  if [[ "$HAS_GUM" == true ]]; then
    gum confirm "$prompt"
  else
    local ans
    read -r -p "$prompt [y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]]
  fi
}

# Run a read-only command on the target (local or via SSH)
run_deck() {
  if [[ "$MODE" == "local" ]]; then
    bash -c "$1"
  else
    ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new "${DECK_USER}@${DECK_HOST}" "$1"
  fi
}

# ---------- Step 1: Select Local vs SSH Mode ----------

banner

if [[ -z "$MODE" ]]; then
  if [[ -f /etc/os-release ]] && grep -qi "steamos" /etc/os-release; then
    MODE="local"
    info "Detected SteamOS — running in local mode."
  else
    choice="$(ask_choose "Where are you running this script?" \
      "From my laptop/PC over SSH (recommended)" \
      "Directly on the Steam Deck (local)")"
    if [[ "$choice" == *"SSH"* ]]; then
      MODE="ssh"
    else
      MODE="local"
    fi
  fi
fi

# ---------- Step 2: Connect over SSH if Remote ----------

if [[ "$MODE" == "ssh" ]]; then
  if [[ -z "$DECK_HOST" ]]; then
    DECK_HOST="$(ask_input "Steam Deck IP address:" "e.g. 192.168.1.50" "")"
  fi
  if [[ -z "$DECK_HOST" ]]; then
    err "No Steam Deck IP provided."
    exit 1
  fi

  info "Checking SSH reachability on ${DECK_HOST}:22..."
  if ! timeout 3 bash -c "echo >/dev/tcp/${DECK_HOST}/22" 2>/dev/null; then
    err "Cannot reach SSH on ${DECK_HOST}:22. Make sure 'sudo systemctl enable --now sshd' is running on your Steam Deck."
    exit 1
  fi

  # Verify passwordless SSH key auth; offer to set it up via ssh-copy-id if needed.
  if ! ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "${DECK_USER}@${DECK_HOST}" "true" 2>/dev/null; then
    warn "SSH key authentication is not set up yet for ${DECK_USER}@${DECK_HOST}."
    if [[ ! -f "$HOME/.ssh/id_ed25519" && ! -f "$HOME/.ssh/id_rsa" ]]; then
      info "Generating ~/.ssh/id_ed25519..."
      mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
      ssh-keygen -t ed25519 -N "" -f "$HOME/.ssh/id_ed25519" -C "steamdeck-nvme-clone"
    fi
    info "Copying your SSH public key (enter your Steam Deck 'deck' password once):"
    ssh-copy-id "${DECK_USER}@${DECK_HOST}"
  fi
  ok "Connected to ${DECK_USER}@${DECK_HOST}"
fi

# ---------- Step 3: Battery & Disk Pre-flight Checks ----------

info "Inspecting Steam Deck battery and storage..."

bat_cap="$(run_deck 'cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1 || echo unknown')"
bat_stat="$(run_deck 'cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -n1 || echo unknown')"

echo "Battery: ${bat_cap}% (${bat_stat})"
if [[ "$bat_cap" =~ ^[0-9]+$ ]] && (( bat_cap < 50 )) && [[ "$bat_stat" != "Charging" ]]; then
  warn "Battery is below 50% and discharging! Consider charging to 60%+ or using a USB-C PD hub before cloning."
  ask_confirm "Continue anyway?" || exit 0
fi

# Verify internal SteamOS NVMe source
src_info="$(run_deck 'lsblk -dn -b -o NAME,SIZE,MODEL /dev/nvme0n1 2>/dev/null || true')"
if [[ -z "$src_info" ]]; then
  err "Could not find internal SteamOS NVMe (/dev/nvme0n1)."
  exit 1
fi
src_bytes="$(awk '{print $2}' <<<"$src_info")"
src_human="$(run_deck 'lsblk -dn -o SIZE,MODEL /dev/nvme0n1')"
info "Source SSD: /dev/nvme0n1 (${src_human})"

# Discover candidate USB target disks
mapfile -t usb_candidates < <(
  run_deck 'lsblk -dn -b -o NAME,SIZE,TRAN,MODEL | awk '\''$3=="usb" {printf "%s|%s|", $1, $2; for(i=4;i<=NF;i++) printf "%s ", $i; print ""}'\'''
)

if (( ${#usb_candidates[@]} == 0 )); then
  err "No USB NVMe enclosure detected on the Steam Deck."
  echo "Plug your USB-C NVMe enclosure into the Steam Deck and re-run this script."
  exit 1
fi

menu_items=()
for row in "${usb_candidates[@]}"; do
  IFS='|' read -r dname dbytes dmodel <<<"$row"
  dhuman="$(run_deck "lsblk -dn -o SIZE /dev/${dname}")"
  menu_items+=("/dev/${dname} — ${dhuman} (${dmodel:-USB NVMe})")
done

picked="$(ask_choose "Select target USB-C NVMe drive (ALL DATA ON IT WILL BE ERASED):" "${menu_items[@]}")"
DST="${picked%% —*}"
DST_NAME="${DST#/dev/}"

# Validate target size >= source size and unmounted
dst_bytes="$(run_deck "lsblk -dn -b -o SIZE '$DST'")"
if (( dst_bytes < src_bytes )); then
  err "Target $DST ($dst_bytes bytes) is smaller than source /dev/nvme0n1 ($src_bytes bytes)!"
  exit 1
fi

mounted="$(run_deck "lsblk -rn -o MOUNTPOINT '$DST' | grep '[^[:space:]]' || true")"
if [[ -n "$mounted" ]]; then
  warn "Target $DST has mounted partitions:"
  echo "$mounted"
  if [[ "$DRY_RUN" == true ]]; then
    info "[DRY RUN] Would prompt to unmount $DST partitions."
  else
    ask_confirm "Unmount all partitions on $DST before continuing?" || { echo "Aborted."; exit 0; }
    if [[ "$MODE" == "local" ]]; then
      sudo umount "${DST}"* 2>/dev/null || true
    else
      ssh -t "${DECK_USER}@${DECK_HOST}" "sudo umount ${DST}* 2>/dev/null || true"
    fi
  fi
fi

echo
info "Current drive layout on Steam Deck:"
run_deck 'lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,TRAN,MODEL'
echo

# ---------- Step 3.5: Idempotency Check (Already Cloned?) ----------

ACTION="full"
dst_labels="$(run_deck "lsblk -rn -o LABEL '$DST' | tr '\n' ' '" || true)"
dst_part8_bytes="$(run_deck "lsblk -dn -b -o SIZE '${DST}8' 2>/dev/null || echo 0")"

if [[ "$dst_labels" == *"esp"* && "$dst_labels" == *"rootfs"* && "$dst_labels" == *"home"* ]] && (( dst_part8_bytes > 0 )); then
  # Check if partition 8 already uses >= 95% of the target disk
  pct_used=$(( dst_part8_bytes * 100 / dst_bytes ))
  if (( pct_used >= 95 )); then
    ok "$DST already has a complete SteamOS clone with /home expanded (${pct_used}% of disk)!"
    if [[ "$DRY_RUN" == true ]]; then
      ok "[DRY RUN] Target is already cloned and expanded — nothing to do."
      exit 0
    fi
    next_step="$(ask_choose "Target already cloned. What would you like to do?" \
      "Exit (nothing to do — already ready to swap)" \
      "Verify / repair /home filesystem only (e2fsck + resize2fs)" \
      "Incremental sync /home changes only (rsync, fast)" \
      "Full re-clone from scratch (overwrites entire disk)")"
    case "$next_step" in
      Exit*)
        ok "Nothing changed. Your 2TB drive is ready to swap!"
        exit 0
        ;;
      Verify*) ACTION="expand" ;;
      Incremental*) ACTION="rsync" ;;
      Full*) ACTION="full" ;;
    esac
  else
    warn "$DST already has SteamOS partitions, but /home is not expanded yet (${pct_used}% of disk)."
    if [[ "$DRY_RUN" == true ]]; then
      ok "[DRY RUN] Would skip dd and only expand ${DST}8 to 100% + resize2fs."
      exit 0
    fi
    next_step="$(ask_choose "How would you like to proceed?" \
      "Resume: expand /home to 100% only (skip dd)" \
      "Full re-clone from scratch (dd + expand)" \
      "Exit")"
    case "$next_step" in
      Resume*) ACTION="expand" ;;
      Full*) ACTION="full" ;;
      *) exit 0 ;;
    esac
  fi
fi

# ---------- Step 4: Final Confirmation ----------

if [[ "$DRY_RUN" == true ]]; then
  ok "[DRY RUN] Would clone /dev/nvme0n1 -> $DST, relocate GPT header, expand ${DST}8 to 100%, and resize ext4."
  exit 0
fi

if [[ "$ACTION" == "full" ]]; then
  warn "DANGER: Every byte on $DST ($picked) will be PERMANENTLY OVERWRITTEN!"
  ask_confirm "Clone /dev/nvme0n1 -> $DST and expand /home to 100%?" || { echo "Aborted."; exit 0; }

  confirm_name="$(ask_input "Type '${DST_NAME}' to confirm:" "$DST_NAME" "")"
  if [[ "$confirm_name" != "$DST_NAME" ]]; then
    err "Confirmation mismatch (expected '${DST_NAME}'). Aborted."
    exit 1
  fi
elif [[ "$ACTION" == "rsync" ]]; then
  ask_confirm "Incrementally sync /home -> ${DST}8 using rsync?" || { echo "Aborted."; exit 0; }
elif [[ "$ACTION" == "expand" ]]; then
  ask_confirm "Run GPT fix, expand ${DST}8 to 100%, e2fsck, and resize2fs?" || { echo "Aborted."; exit 0; }
fi

# ---------- Step 5: Execute Chosen Action ----------

remote_script="$(cat <<EOF
#!/usr/bin/env bash
set -euo pipefail

SRC="/dev/nvme0n1"
DST="$DST"
ACTION="$ACTION"

if [[ \$EUID -ne 0 ]]; then
  echo "Must run as root via sudo." >&2
  exit 1
fi

if [[ "\$(lsblk -dn -o TRAN "\$DST")" != "usb" ]]; then
  echo "ABORT: \$DST is not a USB device!" >&2
  exit 1
fi

if lsblk -rn -o MOUNTPOINT "\$DST" | grep -q "[^[:space:]]"; then
  echo "ABORT: \$DST has mounted partitions!" >&2
  exit 1
fi

if [[ "\$ACTION" == "rsync" ]]; then
  mnt="\$(mktemp -d /tmp/deck-home-sync.XXXXXX)"
  trap 'umount "\$mnt" 2>/dev/null || true; rmdir "\$mnt" 2>/dev/null || true' EXIT
  echo "Mounting \${DST}8 at \$mnt..."
  mount "\${DST}8" "\$mnt"
  echo "Syncing /home -> \${DST}8 (only changed files)..."
  systemd-inhibit --what=sleep:idle --why="Syncing SteamOS /home" \\
    rsync -aHAX --delete --info=progress2 /home/ "\$mnt/"
  sync
  umount "\$mnt"
  echo "Incremental /home sync complete!"
  exit 0
fi

if [[ "\$ACTION" == "full" ]]; then
  echo "Flushing filesystem caches..."
  sync

  echo
  echo "Step 1/4: Cloning \$SRC -> \$DST (sleep inhibited)..."
  systemd-inhibit --what=sleep:idle --why="Cloning SteamOS SSD" \\
    dd if="\$SRC" of="\$DST" bs=16M status=progress conv=fsync
fi

echo
echo "Step 2/4: Relocating backup GPT header to end of \$DST..."
sgdisk -e "\$DST"

echo
echo "Step 3/4: Expanding /home partition (\${DST}8) to 100%..."
parted -s "\$DST" resizepart 8 100%
partprobe "\$DST"
udevadm settle
sleep 2

echo
echo "Step 4/4: Checking & resizing ext4 filesystem on \${DST}8..."
e2fsck -f -y "\${DST}8" || true
resize2fs "\${DST}8"
sync

echo
echo "============================================================"
echo "DONE! Final layout on \$DST:"
lsblk -o NAME,SIZE,FSTYPE,LABEL "\$DST"
echo "============================================================"
EOF
)"

if [[ "$MODE" == "local" ]]; then
  tmp_script="$(mktemp /tmp/deck-clone-run.XXXXXX.sh)"
  printf '%s\n' "$remote_script" > "$tmp_script"
  chmod +x "$tmp_script"
  info "Starting clone (enter your sudo password if prompted)..."
  sudo "$tmp_script"
  rm -f "$tmp_script"
else
  info "Uploading clone runner to Steam Deck..."
  printf '%s\n' "$remote_script" | ssh -o BatchMode=yes "${DECK_USER}@${DECK_HOST}" 'cat > /tmp/deck-clone-run.sh && chmod +x /tmp/deck-clone-run.sh'
  info "Starting clone over SSH (enter your Steam Deck 'deck' sudo password)..."
  ssh -t "${DECK_USER}@${DECK_HOST}" 'sudo /tmp/deck-clone-run.sh && rm -f /tmp/deck-clone-run.sh'
fi

echo
ok "All done! Next steps:"
echo "  1. Shut down the Steam Deck completely (do NOT just sleep)."
echo "  2. EJECT YOUR MICROSD CARD before opening the back shell!"
echo "  3. Swap in your new NVMe SSD and power on."
