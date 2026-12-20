#!/bin/bash


cd /tmp 2>/dev/null || exit 1
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
ARCHIVE_DIR="$REAL_HOME/.clover-themes-archive"
INSTALL_PATH="/usr/local/bin/clover-theme-manager"

TEMP_MOUNT_BASE="/tmp/clover-efi-mount"
ESP_GUID="c12a7328-f81f-11d2-ba4b-00a0c93ec93b"

# Per-partition state (parallel arrays, same index = same partition)
ESP_DEVS=()      # /dev/sda1
ESP_DESC=()      # "512M, Samsung SSD 970"
ESP_MOUNTS=()    # mount point ("" if not mounted)
ESP_AUTO=()      # 1 if this script mounted it (and must unmount it)
ESP_STATE=()     # ok | noclover | failed

MOUNT_POINT=""
EFI_PART=""
CLOVER_DIR=""
THEMES_DIR=""
CONFIG_FILE=""

if [ "$EUID" -ne 0 ]; then
  echo "Error: Please run this script with 'sudo' (or use the 'clover-theme' alias)."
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

# Find every EFI System Partition (GPT GUID first, FAT32 fallback),
# auto-mount the unmounted ones and check which of them hold Clover.
detect_esps() {
  ESP_DEVS=(); ESP_DESC=(); ESP_MOUNTS=(); ESP_AUTO=(); ESP_STATE=()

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
    done < <(lsblk -Pnpo NAME,PARTTYPE,SIZE,FSTYPE,PKNAME,MOUNTPOINT)
    [ ${#ESP_DEVS[@]} -gt 0 ] && break
  done

  local i mp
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
    if [ -d "$mp/EFI/CLOVER/themes" ] && [ -f "$mp/EFI/CLOVER/config.plist" ]; then
      ESP_STATE[$i]="ok"
    else
      ESP_STATE[$i]="noclover"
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

print_esps() {
  local i status
  echo "------------------------------------------"
  echo "EFI Partitions found:"
  for i in "${!ESP_DEVS[@]}"; do
    case "${ESP_STATE[$i]}" in
      ok)       status="Clover found" ;;
      noclover) status="no Clover" ;;
      *)        status="mount failed" ;;
    esac
    printf "  %d) %s (%s) - %s\n" $((i+1)) "${ESP_DEVS[$i]}" "${ESP_DESC[$i]}" "$status"
  done
}

activate_efi() {
  local i="$1"
  EFI_PART="${ESP_DEVS[$i]}"
  MOUNT_POINT="${ESP_MOUNTS[$i]}"
  CLOVER_DIR="$MOUNT_POINT/EFI/CLOVER"
  THEMES_DIR="$CLOVER_DIR/themes"
  CONFIG_FILE="$CLOVER_DIR/config.plist"
}

