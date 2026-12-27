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
| `install-node-js.ps1` | Node.js 26 | Node.js runs the game orchestrator, which is written in TypeScript. |
| `install-python.ps1` | Python 3.13 | The agent scripts of Unreal Engine, in the folder `Engine/Extras/AgentTools`, start with the command `python`. |
| `install-uv.ps1` | uv | `uv` runs a Python script together with the packages that the script needs. |
| `install-github-cli.ps1` | GitHub CLI | The command `gh` clones a private repository and opens a pull request. |
| `install-claude-code.ps1` | Claude Code | Claude Code is the coding agent. |

The script `install-visual-studio.ps1` names the MSVC 14.50 toolset because Unreal Engine 5.9 refuses the 14.51 toolset. If Visual Studio is already installed, the script adds nothing to it. In that case, open the Visual Studio Installer and add each component that the script lists.

After the scripts finish, a person must do five steps:

1. Restart Windows.
1. Install the NVIDIA app from <https://www.nvidia.com/en-us/software/nvidia-app/>. The app installs the driver for the graphics card. No script installs the app, because the winget community repository has no package for it.
1. Open the Epic Games Launcher and sign in.
1. In the launcher, select **Unreal Engine**, then **Library**, then the plus button beside **ENGINE VERSIONS**. Choose version 5.9 and select **Install**. The launcher shows two agreements. Read both, because since version 5.9 the licence can require royalty payments, seat fees or both.
1. Run `gh auth login`. Then run `claude` once and sign in.

## Checks

The workflow `Checks` parses each script. It also makes sure that each package id in an install script still exists in the winget community repository, `microsoft/winget-pkgs`. The workflow runs on each pull request, on each push to `master` and once a week.
