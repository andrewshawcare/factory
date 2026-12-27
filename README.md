# factory
Factory provides automated software and configuration provisioning for a Windows workstation.

## Getting started

1. Run `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Unrestricted`
1. Run `.\provision-workstation.ps1`.

## Game development

Seven of the scripts install the software that you need to develop games with Unreal Engine 5.9 and coding agents.

| Script | Software | What it is for |
|---|---|---|
| `install-visual-studio.ps1` | Visual Studio 2026 Community | The compiler, the Windows SDK and the debugger for the C++ code of an Unreal Engine project. |
| `install-epic-games-launcher.ps1` | Epic Games Launcher | The launcher installs Unreal Engine. |
| `install-node-js.ps1` | Node.js LTS | Node.js runs the TypeScript tools of a game project. The package id `OpenJS.NodeJS.LTS` installs the newest version that has long-term support. On 2026-12-27, this was version 26.15.1. |
| `install-python.ps1` | Python 3.13 | The command `python` starts the agent scripts of Unreal Engine. These scripts are in the folder `Engine/Extras/AgentTools` of the engine's source repository, <https://github.com/UnrealEngine/UnrealEngine>. |
| `install-uv.ps1` | uv | `uv` runs a Python script together with the packages that the script needs. |
| `install-github-cli.ps1` | GitHub CLI | The command `gh` clones a private repository and opens a pull request. |
| `install-claude-code.ps1` | Claude Code | Claude Code is the coding agent. |

The script `install-visual-studio.ps1` installs the MSVC 14.50 toolset, because Unreal Engine 5.9 prefers the 14.50 toolset and refuses the 14.51 toolset. It installs no other MSVC toolset. The recommended components of a workload include the latest toolset, so the script does not install them. In Visual Studio 18.13.2, the latest toolset is MSVC 14.52.

For Unreal Engine 5.9, Epic's page "Setting Up Visual Studio" or the engine's file `Engine/Config/Windows/Windows_SDK.json` names each of the parts below. The script also leaves out these parts:

- Visual Studio Tools for Unreal Engine, the Visual Studio debugger tools for Unreal Engine Blueprints, the C++ profiling tools and the Unreal Engine installer. In Visual Studio 18.13.2, each of these four components depends on the latest toolset.
- The C++ AddressSanitizer. This component belongs to the latest toolset. The 14.50 toolset has its own AddressSanitizer.
- The workload ".NET Multi-platform App UI development". Epic's page names this workload, but the engine's file does not.

For each part that the script leaves out, a comment in the script gives the reason.

If you want to use one of the four components, add it in the Visual Studio Installer. The Visual Studio Installer then also installs the latest toolset, so UnrealBuildTool must choose between two toolsets. According to its source code, UnrealBuildTool chooses the 14.50 toolset. No build has confirmed this choice for this repository.

When you open your first Unreal Engine C++ project, the Solution Explorer of Visual Studio can show a warning about missing components. If you select **Install** in that warning, Visual Studio also installs the latest toolset, because the engine's file suggests that toolset.

The script looks for an installation of Visual Studio 2026 Community. Then it prints which of these three cases it found:

1. The installation is complete and holds each component that the script lists. The script installs nothing.
1. Visual Studio 2026 Community is installed, but a component is missing or the installation is not complete. An installation is not complete if it has an error or waits for a restart of Windows. The Visual Studio Installer adds the components to the installation.
1. Visual Studio 2026 Community is not installed. `winget` installs it together with the components.

In case 2 and case 3, the script looks at the installation again after the work and prints one of two results. The first result is that Visual Studio 2026 Community now holds each component of the list. The second result is that the script found no complete installation that holds each component of the list. If the Visual Studio Installer or `winget` ends with an exit code other than 0, the script also prints that code.

If the script prints the second result, do these steps:

1. Wait a few minutes. While the Visual Studio Installer works, it shows no window.
1. Restart Windows.
1. Run the script again.

After the scripts finish, a person must do five steps:

1. Restart Windows.
1. Install the NVIDIA app from <https://www.nvidia.com/en-us/software/nvidia-app/>. The app installs the driver for the graphics card. No script installs the app, because the winget community repository has no package for it.
1. Open the Epic Games Launcher and sign in.
1. In the launcher, select **Unreal Engine**, then **Library**, then the plus button beside **ENGINE VERSIONS**. Choose version 5.9 and select **Install**. The launcher shows two agreements. Read both, because since version 5.9 the licence can require royalty payments, seat fees or both. The launcher then asks you for the installation folder. **Options** lists a component named **Engine Source**. It is not known whether the launcher installs the folder `Engine/Extras/AgentTools`, with or without that component. After the installation, look for `Engine/Extras/AgentTools` in the folder of the engine.
1. Run `gh auth login`. Then run `claude` once and sign in.

## Checks

The workflow `Checks` parses each script twice, once with PowerShell 7 and once with Windows PowerShell 5.1. On a new Windows 11, Windows PowerShell 5.1 runs the scripts. No check runs an install script.

The workflow also makes sure that the winget community repository, `microsoft/winget-pkgs`, still has a package for each package id in an install script. An id has a package if the folder of one of its versions holds an installer manifest. Each install script must give its package id in a line of the form `$packageId = "Publisher.Package"`. The only exception is `install-wsl.ps1`, which installs without `winget`.

The workflow runs on each pull request, on each push to `master` and once a week. If the repository has no activity for 60 days, GitHub turns off the weekly run. To turn it on again, open the Actions page of the repository, select the workflow `Checks` and then select **Enable workflow**.
