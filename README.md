# Factory

Rebuild a Windows 11 x64 workstation or install selected tools. Run these commands from Windows PowerShell 5.1 or PowerShell 7.

## Getting started

1. Clone the repository or download its ZIP, review it and extract it. Open PowerShell in the repository folder as the user who will use the apps.
2. Check `winget --version`. On first sign-in, [App Installer registration](https://learn.microsoft.com/en-us/windows/package-manager/winget/#install-winget) can take a few minutes. If local scripts are blocked and your policy permits, use `Set-ExecutionPolicy -Scope Process RemoteSigned` for this session. Review [downloaded files](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file) before unblocking them.
3. Run `.\provision-workstation.ps1 -List` to see the catalog. Preview a full rebuild with `.\provision-workstation.ps1 -WhatIf`. Run `.\provision-workstation.ps1` for a full rebuild. Windows may ask for administrator approval. Close Visual Studio before changing its components.

## Select software

```powershell
.\provision-workstation.ps1 -Profile Containers,Unreal -WhatIf
.\provision-workstation.ps1 -Profile Development,Streaming
.\provision-workstation.ps1 -Only Git.Git,GitHub.cli
.\provision-workstation.ps1 -Only WSL
```

Use either `-Profile` or `-Only`. Separate names with commas in PowerShell. Factory validates the whole request first and installs shared packages once. The former per-app scripts are replaced by `-Only` and an exact catalog ID.

| Profile | Included software |
|---|---|
| Essentials | 1Password, Chrome and Discord |
| Development | Git, GitHub CLI, Claude Code, Node.js LTS, Python 3.13, uv, PowerShell and VS Code |
| Containers | WSL 2 and Docker Desktop |
| Unreal | Git, GitHub CLI, Claude Code, Node.js LTS, Python 3.13, uv, Epic Games Launcher and Visual Studio Community with the components below |
| Streaming | Elgato Camera Hub, Control Center, Stream Deck, Wave Link and Streamlabs Desktop |

Edit [packages.psd1](packages.psd1) to add a WinGet ID and assign one or more profiles. Factory uses the community source and skips ordinary apps WinGet already recognizes. Factory leaves desktop shortcuts and existing Linux distributions alone. The standalone app removal and taskbar utilities are outside provisioning.

**Docker Desktop is included in a full rebuild.** Selecting Docker also selects WSL 2. Factory requests no Linux distribution. The [Docker Desktop 4.103.0 manifest](https://github.com/microsoft/winget-pkgs/blob/08808447b4551697314753ce2e6fbb0fcdc0ee4b/manifests/d/Docker/DockerDesktop/4.103.0/Docker.DockerDesktop.installer.yaml#L13-L17) passes `--accept-license --backend=wsl-2 --no-windows-containers`. This accepts the Docker agreement, uses WSL 2 and disables Windows containers. [Review Docker's settings](https://docs.docker.com/desktop/setup/install/windows-install/) before running. Future package versions can change these defaults.

## Reboots and retries

`-WhatIf` previews the selected operations, including prerequisites. It does not launch installers, inspect the live machine or predict exactly which apps WinGet will recognize. Use it with a full run, `-Profile` or `-Only`.

WSL runs before Docker. Factory checks Virtual Machine Platform, the Windows hypervisor, WslService and [Docker's minimum WSL version](https://docs.docker.com/desktop/features/wsl/) (2.1.5). It installs WSL with `--no-distribution` when needed and updates an existing WSL package only if it is too old. If Windows needs a restart, Docker waits and independent apps continue. Factory never requests an automatic restart. Existing Linux distributions are left in place.

Factory displays a result for each requested item and prints a retry command for unfinished work. You can also rerun the original command. Keep native warnings in view, since WinGet can report success even when a restart is needed.

| Exit | Meaning |
|---|---|
| 0 | All selected steps were already present or completed, or the preview or listing succeeded |
| 1 | At least one step failed. Check the reported error before retrying |
| 2 | Some steps are pending or deferred, with no failures. Follow the reported instructions and rerun |

Windows can require administrator access to enable WSL or modify Visual Studio. If necessary, reopen PowerShell as administrator under the same account and rerun only the affected step. Launch Docker Desktop after setup and check `docker version` in a new shell to verify that its engine is reachable.

## Game development

Run `.\provision-workstation.ps1 -Profile Unreal` to set up the tools for Unreal Engine 5.9 and coding agents. The launcher installs the engine separately. To run just the compiler setup, use `-Only Microsoft.VisualStudio.Community`.

The script `install-visual-studio.ps1` installs the MSVC 14.50 toolset, because Unreal Engine 5.9 prefers the 14.50 toolset and refuses the 14.51 toolset. It installs no other MSVC toolset. The recommended components of a workload include the latest toolset, so the script does not install them. In Visual Studio 18.13.2, the latest toolset is MSVC 14.52.

For Unreal Engine 5.9, Epic's page "Setting Up Visual Studio" or the engine's file `Engine/Config/Windows/Windows_SDK.json` names each of the parts below. The script also leaves out these parts:

- Visual Studio Tools for Unreal Engine, the Visual Studio debugger tools for Unreal Engine Blueprints, the C++ profiling tools and the Unreal Engine installer. In Visual Studio 18.13.2, each of these four components depends on the latest toolset.
- The C++ AddressSanitizer. This component belongs to the latest toolset. The 14.50 toolset has its own AddressSanitizer.
- The workload ".NET Multi-platform App UI development". Epic's page names this workload, but the engine's file does not.

For each part that the script leaves out, a comment in the script gives the reason.

If you want to use one of the four components, add it in the Visual Studio Installer. The Visual Studio Installer then also installs the latest toolset, so UnrealBuildTool must choose between two toolsets. According to its source code, UnrealBuildTool chooses the 14.50 toolset. No build has confirmed this choice for this repository.

When you open your first Unreal Engine C++ project, the Solution Explorer of Visual Studio can show a warning about missing components. If you select **Install** in that warning, Visual Studio also installs the latest toolset, because the engine's file suggests that toolset.

Factory checks the components and restart state of Visual Studio 2026 Community using `vswhere`. It installs the product if absent and adds missing components to a healthy instance. If setup is incomplete or damaged, follow the message in Visual Studio Installer before rerunning. Factory verifies the same instance after a modification. A pending restart takes precedence over another modification.

After provisioning the Unreal tools, complete these steps.

1. Install the NVIDIA app from <https://www.nvidia.com/en-us/software/nvidia-app/>. The app installs the driver for the graphics card. No script installs the app, because the winget community repository has no package for it.
1. Open the Epic Games Launcher and sign in.
1. In the launcher, select **Unreal Engine**, then **Library**, then the plus button beside **ENGINE VERSIONS**. Choose version 5.9 and select **Install**. The launcher shows two agreements. Read both, because since version 5.9 the licence can require royalty payments, seat fees or both. The launcher then asks you for the installation folder. **Options** lists a component named **Engine Source**. It is not known whether the launcher installs the folder `Engine/Extras/AgentTools`, with or without that component. After the installation, look for `Engine/Extras/AgentTools` in the folder of the engine.
1. Run `gh auth login`. Then run `claude` once and sign in.

## Checks

Run `./tests/provision.Tests.ps1` for the offline checks. The workflow parses PowerShell scripts and tests selection, preview, retries, WSL and Visual Studio with simulated installers under Windows PowerShell 5.1 and PowerShell 7. It also checks each catalog ID for a version containing an installer manifest in [microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs). A manifest check cannot prove that installation works on a particular PC.

The workflow runs on each pull request, on each push to `master` and once a week. If the repository has no activity for 60 days, GitHub turns off the weekly run. To turn it on again, open the Actions page of the repository, select the workflow `Checks` and then select **Enable workflow**.
