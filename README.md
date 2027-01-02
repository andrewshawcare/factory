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
.\provision-workstation.ps1 -Only OpenAI.ChatGPT,OpenAI.Codex
.\provision-workstation.ps1 -Only WSL
.\provision-workstation.ps1 -Only Unreal.Toolchain -WhatIf
```

Use either `-Profile` or `-Only`. Separate names with commas in PowerShell. Factory validates the whole request first and installs shared packages once. The former per-app scripts are replaced by `-Only` and an exact catalog ID.

| Profile | Included software |
|---|---|
| Essentials | 1Password, Chrome and Discord |
| Development | Git, GitHub CLI, ChatGPT desktop with Codex, Codex CLI, Node.js LTS, Python 3.13, uv, PowerShell and VS Code |
| Gaming | Steam and WeMod |
| Containers | WSL 2 and Docker Desktop |
| Unreal | Git, GitHub CLI, ChatGPT desktop with Codex, Codex CLI, Node.js LTS, Python 3.13, uv, Epic Games Launcher and Visual Studio Community with the components below |
| Streaming | Elgato Camera Hub, Control Center, Stream Deck, Wave Link, Granola, FFmpeg Essentials and Streamlabs Desktop |

Development and Unreal each install [the desktop app and the standalone CLI](https://learn.chatgpt.com/docs/enterprise/windows-deployment). Open **ChatGPT** from Start for desktop access. In a new PowerShell window, run `codex --version`, then `codex` and choose **Sign in with ChatGPT**. Run `gh auth login` separately for GitHub.

**Migrating from WinGet.** Close running Codex CLI sessions and run `.\provision-workstation.ps1 -Only OpenAI.Codex`. Factory uses OpenAI's standalone installer to avoid a [missing WinGet command alias](https://github.com/openai/codex/issues/28321). It checks the standalone launcher with `--version` and verifies its directory on your user PATH before uninstalling the old WinGet CLI. Reruns reuse the verified installation. The desktop app is independent.

Factory uses the WinGet community source for ordinary apps and skips those WinGet already recognizes. Factory leaves desktop shortcuts and existing Linux distributions alone. The standalone app removal and taskbar utilities are outside provisioning.

**Docker Desktop is included in a full rebuild.** Selecting Docker also selects WSL 2. Factory requests no Linux distribution. The [Docker Desktop 4.103.0 manifest](https://github.com/microsoft/winget-pkgs/blob/08808447b4551697314753ce2e6fbb0fcdc0ee4b/manifests/d/Docker/DockerDesktop/4.103.0/Docker.DockerDesktop.installer.yaml#L13-L17) passes `--accept-license --backend=wsl-2 --no-windows-containers`. This accepts the Docker agreement, uses WSL 2 and disables Windows containers. [Review Docker's settings](https://docs.docker.com/desktop/setup/install/windows-install/) before running. Future package versions can change these defaults.

## Packages and profiles

Each profile in [the catalog](catalog.json) lists the packages it needs. Factory follows their dependencies and installs shared packages once. A full run includes every profile. Use `-Only` to select any package in the resolved plan.

| Selection | What it requests |
|---|---|
| `-Only Valve.Steam` | Steam alone |
| `-Only WeMod.WeMod` | WeMod alone |
| `-Only OpenAI.ChatGPT` | ChatGPT desktop with Codex |
| `-Only OpenAI.Codex` | Standalone Codex CLI and migration from the WinGet CLI |
| `-Only WSL` | WSL with no distribution |
| `-Only Docker.DockerDesktop` | WSL, then Docker Desktop |
| `-Only Microsoft.VisualStudio.Community` | The core Visual Studio IDE. Existing workloads stay installed |
| `-Only MSVC` | Visual Studio with the compiler and matching ATL |
| `-Only WindowsSDK` | Visual Studio with the selected Windows SDK |
| `-Only Unreal.Toolchain` | Visual Studio with MSVC, ATL, the SDK and Unreal development components |

**Command change.** If you used `-Only Microsoft.VisualStudio.Community` for the full Unreal setup, switch to `-Only Unreal.Toolchain`. The Unreal profile and full rebuild still include those tools.

### Updating the catalog

Add the exact WinGet ID to one or more profiles, then regenerate the lockfile. A catalog containing only ordinary WinGet apps needs just `profiles`.

```json
{
  "profiles": {
    "Gaming": ["Valve.Steam", "WeMod.WeMod"]
  }
}
```

Use `packages` to configure an installer, version, note or dependencies. Each ID in `requires` must appear in a profile or in `packages`. If an ordinary app is only a dependency, declare it under `packages` with `{}`.

For example, an editor that needs Git and the Unreal toolchain could have this entry under `packages`.

```json
{
  "Example.Editor": {
    "requires": { "Git.Git": "*", "Unreal.Toolchain": "[5.9]" }
  }
}
```

Use `*` for an unversioned reference. Ordinary WinGet apps follow the community source. For versioned prerequisites, use [NuGet version ranges](https://learn.microsoft.com/nuget/concepts/package-versioning#version-ranges). A bare version is a minimum and square brackets around a single version require that version. Provide alternatives under `options` when multiple versions are available. A preferred option yields to a shared constraint.

A package delivered through another installer names it in `via`. Factory combines the selected Visual Studio components into one setup call. Different profiles can share that installation. A new installation method belongs in [installers.ps1](installers.ps1).

[install-codex.ps1](install-codex.ps1) pins the OpenAI installer script and verifies its SHA-256 digest. The installer selects the latest stable CLI and manages its updates. When updating the installer, change its release URL and digest together.

After editing [catalog.json](catalog.json), regenerate [catalog.lock.json](catalog.lock.json) from the repository root with the .NET 10 SDK.

```powershell
dotnet restore resolve --locked-mode
dotnet run --project resolve --no-restore
git diff -- catalog.json catalog.lock.json
```

[NuGet.Resolver](https://www.nuget.org/packages/NuGet.Resolver) resolves all profiles together. Review and commit both files. Conflicts leave the previous plan intact. CI checks that the plan is current. The separate [NuGet lock](resolve/packages.lock.json) pins the resolver's own dependencies.

Workstations need neither the .NET SDK nor a NuGet restore. Factory reads the locked graph, checks the selected prerequisites before installing anything, and stops if inspection fails. Missing tools can be added. The WSL version is a minimum. MSVC accepts serviced builds in the selected family at or above the recorded build. The SDK must match the locked header directory. Installer payloads may still receive upstream updates.

## Reboots and retries

`-WhatIf` previews the selected operations, including prerequisites. It does not launch installers, inspect the live machine or predict exactly which apps WinGet will recognize. Use it with a full run, `-Profile` or `-Only`.

WSL runs before Docker. Factory checks Virtual Machine Platform, the Windows hypervisor, WslService and [Docker's minimum WSL version](https://docs.docker.com/desktop/features/wsl/) (2.1.5). It installs WSL with `--no-distribution` when needed and updates an existing WSL package only if it is too old. If Windows needs a restart, Docker waits and independent apps continue. Factory never requests an automatic restart. Existing Linux distributions are left in place.

Factory displays a result for each installer step and prints a retry command for unfinished work. You can also rerun the original command. Keep native warnings in view, since WinGet can report success even when a restart is needed.

| Exit | Meaning |
|---|---|
| 0 | All selected steps were already present or completed, or the preview or listing succeeded |
| 1 | At least one step failed. Check the reported error before retrying |
| 2 | Some steps are pending or deferred, with no failures. Follow the reported instructions and rerun |

Windows can require administrator access to enable WSL or modify Visual Studio. If necessary, reopen PowerShell as administrator under the same account and rerun only the affected step. Launch Docker Desktop after setup and check `docker version` in a new shell to verify that its engine is reachable.

## Game development

Run `.\provision-workstation.ps1 -Profile Unreal` to set up the tools for Unreal Engine 5.9 and coding agents. The launcher installs the engine separately. Use `-Only Unreal.Toolchain` to skip the launcher and the other apps.

The catalog translates [Epic's setup guidance](https://dev.epicgames.com/documentation/en-us/unreal-engine/setting-up-visual-studio-development-environment-for-cplusplus-projects-in-unreal-engine?application_version=5.9) and the engine's `Engine/Config/Windows/Windows_SDK.json` into a VS 2026 toolchain. Review both when updating Unreal. Factory requests MSVC 14.50 with matching ATL, requires a compiler product version of at least 14.50.35723 in that family, and prefers SDK 10.0.26100.0. Compiler servicing can leave an older directory name in place.

Factory omits recommended components and optional integrations that pull in the latest compiler. Additional toolsets can coexist. A successful check verifies the files and components. Build an Unreal C++ project to confirm which compiler UnrealBuildTool actually selects.

When you open your first Unreal Engine C++ project, the Solution Explorer of Visual Studio can show a warning about missing components. If you select **Install** in that warning, Visual Studio also installs the latest toolset, because the engine's file suggests that toolset.

Factory checks the components and restart state of Visual Studio 2026 Community using `vswhere`. It installs the product if absent and adds missing components to a healthy instance. If setup is incomplete or damaged, follow the message in Visual Studio Installer before rerunning. Factory verifies the same instance after a modification. A pending restart takes precedence over another modification.

After provisioning the Unreal tools, complete these steps.

1. Install the NVIDIA app from <https://www.nvidia.com/en-us/software/nvidia-app/>. The app installs the driver for the graphics card. No script installs the app, because the winget community repository has no package for it.
1. Open the Epic Games Launcher and sign in.
1. In the launcher, select **Unreal Engine**, then **Library**, then the plus button beside **ENGINE VERSIONS**. Choose version 5.9 and select **Install**. The launcher shows two agreements. Read both, because since version 5.9 the licence can require royalty payments, seat fees or both. The launcher then asks you for the installation folder. **Options** lists a component named **Engine Source**. It is not known whether the launcher installs the folder `Engine/Extras/AgentTools`, with or without that component. After the installation, look for `Engine/Extras/AgentTools` in the folder of the engine.

## Checks

Run `./tests/provision.Tests.ps1` for the offline checks. The workflow parses PowerShell scripts and tests selection, preflight, preview, retries, WSL and Visual Studio with simulated installers under Windows PowerShell 5.1 and PowerShell 7. It also checks each WinGet ID for a version containing an installer manifest in [microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs). A manifest check cannot prove that installation works on a particular PC.

To check the plan without rewriting it, run `dotnet run --project resolve -- --check` followed by `pwsh -File tests/resolve.Tests.ps1`. These tests exercise shared dependencies, incompatible preferences and conflicts.

The workflow runs on each pull request, on each push to `master` and once a week. If the repository has no activity for 60 days, GitHub turns off the weekly run. To turn it on again, open the Actions page of the repository, select the workflow `Checks` and then select **Enable workflow**.
