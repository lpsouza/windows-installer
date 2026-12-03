# windows-installer

This repository contains PowerShell scripts and WinGet configurations to automate the setup and customization of Windows environments. You can use it as a reference to create your own configuration.

## Requirements

- **Windows 10 / 11** or **Windows Server 2022+**
- **Windows Package Manager (`winget`)** (pre-installed via App Installer from Microsoft Store)
- **PowerShell 5.1+ or PowerShell 7+** (native process architecture matching the OS, e.g., ARM64 on Snapdragon)
- **Administrator privileges**

## Structure

- `scripts/apply-winget-configuration.ps1`: Validates/installs `Microsoft.WinGet.DSC` and applies WinGet configuration with support for package filtering and interactive selection.
- `scripts/enable-remote-desktop.ps1`: Enables Remote Desktop with Network Level Authentication (NLA) and configures the inbound firewall rule.
- `scripts/windows-firewall.ps1`: Resets firewall rules, enforces default inbound blocking, and configures required inbound rules.
- `.config/configuration.winget`: WinGet Configuration file containing declarative package definitions.

## How to Use

Run scripts from an elevated PowerShell session:

```powershell
Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process
```

### Initial Setup (Full Execution)

To run the complete machine configuration:

```powershell
.\scripts\enable-remote-desktop.ps1
.\scripts\windows-firewall.ps1
.\scripts\apply-winget-configuration.ps1
```

### Manage Packages with WinGet Configuration

#### Install all applications

```powershell
.\scripts\apply-winget-configuration.ps1
```

#### Install a specific application

```powershell
.\scripts\apply-winget-configuration.ps1 -Package "Obsidian.Obsidian"
```

#### Install multiple specific applications

```powershell
.\scripts\apply-winget-configuration.ps1 -Package "Git.Git", "Microsoft.VisualStudioCode", "Docker.DockerDesktop"
```

#### Install applications using wildcards

```powershell
.\scripts\apply-winget-configuration.ps1 -Package "*Docker*", "*Sysinternals*"
```

#### Interactive selection

Select packages interactively using GUI GridView (or interactive console menu):

```powershell
.\scripts\apply-winget-configuration.ps1 -Interactive
```

#### List available applications

List all applications declared in `.config/configuration.winget`:

```powershell
.\scripts\apply-winget-configuration.ps1 -List
```

#### Optional: install DSC module for all users

```powershell
.\scripts\apply-winget-configuration.ps1 -InstallModuleForAllUsers
```

#### Optional: allow emulated PowerShell process

By default, `apply-winget-configuration.ps1` blocks execution if PowerShell runs emulated (e.g., x86/x64 on ARM64) to prevent installers from resolving the wrong architecture:

```powershell
.\scripts\apply-winget-configuration.ps1 -AllowEmulatedProcess
```

---

## Applications Installation Guide

This guide lists all applications available for installation through `.config/configuration.winget`.

### Core & Shell Tools

| Application | Package ID | Source | Architectures | Description |
| :--- | :--- | :--- | :--- | :--- |
| **PowerShell 7** | `Microsoft.PowerShell` | `winget` | `x64, ARM64` | Modern cross-platform PowerShell shell |
| **Intelligent Terminal** | `Microsoft.IntelligentTerminal` | `winget` | `x64, ARM64` | Windows Terminal with intelligent enhancements |
| **Starship** | `Starship.Starship` | `winget` | `x64, ARM64` | Fast, customizable cross-shell prompt |
| **gsudo** | `gerardog.gsudo` | `winget` | `x64, ARM64` | Sudo-like elevation tool for Windows |
| **Coreutils** | `Microsoft.Coreutils` | `winget` | `x64, ARM64` | Standard GNU core utilities |

### Development & DevOps

