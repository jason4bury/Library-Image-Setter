<p align="center">
  <img src="assets/Library-Image-Setter.png" alt="Library Image Setter icon" width="128">
</p>

# Library Image Setter

Put your own pictures on the libraries in Jellyfin, Emby and Plex.

![Version](https://img.shields.io/badge/version-v1.01-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Library-Image-Setter)

## ✨ Features

Library Image Setter is a PowerShell/WPF tool for setting the pictures of your media server's libraries (the Films, TV Shows and Music tiles on the home screen) from a folder of pictures you keep.

- **A tab for each server**: Plex, Jellyfin and Emby. Each lists the server's libraries with the picture they have now and what kind of library they are.
- **Matches by name**: each library is matched to a picture in your logos folder (subfolders too). Capitals, underscores, hyphens and words like *Logo* or *Favourite* don't count, *Cinema*, *Films* and *Movies* count as one, and so do *TV*, *TV Shows* and *Series*. So `Cinema_Logo.jpg` goes with **Films**, `TV_Logo.png` with **TV Shows** and `Favourite_Comedy.png` with **Comedy**. With no picture of the same name, the best partial match is used, where a word like *Comedy* counts for more than *Films*, so **Movies - Comedy** gets `Favourite_Comedy.png`. Each library says `Matched: ...`, `Picked: ...` or `No match - pick one`.
- **Now and New** side by side, and your pictures as a grid, with a **Find a logo** box (and Clear). Click a picture to pick it.
- **Set this picture** on one library, or **Set all matched** in one go (after asking). **Remove picture** takes a library's picture away.
- **Nothing is lost**: before a picture is replaced or removed, the old one is saved in `Backups\<server>\<library> <date>.jpg`, and **Put old picture back** puts it back.
- **Plex is read only**: Plex shows the same picture for every library of one kind and has no way for apps to change it, so the Plex tab only lists your libraries. Nothing on Plex is changed.
- **Settings** with each server's address and key, **Test connection** buttons, and the logos folder. Keys are encrypted for your Windows account.
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About. It remembers the window's size and place and the last tab.

## 🖼️ Screenshots

![Matching libraries to pictures on Jellyfin](docs/screenshots/main-window.png)

![The dark look](docs/screenshots/main-window-dark.png)

![The Plex tab lists the libraries only](docs/screenshots/plex.png)

*The libraries, pictures and servers in the screenshots are made up for testing.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- A Jellyfin or Emby server and an API key for it (Jellyfin: **Dashboard > API Keys > +**; Emby: **Settings > Advanced > API Keys**). For the Plex tab, your Plex address and X-Plex-Token.
- A folder of pictures for your libraries (JPG, PNG or WebP). Wide pictures (16:9) look best. WebP needs the WebP Image Extensions from the Microsoft Store.

Emby uses the same way of setting pictures as Jellyfin (`POST /Items/{id}/Images/Primary`). Version 1.00 was tested against Jellyfin's way of doing it but not on a real Emby server: if something doesn't work on yours, please open an issue.

## 📦 Installation

1. Download `Library-Image-Setter-v1.01.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Library Image Setter.cmd** in the unzipped folder. It makes a **Library Image Setter** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Library Image Setter.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Library Image Setter v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Library Image Setter.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon; it isn't part of the release.

## 🚀 Usage

1. Start Library Image Setter and press **Settings**. Choose your logos folder, type the address and key of each server you have, press **Test connection**, then **Save** and **Close**.
2. Pick the server's tab. Click a library: **Now** is its picture now and **New** is the one it will get.
3. If the match is wrong (or there's none), click another picture on the right. **Find a logo** narrows them down.
4. Press **Set this picture on Jellyfin** (or Emby), or **Set all matched** for every library with a picture.
5. Changed your mind? **Put old picture back**.

**Keys:** F1 Help, F5 Refresh.

## ⚙️ Configuration

**Settings** has the logos folder (Clear and Browse), the address and key of Plex, Jellyfin and Emby (each with Clear and Test connection) and the look (Light, Dark or the same as Windows). Settings stays open after Save.

**Where settings live:** everything Library Image Setter stores is in `%APPDATA%\Library Image Setter\`: `settings.json` (the keys in it are encrypted with Windows DPAPI, so only your Windows account on this PC can read them) and `Backups\`, the old pictures. It's never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it. The app only talks to the servers you set up.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).