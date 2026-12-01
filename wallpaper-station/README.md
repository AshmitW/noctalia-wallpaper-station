# Wallpaper Station

One place for your wallpapers: browse your folders and Wallhaven, rotate through weighted sources, and play animated GIFs through awww while Noctalia keeps generating your theme colors.

## Plugin

| Field | Value |
| --- | --- |
| ID | `ashmitw/wallpaper-station` |
| Entries | Service: `core`; panel: `grid`; layers: `deck`, `gallery`, `strip`; bar widget: `widget`; shortcut: `tile` |

## Features

- Grid panel, coverflow deck, filmstrip and fullscreen gallery, all virtualized for large libraries.
- Local library with thumbnails, favorites, never-show, folder tags, sorting and a color ribbon.
- Wallhaven search with purity, category, toplist, ratio and color filters, saved searches and collections.
- Weighted rotation over folders, saved searches, collections and hand-picked wallpapers, with Local, Wallhaven and Mixed presets.
- Per-monitor wallpapers matched to each monitor's shape, with the theme colors taken from the monitor you choose.
- GIFs play through awww and are pre-scaled per monitor; rotation pauses while a window is fullscreen (GIFs can pause too, off by default).
- Video to GIF converter with size and memory estimates, and crop to monitor.
- Status screen with a self-test.

## Requirements

- `find` and `coreutils` for the library scan and cache (required).
- `awww` for GIFs. Without it, everything is drawn by Noctalia and GIFs show their first frame.
- `ffmpeg` and `ffprobe` for thumbnails, GIF preparation, the converter and cropping.
- `python3` for the crop tool.
- `hyprctl` for the fullscreen check on Hyprland.
- `xdg-open` to open Wallhaven pages (otherwise the link is copied).

Fedora: `sudo dnf install awww ffmpeg python3` · Arch: `sudo pacman -S awww ffmpeg python`

## Usage

Click the bar widget (`ashmitw/wallpaper-station:widget`) or toggle the panel:

```sh
noctalia msg panel-toggle ashmitw/wallpaper-station:grid
```

The control center tile pauses rotation on click and cycles presets on right click; with rotation off it reads "Rotation off" and a click opens the Rotation screen. Noctalia shows at most 6 control center shortcuts, so add the tile in place of a default one. Changing any plugin setting makes Noctalia close the open grid panel. In the grid, arrows or `hjkl` move, Enter applies, Shift+Enter applies to the focused monitor, Space previews, `f` favorites, `p` adds to rotation, Ctrl+K keeps, `x` hides, `c` crops, `/` searches and `.` opens the actions.

## Settings

Each setting is described on the plugin's settings page. Rotation sources, weights and presets are edited in the Rotation screen. Turn on Dry run for a first test: rotation and Apply then only log what they would do.

## IPC

```sh
noctalia msg plugin ashmitw/wallpaper-station:core all <verb> [payload]
```

Verbs: `open [grid|deck|strip|gallery] [tab]`, `close`, `next`, `prev`, `pause`, `resume`, `toggle-pause`, `preset local|wallhaven|mixed`, `cycle-preset`, `keep`, `favorite`, `never`, `open-source`, `apply <path|wallhaven:id> [output]`, `convert <file>` (quote paths with spaces; unquoted ones are joined back, but runs of spaces collapse), `rescan`, `clear-cache`, `save-cached`, `selftest`, `restore` (show Noctalia's wallpaper on every monitor and stop awww).

Example keybinds: Super+W `open`, Super+Shift+W `open grid wallhaven`, Super+Alt+N `next`, Super+Alt+P `prev`, Super+Alt+K `keep`, Super+Alt+Space `toggle-pause`, Super+Alt+M `cycle-preset`. Calling `open` again closes the layout, which is also how to close the deck, strip and gallery from the keyboard.

When you disable the plugin, awww keeps drawing until Noctalia restarts. Run `restore` first for a clean hand-back.

## Notes

What this plugin does on your system:

- Network: only `wallhaven.cc` (API), `w.wallhaven.cc` (images) and `th.wallhaven.cc` (thumbnails). The API key is sent only in the `X-API-Key` header. Noctalia 5.6.0 shows the key in plain text on the settings page (the `secret` flag only keeps it out of exported configs), so mind screen sharing while that page is open. The plugin never writes it to its own state, cache or logs.
- Writes: its data folder (state and library index), the cache folder (default `~/.cache/wallpaper-station`), the save folder when you keep or download, and the converter output folder.
- Runs: `sh` (bundled scan script, process wrapper), `awww-daemon` and `awww` in their own `wallpaper-station` namespace, `ffmpeg`/`ffprobe`, `find`, `cp`, `chmod`, `kill` (to cancel conversions), `hyprctl`, `python3` (bundled crop helper) and `xdg-open`.

Credits: Wallhaven API handling and the crop helper are adapted from the official `noctalia/wallhaven` plugin (MIT). License: MIT.
