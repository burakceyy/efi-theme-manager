#!/bin/bash
# EFI Theme Manager
# Manage Clover themes and OpenCore (OpenCanopy) picker variants from Linux.

cd /tmp 2>/dev/null || exit 1
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
CLOVER_ARCHIVE="$REAL_HOME/.clover-themes-archive"
OC_ARCHIVE="$REAL_HOME/.opencore-themes-archive"
INSTALL_PATH="/usr/local/bin/efi-theme-manager"
LEGACY_INSTALL_PATH="/usr/local/bin/clover-theme-manager"

TEMP_MOUNT_BASE="/tmp/efi-theme-mount"
ESP_GUID="c12a7328-f81f-11d2-ba4b-00a0c93ec93b"

# Per-partition state (parallel arrays, same index = same partition)
ESP_DEVS=()      # /dev/sda1
ESP_DESC=()      # "512M, Samsung SSD 970"
ESP_MOUNTS=()    # mount point ("" if not mounted)
ESP_AUTO=()      # 1 if this script mounted it (and must unmount it)
ESP_STATE=()     # ok | noloader | failed
ESP_LOADERS=()   # "clover", "opencore" or "clover opencore"

# Selectable targets = (partition, bootloader) pairs
TARGET_ESP=()
TARGET_LOADER=()

# Active target
EFI_PART=""
MOUNT_POINT=""
LOADER=""
LOADER_NAME=""
CONFIG_FILE=""
THEMES_DIR=""
ARCHIVE_DIR=""
DEFAULT_THEME=""

if [ "$EUID" -ne 0 ]; then
  echo "Error: Please run this script with 'sudo' (or use the 'efi-theme' alias)."
  exit 1
fi

unmount_auto_mounts() {
  local i
  for i in "${!ESP_DEVS[@]}"; do
    if [ "${ESP_AUTO[$i]}" = "1" ] && [ -n "${ESP_MOUNTS[$i]}" ]; then
      umount "${ESP_MOUNTS[$i]}" 2>/dev/null
      rmdir "${ESP_MOUNTS[$i]}" 2>/dev/null
      echo "Info: ${ESP_DEVS[$i]} safely unmounted."
      ESP_AUTO[$i]=0
      ESP_MOUNTS[$i]=""
    fi
  done
}

cleanup() {
  unmount_auto_mounts
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# EFI detection
# ---------------------------------------------------------------------------

# Find every EFI System Partition (GPT GUID first, FAT32 fallback), auto-mount
# the unmounted ones and check which bootloaders (Clover / OpenCore) they hold.
detect_esps() {
  ESP_DEVS=(); ESP_DESC=(); ESP_MOUNTS=(); ESP_AUTO=(); ESP_STATE=(); ESP_LOADERS=()
  TARGET_ESP=(); TARGET_LOADER=()

  local pass line NAME PARTTYPE SIZE FSTYPE PKNAME MOUNTPOINT model
  for pass in guid fat; do
    while IFS= read -r line; do
      eval "$line"
      if [ "$pass" = "guid" ]; then
        [ "${PARTTYPE,,}" = "$ESP_GUID" ] || continue
      else
        [[ "${FSTYPE,,}" =~ ^(vfat|fat32)$ ]] || continue
      fi
      model=""
      [ -n "$PKNAME" ] && model=$(lsblk -dno MODEL "$PKNAME" 2>/dev/null | xargs)
      ESP_DEVS+=("$NAME")
      ESP_DESC+=("${SIZE}${model:+, $model}")
      ESP_MOUNTS+=("$MOUNTPOINT")
      # A mount under our temp base means an earlier scan mounted it: we own it
      if [[ "$MOUNTPOINT" == "$TEMP_MOUNT_BASE"-* ]]; then
        ESP_AUTO+=(1)
      else
        ESP_AUTO+=(0)
      fi
      ESP_STATE+=("")
      ESP_LOADERS+=("")
    done < <(lsblk -Pnpo NAME,PARTTYPE,SIZE,FSTYPE,PKNAME,MOUNTPOINT)
    [ ${#ESP_DEVS[@]} -gt 0 ] && break
  done

  local i mp loaders l
  for i in "${!ESP_DEVS[@]}"; do
    if [ -z "${ESP_MOUNTS[$i]}" ]; then
      mp="${TEMP_MOUNT_BASE}-$(basename "${ESP_DEVS[$i]}")"
      mkdir -p "$mp"
      if mount "${ESP_DEVS[$i]}" "$mp" 2>/dev/null; then
        ESP_MOUNTS[$i]="$mp"
        ESP_AUTO[$i]=1
      else
        rmdir "$mp" 2>/dev/null
        ESP_STATE[$i]="failed"
        continue
      fi
    fi

    mp="${ESP_MOUNTS[$i]}"
    loaders=""
    if [ -d "$mp/EFI/CLOVER/themes" ] && [ -f "$mp/EFI/CLOVER/config.plist" ]; then
      loaders="clover"
    fi
    if [ -f "$mp/EFI/OC/config.plist" ]; then
      loaders="${loaders:+$loaders }opencore"
    fi
    ESP_LOADERS[$i]="$loaders"

    if [ -n "$loaders" ]; then
      ESP_STATE[$i]="ok"
      for l in $loaders; do
        TARGET_ESP+=("$i")
        TARGET_LOADER+=("$l")
      done
    else
      ESP_STATE[$i]="noloader"
      # Do not keep partitions mounted that we do not need
      if [ "${ESP_AUTO[$i]}" = "1" ]; then
        umount "$mp" 2>/dev/null
        rmdir "$mp" 2>/dev/null
        ESP_AUTO[$i]=0
        ESP_MOUNTS[$i]=""
      fi
    fi
  done
}

loader_label() {
  case "$1" in
    clover)   echo "Clover" ;;
    opencore) echo "OpenCore" ;;
  esac
}

print_targets() {
  local t i
  echo "------------------------------------------"
  echo "EFI Partitions found:"
  for t in "${!TARGET_ESP[@]}"; do
    i="${TARGET_ESP[$t]}"
    printf "  %d) %s (%s) - %s\n" $((t+1)) "${ESP_DEVS[$i]}" "${ESP_DESC[$i]}" "$(loader_label "${TARGET_LOADER[$t]}")"
  done
  for i in "${!ESP_DEVS[@]}"; do
    case "${ESP_STATE[$i]}" in
      noloader) printf "     %s (%s) - no Clover/OpenCore, skipped\n" "${ESP_DEVS[$i]}" "${ESP_DESC[$i]}" ;;
      failed)   printf "     %s (%s) - mount failed, skipped\n" "${ESP_DEVS[$i]}" "${ESP_DESC[$i]}" ;;
    esac
  done
}

