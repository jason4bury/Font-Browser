<p align="center">
  <img src="assets/Font-Browser.png" alt="Font Browser icon" width="128">
</p>

# Font Browser

Preview folders of fonts in your own words, and install or remove them.

![Version](https://img.shields.io/badge/version-v1.04-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Font-Browser)

## ✨ Features

Font Browser is a PowerShell/WPF tool for looking through folders of fonts before you install them.

- **Every font in its own lettering**, writing your own words: type them at the top and pick the size. Each file shows in its own weight and style (Light, Bold Italic ...).
- **Folders of fonts** (.ttf, .otf, .ttc, folders inside folders too), and the fonts already installed on the PC. Add folder and Remove folder; nothing on the disk is touched.
- **A closer look** at the font you pick: the alphabet, numbers and your words at five sizes, with its styles, version, maker, licence and file.
- **Install for me**: installs the picked fonts for your Windows user, no administrator needed. They're ready in your apps straight away.
- **Remove**: takes out fonts you installed (their files go to the Recycle Bin). Fonts installed for everyone are left to Windows Settings.
- **Quick to open**: what it reads from each font is kept, so after the first time only new or changed fonts are read.
- Search by name, style or file (with a Clear button); marks which fonts are already installed, for you or for everyone.
- Light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Font Browser](docs/screenshots/main-window.png)
## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.

## 📦 Installation

1. Download `Font-Browser-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Font Browser.cmd** in the unzipped folder. It makes a **Font Browser** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Font Browser.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Font Browser v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Font Browser.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Font Browser (the shortcut, the Start menu, or **Font Browser.cmd**).
2. **Add folder...** and pick a folder of fonts (or pick **Installed fonts**).
3. Type your own words in the box at the top and set the size. Pick a font to see it larger on the right.
4. Pick the ones you want (Ctrl or Shift + click for several) and press **Install for me**. To take out ones you installed, pick them and press **Remove**.

## ⚙️ Configuration

**Where settings live:** `%APPDATA%\Font Browser\` (`settings.json`: your folders, the sample size and the look; `fonts-cache.json`: what was read from each font, so it opens quickly (safe to delete: it's made again); `Font Browser.log`: what was installed and removed).

Fonts are installed for your Windows user only: into `%LOCALAPPDATA%\Microsoft\Windows\Fonts` and listed under `HKEY_CURRENT_USER\Software\Microsoft\Windows NT\CurrentVersion\Fonts`, the same place Windows uses when you choose "Install" (not "Install for all users").
## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