| Application | Package ID | Source | Architectures | Description |
| :--- | :--- | :--- | :--- | :--- |
| **Git** | `Git.Git` | `winget` | `x64, ARM64` | Distributed version control system |
| **Visual Studio Code** | `Microsoft.VisualStudioCode` | `winget` | `x64, ARM64` | Extensible code editor |
| **Docker Desktop** | `Docker.DockerDesktop` | `winget` | `x64, ARM64` | Container runtime and development environment |
| **Helm** | `Helm.Helm` | `winget` | `x64, ARM64` | The Kubernetes Package Manager |
| **k9s** | `Derailed.k9s` | `winget` | `x64, ARM64` | Kubernetes CLI management UI |
| **Google Antigravity** | `Google.Antigravity` | `winget` | `x64, ARM64` | Antigravity developer tools |
| **Google Antigravity CLI** | `Google.AntigravityCLI` | `winget` | `x64, ARM64` | Antigravity command line interface |
| **NVM for Windows** | `CoreyButler.NVMforWindows` | `winget` | `x64 (emulated on ARM64)` | Node.js version manager for Windows |
| **Python 3.12** | `Python.Python.3.12` | `winget` | `x64, ARM64` | Python programming language environment |

### System Utilities

| Application | Package ID | Source | Architectures | Description |
| :--- | :--- | :--- | :--- | :--- |
| **PowerToys** | `Microsoft.PowerToys` | `winget` | `x64, ARM64` | Windows system utilities for power users |
| **7-Zip** | `7zip.7zip` | `winget` | `x64, ARM64` | File archiver with high compression ratio |
| **Sysinternals Suite** | `Microsoft.Sysinternals.Suite` | `winget` | `x64, ARM64` | Complete suite of troubleshooting utilities |
| **RDCMan** | `Microsoft.Sysinternals.RDCMan` | `winget` | `x64 (emulated on ARM64)` | Remote Desktop Connection Manager |
| **Flameshot** | `Flameshot.Flameshot` | `winget` | `x64 (emulated on ARM64)` | Powerful screenshot and annotation tool |
| **Logi Options+** | `Logitech.OptionsPlus` | `winget` | `x64 (unified installer)` | Logitech device configuration app |
| **Rufus** | `Rufus.Rufus` | `winget` | `x64, ARM64` | Format and create bootable USB flash drives |

### Productivity & Networking

| Application | Package ID | Source | Architectures | Description |
| :--- | :--- | :--- | :--- | :--- |
| **Google Chrome** | `Google.Chrome` | `winget` | `x64, ARM64` | Fast and secure web browser |
| **Google Drive** | `Google.GoogleDrive` | `winget` | `x64, ARM64` | Cloud file storage and synchronization |
| **Tailscale** | `Tailscale.Tailscale` | `winget` | `x64, ARM64` | Zero-config Mesh VPN based on WireGuard |
| **Obsidian** | `Obsidian.Obsidian` | `winget` | `x64, ARM64` | Knowledge base and Markdown note-taking app |
| **1Password** | `AgileBits.1Password` | `winget` | `x64, ARM64` | Password manager and credential vault |
| **Todoist** | `9MWF2DWS5Z9N` | `msstore` | `Multi-arch (MS Store)` | Task manager, planner, and calendar |

---

## Other Configuration Scripts

### Remote Desktop Hardening

The `scripts/enable-remote-desktop.ps1` script enables Remote Desktop connections while applying security best practices:

- Enables RDP service (`fDenyTSConnections = 0`).
- Enforces **Network Level Authentication (NLA)** (`UserAuthentication = 1`) and TLS negotiation (`SecurityLayer = 2`).
- Restricts the RDP inbound firewall rule (`3389/TCP`) strictly to the **Private** network profile.

### Windows Firewall Configuration

The `scripts/windows-firewall.ps1` script hardens the network layer:

- Resets firewall policies to factory defaults using `netsh advfirewall reset`.
- Enforces **Default Inbound Block** (`DefaultInboundAction = Block`) and **Default Outbound Allow** across Domain, Public, and Private profiles.
- Creates explicit and idempotent inbound rules for **mDNS** (`5353/UDP`) and **Wireless Display** (`WUDFHost.exe`) restricted to the Private profile.
