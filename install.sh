#!/bin/bash

# Detect the real user even when run with sudo
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
INSTALL_PATH="/usr/local/bin/efi-theme-manager"
LEGACY_INSTALL_PATH="/usr/local/bin/clover-theme-manager"
REPO_DIR="$(pwd)"

if [ "$EUID" -ne 0 ]; then
  echo "Error: Please run the installer with sudo."
  echo "Usage: sudo ./install.sh"
  exit 1
fi

echo "=========================================="
echo "   Installing EFI Theme Manager..."
echo "=========================================="

# 1. Install main script to /usr/local/bin
if [ ! -f "./efi-theme-manager.sh" ]; then
  echo "Error: efi-theme-manager.sh not found in the current directory!"
  exit 1
fi

cp ./efi-theme-manager.sh "$INSTALL_PATH"
chmod +x "$INSTALL_PATH"
echo "[✓] Script installed to $INSTALL_PATH"

# 2. Setup local theme archives (Clover + OpenCore)
CLOVER_ARCHIVE="$REAL_HOME/.clover-themes-archive"
OC_ARCHIVE="$REAL_HOME/.opencore-themes-archive"

mkdir -p "$CLOVER_ARCHIVE" "$OC_ARCHIVE"
chown -R "$REAL_USER":"$REAL_USER" "$CLOVER_ARCHIVE" "$OC_ARCHIVE"

# 2a. Clover themes
if [ -d "./themes" ] && [ "$(ls -A ./themes 2>/dev/null)" ]; then
  cp -rn ./themes/* "$CLOVER_ARCHIVE/"
  chown -R "$REAL_USER":"$REAL_USER" "$CLOVER_ARCHIVE"
  echo "[✓] Local bundled themes copied to $CLOVER_ARCHIVE"
else
  read -p "Download the official CloverHackyColor/CloverThemes collection (~200MB)? (y/n): " dl_themes
  if [[ "$dl_themes" =~ ^[yY]$ ]]; then
    if ! command -v git >/dev/null 2>&1; then
      echo "[!] Error: 'git' is required to download the theme collection."
      echo "    Please install git and re-run, or manually extract themes to $CLOVER_ARCHIVE."
    else
      echo "Cloning official CloverThemes repository (this may take a moment)..."
      TEMP_CLONE="/tmp/CloverThemes-clone"
      rm -rf "$TEMP_CLONE"

      if git clone --depth 1 "https://github.com/CloverHackyColor/CloverThemes.git" "$TEMP_CLONE"; then
        count=0
        for dir in "$TEMP_CLONE"/*/; do
          if [ -d "$dir" ] && [ -f "${dir}theme.plist" ]; then
            cp -rn "$dir" "$CLOVER_ARCHIVE/"
            ((count++))
          fi
        done

        chown -R "$REAL_USER":"$REAL_USER" "$CLOVER_ARCHIVE"
        rm -rf "$TEMP_CLONE"
        echo "[✓] Downloaded $count valid Clover themes into $CLOVER_ARCHIVE"
      else
        echo "[!] Failed to clone CloverThemes repository. Check your internet connection."
        rm -rf "$TEMP_CLONE"
      fi
    fi
  else
    echo "[✓] Empty Clover theme archive created at $CLOVER_ARCHIVE"
  fi
fi

# 2b. OpenCore (OpenCanopy) themes
read -p "Download the official OpenCanopy themes from acidanthera/OcBinaryData (~20MB)? (y/n): " dl_oc
if [[ "$dl_oc" =~ ^[yY]$ ]]; then
  if ! command -v git >/dev/null 2>&1; then
    echo "[!] Error: 'git' is required to download the OpenCore themes."
    echo "    Please install git and re-run, or place themes as <Vendor>/<Name> in $OC_ARCHIVE."
  else
    echo "Cloning OcBinaryData repository (this may take a moment)..."
    TEMP_OC="/tmp/OcBinaryData-clone"
    rm -rf "$TEMP_OC"

    if git clone --depth 1 "https://github.com/acidanthera/OcBinaryData.git" "$TEMP_OC"; then
      count=0
      for vendor in "$TEMP_OC"/Resources/Image/*/; do
        [ -d "$vendor" ] || continue
        for theme in "$vendor"*/; do
          if [ -d "$theme" ]; then
            mkdir -p "$OC_ARCHIVE/$(basename "$vendor")"
            cp -rn "$theme" "$OC_ARCHIVE/$(basename "$vendor")/"
            ((count++))
          fi
        done
      done

      chown -R "$REAL_USER":"$REAL_USER" "$OC_ARCHIVE"
      rm -rf "$TEMP_OC"
      echo "[✓] Downloaded $count OpenCore theme(s) into $OC_ARCHIVE"
    else
      echo "[!] Failed to clone OcBinaryData repository. Check your internet connection."
      rm -rf "$TEMP_OC"
    fi
  fi
else
  echo "[✓] Empty OpenCore theme archive created at $OC_ARCHIVE"
fi

# 3. Automatically add 'efi-theme' alias to Bash and Zsh configs
ALIAS_CMD="alias efi-theme='sudo /usr/local/bin/efi-theme-manager'"

# Clean up the old 'clover-theme' command from previous versions
if [ -f "$LEGACY_INSTALL_PATH" ]; then
  rm -f "$LEGACY_INSTALL_PATH"
  echo "[✓] Removed legacy $LEGACY_INSTALL_PATH"
fi
for rc_file in "$REAL_HOME/.bashrc" "$REAL_HOME/.zshrc"; do
  if [ -f "$rc_file" ] && grep -q "alias clover-theme=" "$rc_file"; then
    sed -i -e '/# Clover Theme Manager Alias/d' -e '/alias clover-theme=/d' "$rc_file"
    chown "$REAL_USER":"$REAL_USER" "$rc_file"
    echo "[✓] Removed legacy 'clover-theme' alias from $rc_file"
  fi
done

add_alias_to_rc() {
  local rc_file="$1"
  if [ -f "$rc_file" ]; then
    if ! grep -q "alias efi-theme=" "$rc_file"; then
      echo "" >> "$rc_file"
      echo "# EFI Theme Manager Alias" >> "$rc_file"
      echo "$ALIAS_CMD" >> "$rc_file"
      chown "$REAL_USER":"$REAL_USER" "$rc_file"
      echo "[✓] Alias 'efi-theme' added to $rc_file"
    else
      echo "[i] Alias already exists in $rc_file"
    fi
  fi
}

add_alias_to_rc "$REAL_HOME/.bashrc"
add_alias_to_rc "$REAL_HOME/.zshrc"

echo "------------------------------------------"
echo "Installation complete!"
echo "Restart your terminal (or run 'source ~/.bashrc' / 'source ~/.zshrc')"
echo "and simply type: efi-theme"
echo "=========================================="

# 4. Ask to delete cloned installation directory
if [ -f "$REPO_DIR/efi-theme-manager.sh" ] && [ "$REPO_DIR" != "$REAL_HOME" ] && [ "$REPO_DIR" != "/" ]; then
  echo ""
  read -p "Do you want to remove the cloned installer folder ($REPO_DIR)? (y/n): " del_repo
  if [[ "$del_repo" =~ ^[yY]$ ]]; then
    cd /tmp && rm -rf "$REPO_DIR"
    echo "[✓] Removed cloned folder: $REPO_DIR"
    echo "[i] Important: Run 'cd ~' to return to your home directory."
  fi
fi
