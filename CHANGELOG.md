# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.04] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Libraries and pictures, Servers and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.03] - 2026-12-26

### Changed
- Tidy-up behind the scenes: the places where the app quietly carries on after a harmless hiccup (for example a picture that isn't really a picture) are now explained in the code. Nothing changes in how the app works.
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.02] - 2026-12-25

### Changed
- **Help** now names every button: Test connection, Open Settings (on a tab whose server is not set up yet) and Open Backups folder.

## [1.01] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.00] - 2026-12-12
First release.

### Added
- A tab for each server: Plex, Jellyfin and Emby. Each lists the server's libraries with the picture they have now, their kind, and which of your pictures matches them.
- Loose name matching: capitals, underscores, hyphens and words like Logo or Favourite don't count; Cinema, Films and Movies count as one, and so do TV, TV Shows and Series. With no same-name picture, the best partial match is used (a word like Comedy beats Films, so "Movies - Comedy" gets Favourite_Comedy).
- Now and New pictures side by side, your logos folder (subfolders too) as a grid of pictures with a Find a logo box and Clear button; click a picture to pick it.
- Set this picture on Jellyfin/Emby, Set all matched (after asking), and Remove picture.
- The old picture is saved in Backups\<server>\<library> <date>.jpg before it's replaced or removed, and Put old picture back puts it back.
- Plex is read only: it shows the same picture for every library of one kind and has no way for apps to change it.
- Settings: logos folder, each server's address and key with Test connection (keys encrypted for your Windows account); stays open after Save.
- Light, dark or the same as Windows; slim scroll bars; Help (F1), Refresh (F5) and About; remembers the window's size and place and the last tab.