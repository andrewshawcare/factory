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

## Dependency plan

Factory reads [dependencies.lock.json](dependencies.lock.json) on the PC. A preview shows the selected versions without probing Windows. On a real run, Factory inspects the selected prerequisites before changing anything. If an inspection fails, repair the reported problem and rerun. Missing components can be added. Existing compatible tools stay in place.

### Updating requirements

Edit [dependencies.json](dependencies.json) when a requirement spans installers. Each target uses a catalog ID. Each package describes a supported capability, its [NuGet version ranges](https://learn.microsoft.com/nuget/concepts/package-versioning#version-ranges) and the Visual Studio components that provide it, if applicable. A preferred version may yield to another compatible choice. The WSL version is a minimum. The MSVC version is the minimum serviced build in that compiler family. The SDK version identifies the exact header directory.

Use a .NET 10 SDK on the maintainer machine to refresh the plan from the repository root.

```powershell
dotnet restore resolve --locked-mode
dotnet run --project resolve --no-restore
git diff -- dependencies.json dependencies.lock.json
```

[NuGet.Resolver](https://www.nuget.org/packages/NuGet.Resolver) chooses versions for all targets together, so profiles can be combined. Each target then gets just its own prerequisites at those versions. Conflicts leave the existing lock intact. Commit the manifest and generated plan together. CI regenerates the plan in memory and rejects drift. The separate [NuGet lock](resolve/packages.lock.json) pins the resolver's own dependencies.

Another catalog app can require the same toolchain and constrain its SDK. For example, an entry under `targets` with `{ "Unreal.Toolchain": "[5.9]", "WindowsSDK": "[10.0.22621,10.0.28000)" }` selects the complete Visual Studio setup before that app. Multiple consumers share one installation. If the toolchain needs a restart, those apps wait.

The plan covers WSL and the complete Visual Studio toolchain. A new kind of prerequisite needs a way to inspect and install it in PowerShell. WinGet applications and installer payloads still receive upstream updates. No .NET SDK or NuGet restore is needed for provisioning.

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

The catalog translates [Epic's setup guidance](https://dev.epicgames.com/documentation/en-us/unreal-engine/setting-up-visual-studio-development-environment-for-cplusplus-projects-in-unreal-engine?application_version=5.9) and the engine's `Engine/Config/Windows/Windows_SDK.json` into a VS 2026 toolchain. Review both when updating Unreal. Factory requests MSVC 14.50 with matching ATL, requires a compiler product version of at least 14.50.35723 in that family, and prefers SDK 10.0.26100.0. Compiler servicing can leave an older directory name in place.

Factory omits recommended components and optional integrations that pull in the latest compiler. Additional toolsets can coexist. A successful check verifies the files and components. Build an Unreal C++ project to confirm which compiler UnrealBuildTool actually selects.

When you open your first Unreal Engine C++ project, the Solution Explorer of Visual Studio can show a warning about missing components. If you select **Install** in that warning, Visual Studio also installs the latest toolset, because the engine's file suggests that toolset.

Factory checks the components and restart state of Visual Studio 2026 Community using `vswhere`. It installs the product if absent and adds missing components to a healthy instance. If setup is incomplete or damaged, follow the message in Visual Studio Installer before rerunning. Factory verifies the same instance after a modification. A pending restart takes precedence over another modification.

After provisioning the Unreal tools, complete these steps.

1. Install the NVIDIA app from <https://www.nvidia.com/en-us/software/nvidia-app/>. The app installs the driver for the graphics card. No script installs the app, because the winget community repository has no package for it.
1. Open the Epic Games Launcher and sign in.
1. In the launcher, select **Unreal Engine**, then **Library**, then the plus button beside **ENGINE VERSIONS**. Choose version 5.9 and select **Install**. The launcher shows two agreements. Read both, because since version 5.9 the licence can require royalty payments, seat fees or both. The launcher then asks you for the installation folder. **Options** lists a component named **Engine Source**. It is not known whether the launcher installs the folder `Engine/Extras/AgentTools`, with or without that component. After the installation, look for `Engine/Extras/AgentTools` in the folder of the engine.
1. Run `gh auth login`. Then run `claude` once and sign in.

## Checks

Run `./tests/provision.Tests.ps1` for the offline checks. The workflow parses PowerShell scripts and tests selection, preflight, preview, retries, WSL and Visual Studio with simulated installers under Windows PowerShell 5.1 and PowerShell 7. It also checks each catalog ID for a version containing an installer manifest in [microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs). A manifest check cannot prove that installation works on a particular PC.

To check the plan without rewriting it, run `dotnet run --project resolve -- --check` followed by `pwsh -File tests/resolve.Tests.ps1`. These tests exercise shared dependencies, incompatible preferences and conflicts.

The workflow runs on each pull request, on each push to `master` and once a week. If the repository has no activity for 60 days, GitHub turns off the weekly run. To turn it on again, open the Actions page of the repository, select the workflow `Checks` and then select **Enable workflow**.
