<div align="center">

# 🎨 EFI Theme Manager

**Manage Clover themes and OpenCore (OpenCanopy) picker themes straight from Linux.**
No manual EFI mounting. No hand-editing `config.plist`.

![Shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Linux-FCC624?logo=linux&logoColor=black)
![Bootloaders](https://img.shields.io/badge/bootloaders-Clover%20%7C%20OpenCore-8A2BE2)
![License](https://img.shields.io/badge/license-MIT-blue)

</div>

---

## ✨ Features

|     |     |
| --- | --- |
| 🧩 **Clover + OpenCore** | One tool for both bootloaders. It detects `EFI/CLOVER` and `EFI/OC` on its own, even when both live on the same EFI partition. |
| 🔍 **Multi-EFI detection** | Finds every EFI System Partition (GPT GUID, with a FAT32 fallback) and shows which bootloader each one contains. |
| 🔌 **Auto-mount & safe unmount** | Mounts unmounted EFI partitions for you, unmounts the ones without Clover/OpenCore right away, and cleans up everything it mounted on exit. |
| 🔀 **Switch on the fly** | Rescan and jump to another EFI partition or bootloader from the menu, no restart needed. |
| 🎨 **Theme management** | Switch, install, delete, or reset themes with a simple numbered menu. |
| 📦 **Local theme archives** | Optionally downloads [CloverThemes](https://github.com/CloverHackyColor/CloverThemes) (~200 MB) and the official OpenCanopy themes from [OcBinaryData](https://github.com/acidanthera/OcBinaryData) (~20 MB) to your home folder, so your small EFI partition stays free. |
| 🛡️ **Safe deletion** | Deleting the active theme offers another installed theme or falls back to the default (`embedded` for Clover, `Auto` for OpenCore). |
| 💾 **Automatic backup** | Saves `config.plist.bak` before every change. |
| 🧹 **Built-in uninstaller** | Removes the script, shell alias, and optionally your archives. |

## 📋 Requirements

- `bash`, `util-linux` (`lsblk`, `mount`), `awk`, `sed`: preinstalled on almost every distro
- `git`: only needed if you want the installer to download the theme collections
- Root access (`sudo`)

## 🚀 Installation

```bash
git clone https://github.com/burakceyy/efi-theme-manager
cd efi-theme-manager
chmod +x install.sh
sudo ./install.sh
```

The installer asks whether to download the Clover and OpenCore theme collections and whether to delete the cloned folder afterward. When it finishes, reload your shell:

```bash
source ~/.bashrc   # or: source ~/.zshrc
```

## 🕹️ Usage

Run from any directory:

```bash
efi-theme
```

The tool lists every EFI partition together with the bootloader it found, and asks which one to manage:

```
EFI Partitions found:
  1) /dev/nvme0n1p1 (512M, Samsung SSD) - OpenCore
  2) /dev/sda1 (200M, Toshiba HDD) - Clover
  3) /dev/sda2 (200M, Toshiba HDD) - OpenCore
     /dev/sdb1 (512M, USB Disk) - no Clover/OpenCore, skipped
```

If only one target exists, it is selected automatically.

### Menu

| #   | Option | What it does |
| --- | --- | --- |
| 1   | **Select an installed theme** | Activate a theme that is already on the EFI partition. |
| 2   | **Install from local archive** | Copy a theme from your archive to EFI, optionally activating it. |
| 3   | **Delete a theme** | Remove a theme from the EFI partition. |
| 4   | **Reset to default** | Set the fallback theme (`embedded` for Clover, `Auto` for OpenCore). |
| 5   | **Uninstall** | Remove the tool, alias, and optionally the archives. |
| 6   | **Switch EFI partition / bootloader** | Rescan and pick another target. |
| 0   | **Exit** | Unmounts anything the tool mounted and quits. |

### How each bootloader is handled

|     | Clover | OpenCore |
| --- | --- | --- |
| Config file | `EFI/CLOVER/config.plist` | `EFI/OC/config.plist` |
| Theme location | `EFI/CLOVER/themes/<Theme>/` (needs `theme.plist`) | `EFI/OC/Resources/Image/<Vendor>/<Name>/` (`.icns` files) |
| Key that is changed | `Theme` | `Misc → Boot → PickerVariant` (e.g. `Acidanthera\GoldenGate`) |
| Default | `embedded` | `Auto` |
| Archive | `~/.clover-themes-archive` | `~/.opencore-themes-archive` |

For OpenCore, the tool also warns you if `OpenCanopy.efi` is missing from `EFI/OC/Drivers` or if `PickerMode` is not `External`, since OpenCanopy themes need both.

### Adding your own themes

- **Clover:** drop an extracted theme folder (it must contain a `theme.plist`) into `~/.clover-themes-archive`.
- **OpenCore:** drop a theme as `<Vendor>/<Name>` (a folder with `.icns` files) into `~/.opencore-themes-archive`.

Then use option **2** to install it.

## 🔄 Upgrading from `clover-theme`

Earlier versions were called *Clover Theme Manager* and used the `clover-theme` command. Just run `sudo ./install.sh` again: it removes the old command and alias and sets up `efi-theme` instead. Your theme archives are kept.

## 🗑️ Uninstallation

- **From the menu:** run `efi-theme` and choose **5**.
  
- **With the script:** from the cloned repository, run
  
  ```bash
  chmod +x uninstall.sh
  sudo ./uninstall.sh
  ```
  

## 📄 License

Released under the [MIT License](LICENSE).