activate_target() {
  local t="$1" i
  i="${TARGET_ESP[$t]}"
  LOADER="${TARGET_LOADER[$t]}"
  LOADER_NAME="$(loader_label "$LOADER")"
  EFI_PART="${ESP_DEVS[$i]}"
  MOUNT_POINT="${ESP_MOUNTS[$i]}"

  if [ "$LOADER" = "clover" ]; then
    CONFIG_FILE="$MOUNT_POINT/EFI/CLOVER/config.plist"
    THEMES_DIR="$MOUNT_POINT/EFI/CLOVER/themes"
    ARCHIVE_DIR="$CLOVER_ARCHIVE"
    DEFAULT_THEME="embedded"
  else
    CONFIG_FILE="$MOUNT_POINT/EFI/OC/config.plist"
    THEMES_DIR="$MOUNT_POINT/EFI/OC/Resources/Image"
    ARCHIVE_DIR="$OC_ARCHIVE"
    DEFAULT_THEME="Auto"
  fi

  if [ ! -d "$ARCHIVE_DIR" ]; then
    mkdir -p "$ARCHIVE_DIR"
    chown "$REAL_USER":"$REAL_USER" "$ARCHIVE_DIR"
  fi
}

# $1 = "start" (0 exits the script) or "menu" (0 cancels)
# $2 = "force" to always ask, even if only one target exists
select_target() {
  local mode="$1" force="$2" choice
  if [ ${#TARGET_ESP[@]} -eq 0 ]; then
    print_targets
    echo "Error: No EFI partition with Clover or OpenCore found!"
    return 1
  fi

  if [ ${#TARGET_ESP[@]} -eq 1 ] && [ "$force" != "force" ]; then
    activate_target 0
    return 0
  fi

  while true; do
    print_targets
    echo "------------------------------------------"
    if [ "$mode" = "start" ]; then
      read -rp "Select target number (0 to exit): " choice || exit 0
    else
      read -rp "Select target number (0 to cancel): " choice || return 2
    fi
    if [ "$choice" = "0" ]; then
      [ "$mode" = "start" ] && exit 0
      return 2
    fi
    if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le ${#TARGET_ESP[@]} ]; then
      activate_target $((choice-1))
      return 0
    fi
    echo "Invalid selection!"
  done
}

# Rescan all EFI partitions; keep the current target if it is still available
rescan_keep() {
  local prev_dev="$EFI_PART" prev_loader="$LOADER" t
  detect_esps
  for t in "${!TARGET_ESP[@]}"; do
    if [ "${ESP_DEVS[${TARGET_ESP[$t]}]}" = "$prev_dev" ] && [ "${TARGET_LOADER[$t]}" = "$prev_loader" ]; then
      activate_target "$t"
      return
    fi
  done
}

# ---------------------------------------------------------------------------
# plist helpers (plain text, no plutil needed)
# ---------------------------------------------------------------------------

# plist_get <key>: print the <string> value that follows <key>
plist_get() {
  awk -v k="<key>$1</key>" '
    found { sub(/.*<string>/, ""); sub(/<\/string>.*/, ""); gsub(/^[ \t]+|[ \t]+$/, ""); print; exit }
    index($0, k) { found = 1 }
  ' "$CONFIG_FILE"
}

# plist_set <key> <value> [insert-before-key]
# Replaces the <string> after <key>. If the key is missing and an
# insert-before key is given, a new key/string pair is added before it.
plist_set() {
  local key="$1" val="$2" before="$3" tmp
  tmp=$(mktemp)
  if grep -q "<key>$key</key>" "$CONFIG_FILE"; then
    PV="$val" awk -v k="<key>$key</key>" '
      BEGIN { pv = ENVIRON["PV"] }
      setv { match($0, /^[ \t]*/); print substr($0, 1, RLENGTH) "<string>" pv "</string>"; setv = 0; next }
      index($0, k) { setv = 1 }
      { print }
    ' "$CONFIG_FILE" > "$tmp"
  elif [ -n "$before" ] && grep -q "<key>$before</key>" "$CONFIG_FILE"; then
    PV="$val" awk -v k="<key>$key</key>" -v b="<key>$before</key>" '
      BEGIN { pv = ENVIRON["PV"] }
      !done && index($0, b) {
        match($0, /^[ \t]*/); ind = substr($0, 1, RLENGTH)
        print ind k; print ind "<string>" pv "</string>"; done = 1
      }
      { print }
    ' "$CONFIG_FILE" > "$tmp"
  else
    rm -f "$tmp"
    return 1
  fi
  cat "$tmp" > "$CONFIG_FILE"
  rm -f "$tmp"
}

# ---------------------------------------------------------------------------
# Theme helpers (work for both bootloaders)
# ---------------------------------------------------------------------------

has_icns() {
  compgen -G "$1*.icns" >/dev/null
}

# scan_themes <base-dir>: print one theme name per line
#   Clover:   <base>/<Theme>/theme.plist          -> "Theme"
#   OpenCore: <base>/<Vendor>/<Name>/*.icns       -> "Vendor/Name"
scan_themes() {
  local base="$1" d v t
  if [ "$LOADER" = "clover" ]; then
    for d in "$base"/*/; do
      [ -f "${d}theme.plist" ] && basename "$d"
    done
  else
    for v in "$base"/*/; do
      [ -d "$v" ] || continue
      for t in "$v"*/; do
        [ -d "$t" ] && has_icns "$t" && echo "$(basename "$v")/$(basename "$t")"
      done
    done
  fi
}

current_theme() {
  local val
  if [ "$LOADER" = "clover" ]; then
    val=$(plist_get Theme)
  else
    val=$(plist_get PickerVariant)
    val="${val//\\//}"   # Vendor\Name -> Vendor/Name
    [ -z "$val" ] && val="Auto (not set)"
  fi
  echo "$val"
}

apply_theme() {
  local target_theme="$1" ok=0
  cp "$CONFIG_FILE" "${CONFIG_FILE}.bak"
  if [ "$LOADER" = "clover" ]; then
    plist_set Theme "$target_theme" || ok=1
  else
    plist_set PickerVariant "${target_theme//\//\\}" PickerMode || ok=1
  fi
  echo "------------------------------------------"
  if [ "$ok" -ne 0 ]; then
    echo "Error: could not update $CONFIG_FILE (expected key not found)."
    echo "Backup saved at: ${CONFIG_FILE}.bak"
  else
    echo "Success! Active theme set to '$target_theme'."
    echo "Backup saved at: ${CONFIG_FILE}.bak"
  fi
  echo "=========================================="
}

opencore_warnings() {
  [ "$LOADER" = "opencore" ] || return 0
  local mode
  if [ ! -f "$MOUNT_POINT/EFI/OC/Drivers/OpenCanopy.efi" ]; then
    echo "Warning              : OpenCanopy.efi not found in EFI/OC/Drivers (GUI themes need it)"
  fi
  mode=$(plist_get PickerMode)
  if [ -n "$mode" ] && [ "$mode" != "External" ]; then
    echo "Warning              : PickerMode is '$mode' (themes need 'External')"
  fi
}

pause_return() {
  echo ""
  read -rp "Press Enter to return to the main menu..."
}

# ---------------------------------------------------------------------------
# Startup
# ---------------------------------------------------------------------------

detect_esps
if [ ${#ESP_DEVS[@]} -eq 0 ]; then
  echo "Error: No EFI System Partition found!"
  exit 1
fi
select_target start || exit 1
if [ ${#TARGET_ESP[@]} -gt 1 ]; then
  echo "Info: Using $LOADER_NAME on $EFI_PART (mounted at $MOUNT_POINT)."
fi

# ---------------------------------------------------------------------------
# Main menu
# ---------------------------------------------------------------------------

while true; do
  clear
  CURRENT_THEME=$(current_theme)

  echo "=========================================="
  echo "          EFI THEME MANAGER"
  echo "=========================================="
  echo "Bootloader           : $LOADER_NAME"
  echo "Current Active Theme : $CURRENT_THEME"
  echo "EFI Partition        : $EFI_PART"
  echo "EFI Mount Point      : $MOUNT_POINT"
  echo "Theme Archive Path   : $ARCHIVE_DIR"
  opencore_warnings
  echo "------------------------------------------"
  echo "  1) Select an installed theme from EFI"
  echo "  2) Install a new theme from local archive"
  echo "  3) Delete a theme from EFI"
  echo "  4) Reset to default ($DEFAULT_THEME) theme"
  echo "  5) Uninstall EFI Theme Manager"
  echo "  6) Switch EFI partition / bootloader"
  echo "  0) Exit"
  echo "------------------------------------------"
  read -rp "Enter your choice: " main_choice || { echo; exit 0; }

  case "$main_choice" in
    1)
      echo "------------------------------------------"
      echo "Installed Themes in EFI:"
      mapfile -t themes < <(scan_themes "$THEMES_DIR")
      for i in "${!themes[@]}"; do
        if [ "${themes[$i]}" == "$CURRENT_THEME" ]; then
          echo "  $((i+1))) ${themes[$i]} [ACTIVE]"
        else
          echo "  $((i+1))) ${themes[$i]}"
        fi
      done

      if [ ${#themes[@]} -eq 0 ]; then
        echo "No valid themes found in EFI!"
        pause_return
        continue
      fi

      echo "------------------------------------------"
      read -rp "Select theme number to apply (0 to cancel): " choice
      [[ "$choice" == "0" ]] && continue

      if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#themes[@]} ]; then
        echo "Invalid selection!"
        pause_return
        continue
      fi

      apply_theme "${themes[$((choice-1))]}"
      pause_return
      ;;

    2)
      echo "------------------------------------------"
      echo "Available Themes in Archive ($ARCHIVE_DIR):"
      mapfile -t archive_themes < <(scan_themes "$ARCHIVE_DIR")
      for i in "${!archive_themes[@]}"; do
        echo "  $((i+1))) ${archive_themes[$i]}"
      done

      if [ ${#archive_themes[@]} -eq 0 ]; then
        echo "No valid themes found in your archive!"
        if [ "$LOADER" = "clover" ]; then
          echo "Tip: Place extracted Clover theme folders (with theme.plist) inside $ARCHIVE_DIR"
        else
          echo "Tip: Place OpenCanopy theme folders as <Vendor>/<Name> (containing .icns files) inside $ARCHIVE_DIR"
        fi
        pause_return
        continue
      fi

      echo "------------------------------------------"
      read -rp "Select theme number to copy to EFI (0 to cancel): " choice
      [[ "$choice" == "0" ]] && continue

      if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#archive_themes[@]} ]; then
        echo "Invalid selection!"
        pause_return
        continue
      fi

      SELECTED_ARCHIVE="${archive_themes[$((choice-1))]}"
      dest="$THEMES_DIR/$(dirname "$SELECTED_ARCHIVE")"
      mkdir -p "$dest"
      cp -r "$ARCHIVE_DIR/$SELECTED_ARCHIVE" "$dest/"
      echo "Info: '$SELECTED_ARCHIVE' copied to ${THEMES_DIR#"$MOUNT_POINT"/}/."

      read -rp "Do you want to activate this theme now? (y/n): " activate_now
      if [[ "$activate_now" =~ ^[yY]$ ]]; then
        apply_theme "$SELECTED_ARCHIVE"
      else
        echo "Theme installed to EFI. Active theme ($CURRENT_THEME) unchanged."
      fi
      pause_return
      ;;

    3)
      echo "------------------------------------------"
      echo "Installed Themes in EFI:"
      mapfile -t themes < <(scan_themes "$THEMES_DIR")
      for i in "${!themes[@]}"; do
        if [ "${themes[$i]}" == "$CURRENT_THEME" ]; then
          echo "  $((i+1))) ${themes[$i]} [ACTIVE]"
        else
          echo "  $((i+1))) ${themes[$i]}"
        fi
      done

      if [ ${#themes[@]} -eq 0 ]; then
        echo "No themes available to delete!"
        pause_return
        continue
      fi

      echo "------------------------------------------"
      read -rp "Select theme number to delete (0 to cancel): " choice
      [[ "$choice" == "0" ]] && continue

      if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#themes[@]} ]; then
        echo "Invalid selection!"
        pause_return
        continue
      fi

      TARGET_DEL="${themes[$((choice-1))]}"

      if [ "$TARGET_DEL" == "$CURRENT_THEME" ]; then
        echo "Warning: '$TARGET_DEL' is currently active! Deleting it will revert $LOADER_NAME to the '$DEFAULT_THEME' fallback."
      fi

      read -rp "Are you sure you want to permanently delete '$TARGET_DEL' from EFI? (y/n): " confirm_del
      if [[ "$confirm_del" =~ ^[yY]$ ]]; then
        rm -rf "${THEMES_DIR:?}/$TARGET_DEL"
        # OpenCore: remove the vendor folder if it is now empty
        if [ "$(dirname "$TARGET_DEL")" != "." ]; then
          rmdir "$THEMES_DIR/$(dirname "$TARGET_DEL")" 2>/dev/null
        fi
        echo "------------------------------------------"
        echo "Success! '$TARGET_DEL' removed from EFI."

        if [ "$TARGET_DEL" == "$CURRENT_THEME" ]; then
          rem_name=$(scan_themes "$THEMES_DIR" | head -n 1)
          if [ -n "$rem_name" ]; then
            read -rp "Active theme deleted. Switch to '$rem_name' instead? (y/n): " switch_rem
            if [[ "$switch_rem" =~ ^[yY]$ ]]; then
              apply_theme "$rem_name"
            else
              apply_theme "$DEFAULT_THEME"
            fi
          else
            apply_theme "$DEFAULT_THEME"
          fi
        fi
        echo "=========================================="
      else
        echo "Deletion canceled."
      fi
      pause_return
      ;;

    4)
      apply_theme "$DEFAULT_THEME"
      pause_return
      ;;

    5)
      echo "------------------------------------------"
      read -rp "Are you sure you want to uninstall EFI Theme Manager? (y/n): " confirm_uninst
      if [[ "$confirm_uninst" =~ ^[yY]$ ]]; then
        for arch in "$CLOVER_ARCHIVE" "$OC_ARCHIVE"; do
          if [ -d "$arch" ]; then
            read -rp "Do you also want to delete your local theme archive ($arch)? (y/n): " del_arch
            if [[ "$del_arch" =~ ^[yY]$ ]]; then
              rm -rf "$arch"
              echo "[✓] Deleted theme archive: $arch"
            else
              echo "[i] Kept theme archive: $arch"
            fi
          fi
        done

        for rc_file in "$REAL_HOME/.bashrc" "$REAL_HOME/.zshrc"; do
          if [ -f "$rc_file" ] && grep -qE "alias (efi|clover)-theme=" "$rc_file"; then
            sed -i -e '/# EFI Theme Manager Alias/d' -e '/# Clover Theme Manager Alias/d' \
                   -e '/alias efi-theme=/d' -e '/alias clover-theme=/d' "$rc_file"
            chown "$REAL_USER":"$REAL_USER" "$rc_file"
            echo "[✓] Removed alias from $rc_file"
          fi
        done

        rm -f "$INSTALL_PATH" "$LEGACY_INSTALL_PATH"
        echo "[✓] Removed $INSTALL_PATH"
        echo "------------------------------------------"
        echo "Uninstallation complete! Restart your terminal or run 'unalias efi-theme'."
        exit 0
      else
        echo "Uninstallation canceled."
        pause_return
      fi
      ;;

    6)
      rescan_keep
      select_target menu force
      pause_return
      ;;

    0)
      echo "Exiting..."
      exit 0
      ;;

    *)
      echo "Invalid option!"
      pause_return
      ;;
  esac
done
