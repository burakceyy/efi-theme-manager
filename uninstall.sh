#!/bin/bash

cd /tmp 2>/dev/null || exit 1

# Detect the real user even when run with sudo
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
CLOVER_ARCHIVE="$REAL_HOME/.clover-themes-archive"
OC_ARCHIVE="$REAL_HOME/.opencore-themes-archive"
INSTALL_PATH="/usr/local/bin/efi-theme-manager"
LEGACY_INSTALL_PATH="/usr/local/bin/clover-theme-manager"

if [ "$EUID" -ne 0 ]; then
  echo "Error: Please run the uninstaller with sudo."
  echo "Usage: sudo ./uninstall.sh"
  exit 1
fi

echo "=========================================="
echo "  Uninstalling EFI Theme Manager..."
echo "=========================================="

# 1. Remove installed script
if [ -f "$INSTALL_PATH" ]; then
  rm -f "$INSTALL_PATH"
  echo "[✓] Removed $INSTALL_PATH"
else
  echo "[i] Script not found at $INSTALL_PATH"
fi
if [ -f "$LEGACY_INSTALL_PATH" ]; then
  rm -f "$LEGACY_INSTALL_PATH"
  echo "[✓] Removed legacy $LEGACY_INSTALL_PATH"
fi

# 2. Remove alias from Bash and Zsh configs
remove_alias_from_rc() {
  local rc_file="$1"
  if [ -f "$rc_file" ] && grep -qE "alias (efi|clover)-theme=" "$rc_file"; then
    sed -i -e '/# EFI Theme Manager Alias/d' -e '/# Clover Theme Manager Alias/d' \
           -e '/alias efi-theme=/d' -e '/alias clover-theme=/d' "$rc_file"
    chown "$REAL_USER":"$REAL_USER" "$rc_file"
    echo "[✓] Removed alias from $rc_file"
  fi
}

remove_alias_from_rc "$REAL_HOME/.bashrc"
remove_alias_from_rc "$REAL_HOME/.zshrc"

# 3. Ask before deleting local theme archives
for arch in "$CLOVER_ARCHIVE" "$OC_ARCHIVE"; do
  if [ -d "$arch" ]; then
    read -p "Do you also want to delete your local theme archive ($arch)? (y/n): " del_archive
    if [[ "$del_archive" =~ ^[yY]$ ]]; then
      rm -rf "$arch"
      echo "[✓] Deleted theme archive at $arch"
    else
      echo "[i] Kept theme archive at $arch"
    fi
  fi
done

echo "------------------------------------------"
echo "Uninstallation complete!"
echo "Restart your terminal (or run 'unalias efi-theme') to clear the command."
echo "=========================================="