# $1 = "start" (0 exits the script) or "menu" (0 cancels)
# $2 = "force" to always ask, even if only one usable EFI exists
select_efi() {
  local mode="$1" force="$2" usable=() i choice
  for i in "${!ESP_DEVS[@]}"; do
    [ "${ESP_STATE[$i]}" = "ok" ] && usable+=("$i")
  done

  if [ ${#usable[@]} -eq 0 ]; then
    print_esps
    echo "Error: No EFI partition with a Clover installation found!"
    return 1
  fi

  if [ ${#usable[@]} -eq 1 ] && [ "$force" != "force" ]; then
    activate_efi "${usable[0]}"
    return 0
  fi

  while true; do
    print_esps
    echo "------------------------------------------"
    if [ "$mode" = "start" ]; then
      read -rp "Select EFI partition number (0 to exit): " choice
    else
      read -rp "Select EFI partition number (0 to cancel): " choice
    fi
    if [ "$choice" = "0" ]; then
      [ "$mode" = "start" ] && exit 0
      return 2
    fi
    if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le ${#ESP_DEVS[@]} ] \
       && [ "${ESP_STATE[$((choice-1))]}" = "ok" ]; then
      activate_efi $((choice-1))
      return 0
    fi
    echo "Invalid selection! Pick an EFI marked 'Clover found'."
  done
}

# Rescan all EFI partitions; keep the current one active if it is still usable
detect_esps_keep() {
  local prev="$EFI_PART" i
  detect_esps
  for i in "${!ESP_DEVS[@]}"; do
    if [ "${ESP_DEVS[$i]}" = "$prev" ] && [ "${ESP_STATE[$i]}" = "ok" ]; then
      activate_efi "$i"
      return
    fi
  done
}

detect_esps
if [ ${#ESP_DEVS[@]} -eq 0 ]; then
  echo "Error: No EFI System Partition found!"
  exit 1
fi
select_efi start || exit 1
if [ ${#ESP_DEVS[@]} -gt 1 ]; then
  echo "Info: Using $EFI_PART (mounted at $MOUNT_POINT)."
fi

if [ ! -d "$ARCHIVE_DIR" ]; then
  mkdir -p "$ARCHIVE_DIR"
  chown "$REAL_USER":"$REAL_USER" "$ARCHIVE_DIR"
fi

apply_theme() {
  local target_theme="$1"
  cp "$CONFIG_FILE" "${CONFIG_FILE}.bak"
  sed -i "/<key>Theme<\/key>/{n;s|<string>.*</string>|<string>$target_theme</string>|}" "$CONFIG_FILE"
  echo "------------------------------------------"
  echo "Success! Active theme set to '$target_theme'."
  echo "Backup saved at: ${CONFIG_FILE}.bak"
  echo "=========================================="
}

pause_return() {
  echo ""
  read -p "Press Enter to return to the main menu..."
}

while true; do
  clear
  CURRENT_THEME=$(awk '/<key>Theme<\/key>/{getline; gsub(/.*<string>|<\/string>.*/, ""); print; exit}' "$CONFIG_FILE" | xargs)

  echo "=========================================="
  echo "        CLOVER THEME MANAGER"
  echo "=========================================="
  echo "Current Active Theme : $CURRENT_THEME"
  echo "EFI Partition        : $EFI_PART"
  echo "EFI Mount Point      : $MOUNT_POINT"
  echo "Theme Archive Path   : $ARCHIVE_DIR"
  echo "------------------------------------------"
  echo "  1) Select an installed theme from EFI"
  echo "  2) Install a new theme from local archive"
  echo "  3) Delete a theme from EFI"
  echo "  4) Reset to default (embedded) theme"
  echo "  5) Uninstall Clover Theme Manager"
  echo "  6) Switch EFI partition"
  echo "  0) Exit"
  echo "------------------------------------------"
  read -p "Enter your choice: " main_choice

  case "$main_choice" in
    1)
      echo "------------------------------------------"
      echo "Installed Themes in EFI:"
      themes=()
      i=1
      for dir in "$THEMES_DIR"/*/; do
        if [ -d "$dir" ] && [ -f "${dir}theme.plist" ]; then
          theme_name=$(basename "$dir")
          themes+=("$theme_name")
          if [ "$theme_name" == "$CURRENT_THEME" ]; then
            echo "  $i) $theme_name [ACTIVE]"
          else
            echo "  $i) $theme_name"
          fi
          ((i++))
        fi
      done

      if [ ${#themes[@]} -eq 0 ]; then
        echo "No valid themes found in EFI!"
        pause_return
        continue
      fi

      echo "------------------------------------------"
      read -p "Select theme number to apply (0 to cancel): " choice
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
      archive_themes=()
      i=1
      for dir in "$ARCHIVE_DIR"/*/; do
        if [ -d "$dir" ] && [ -f "${dir}theme.plist" ]; then
          theme_name=$(basename "$dir")
          archive_themes+=("$theme_name")
          echo "  $i) $theme_name"
          ((i++))
        fi
      done

      if [ ${#archive_themes[@]} -eq 0 ]; then
        echo "No valid themes found in your archive!"
        echo "Tip: Place extracted Clover theme folders inside $ARCHIVE_DIR"
        pause_return
        continue
      fi

      echo "------------------------------------------"
      read -p "Select theme number to copy to EFI (0 to cancel): " choice
      [[ "$choice" == "0" ]] && continue

      if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#archive_themes[@]} ]; then
        echo "Invalid selection!"
        pause_return
        continue
      fi

      SELECTED_ARCHIVE="${archive_themes[$((choice-1))]}"

      cp -r "$ARCHIVE_DIR/$SELECTED_ARCHIVE" "$THEMES_DIR/"
      echo "Info: '$SELECTED_ARCHIVE' copied to EFI/CLOVER/themes/."

      read -p "Do you want to activate this theme now? (y/n): " activate_now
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
      themes=()
      i=1
      for dir in "$THEMES_DIR"/*/; do
        if [ -d "$dir" ] && [ -f "${dir}theme.plist" ]; then
          theme_name=$(basename "$dir")
          themes+=("$theme_name")
          if [ "$theme_name" == "$CURRENT_THEME" ]; then
            echo "  $i) $theme_name [ACTIVE]"
          else
            echo "  $i) $theme_name"
          fi
          ((i++))
        fi
      done

      if [ ${#themes[@]} -eq 0 ]; then
        echo "No themes available to delete!"
        pause_return
        continue
      fi

      echo "------------------------------------------"
      read -p "Select theme number to delete (0 to cancel): " choice
      [[ "$choice" == "0" ]] && continue

      if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#themes[@]} ]; then
        echo "Invalid selection!"
        pause_return
        continue
      fi

      TARGET_DEL="${themes[$((choice-1))]}"

      if [ "$TARGET_DEL" == "$CURRENT_THEME" ]; then
        echo "Warning: '$TARGET_DEL' is currently active! Deleting it will revert Clover to the embedded fallback theme."
      fi

      read -p "Are you sure you want to permanently delete '$TARGET_DEL' from EFI? (y/n): " confirm_del
      if [[ "$confirm_del" =~ ^[yY]$ ]]; then
        rm -rf "${THEMES_DIR:?}/$TARGET_DEL"
        echo "------------------------------------------"
        echo "Success! '$TARGET_DEL' removed from EFI."

        if [ "$TARGET_DEL" == "$CURRENT_THEME" ]; then
          remaining_theme=$(find "$THEMES_DIR" -mindepth 1 -maxdepth 1 -type d -exec test -f "{}/theme.plist" \; -print | head -n 1)
          if [ -n "$remaining_theme" ]; then
            rem_name=$(basename "$remaining_theme")
            read -p "Active theme deleted. Switch to '$rem_name' instead? (y/n): " switch_rem
            if [[ "$switch_rem" =~ ^[yY]$ ]]; then
              apply_theme "$rem_name"
            else
              apply_theme "embedded"
            fi
          else
            apply_theme "embedded"
          fi
        fi
        echo "=========================================="
      else
        echo "Deletion canceled."
      fi
      pause_return
      ;;

    4)
      apply_theme "embedded"
      pause_return
      ;;

    5)
      echo "------------------------------------------"
      read -p "Are you sure you want to uninstall Clover Theme Manager? (y/n): " confirm_uninst
      if [[ "$confirm_uninst" =~ ^[yY]$ ]]; then
        if [ -d "$ARCHIVE_DIR" ]; then
          read -p "Do you also want to delete your local theme archive ($ARCHIVE_DIR)? (y/n): " del_arch
          if [[ "$del_arch" =~ ^[yY]$ ]]; then
            rm -rf "$ARCHIVE_DIR"
            echo "[✓] Deleted theme archive: $ARCHIVE_DIR"
          else
            echo "[i] Kept theme archive: $ARCHIVE_DIR"
          fi
        fi

        for rc_file in "$REAL_HOME/.bashrc" "$REAL_HOME/.zshrc"; do
          if [ -f "$rc_file" ] && grep -q "clover-theme" "$rc_file"; then
            sed -i '/# Clover Theme Manager Alias/d' "$rc_file"
            sed -i '/alias clover-theme=/d' "$rc_file"
            chown "$REAL_USER":"$REAL_USER" "$rc_file"
            echo "[✓] Removed alias from $rc_file"
          fi
        done

        rm -f "$INSTALL_PATH"
        echo "[✓] Removed $INSTALL_PATH"
        echo "------------------------------------------"
        echo "Uninstallation complete! Restart your terminal or run 'unalias clover-theme'."
        exit 0
      else
        echo "Uninstallation canceled."
        pause_return
      fi
      ;;

    6)
      detect_esps_keep
      select_efi menu force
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
