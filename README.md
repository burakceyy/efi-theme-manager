<div align="center">

# 🍀 Clover Theme Manager

**Manage Clover bootloader themes straight from Linux.**
No manual EFI mounting. No hand-editing `config.plist`.

![Shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Linux-FCC624?logo=linux&logoColor=black)
![License](https://img.shields.io/badge/license-MIT-blue)

</div>

---

## ✨ Features

|     |     |
| --- | --- |
| 🔍 **Multi-EFI detection** | Finds every EFI System Partition (GPT GUID, with a FAT32 fallback) and shows which ones contain Clover. |
| 🔌 **Auto-mount & safe unmount** | Mounts unmounted EFI partitions for you, unmounts the ones without Clover right away, and cleans up everything it mounted on exit. |
| 🔀 **Switch EFI on the fly** | Rescan and jump to another EFI partition from the menu, no restart needed. |
| 🎨 **Theme management** | Switch, install, delete, or reset themes with a simple numbered menu. |
| 📦 **Local theme archive** | Optionally downloads the official [CloverThemes](https://github.com/CloverHackyColor/CloverThemes) collection (~200 MB) to `~/.clover-themes-archive`, so your small EFI partition stays free. |
| 🛡️ **Safe deletion** | Deleting the active theme offers another installed theme or falls back to Clover's `embedded` theme. |
| 💾 **Automatic backup** | Saves `config.plist.bak` before every change. |
| 🧹 **Built-in uninstaller** | Removes the script, shell alias, and optionally your archive. |

## 📋 Requirements

- `bash`, `util-linux` (`lsblk`, `mount`), `awk`, `sed`: preinstalled on almost every distro
- `git`: only needed if you want the installer to download the official theme collection
- Root access (`sudo`)

## 🚀 Installation

```bash
git clone https://github.com/burakceyy/clover-theme-manager
cd clover-theme-manager
chmod +x install.sh
sudo ./install.sh
```

The installer will ask whether to download the official theme collection and whether to delete the cloned folder afterward. When it finishes, reload your shell:

```bash
source ~/.bashrc   # or: source ~/.zshrc
```

## 🕹️ Usage

Run from any directory:

```bash
clover-theme
```

If your system has several EFI partitions with Clover, the tool lists them and asks which one to use:

```
EFI Partitions found:
  1) /dev/nvme0n1p1 (512M, Samsung SSD) - Clover found
  2) /dev/sda1 (200M, Toshiba HDD) - Clover found
  3) /dev/sdb1 (512M, USB Disk) - no Clover
```

With a single Clover installation it is selected automatically.

### Menu

| #   | Option | What it does |
| --- | --- | --- |
| 1   | **Select an installed theme** | Activate a theme from `EFI/CLOVER/themes/`. |
| 2   | **Install from local archive** | Copy a theme from `~/.clover-themes-archive` to EFI, optionally activating it. |
| 3   | **Delete a theme** | Remove a theme folder from the EFI partition. |
| 4   | **Reset to default** | Set the `embedded` fallback theme. |
| 5   | **Uninstall** | Remove the tool, alias, and optionally the archive. |
| 6   | **Switch EFI partition** | Rescan and switch to another EFI with Clover. |
| 0   | **Exit** | Unmounts anything the tool mounted and quits. |

### Adding your own themes

Drop any extracted Clover theme folder (it must contain a `theme.plist`) into `~/.clover-themes-archive`, then use option **2** to install it.

## 🗑️ Uninstallation

- **From the menu:** run `clover-theme` and choose **5**.
  
- **With the script:** from the cloned repository, run
  
  ```bash
  chmod +x uninstall.sh
  sudo ./uninstall.sh
  ```
  

## 📄 License

Released under the [MIT License](LICENSE).
