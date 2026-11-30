# Wallpaper Station

One place for your wallpapers: browse a local library and Wallhaven, rotate through weighted sources, and play animated GIFs through awww while Noctalia keeps generating theme colors.

## Plugin

| Field | Value |
| --- | --- |
| ID | `ashmitw/wallpaper-station` |
| Entries | Service: `core`; panel: `grid`; layers: `deck`, `gallery`, `strip`; bar widget: `widget`; shortcut: `tile` |

## Requirements

- `find` and `coreutils` (`cp`, `chmod`) for the library scan and cache (required).
- `awww` for GIFs and the awww renderer. Without it everything is drawn by Noctalia.
- `ffmpeg` and `ffprobe` for thumbnails, GIF optimization, the video converter and cropping.
- `python3` for the crop tool.
- `hyprctl` for the fullscreen check (Hyprland).
- `xdg-open` to open Wallhaven pages in your browser (otherwise the link is copied).

Fedora: `sudo dnf install awww ffmpeg python3` · Arch: `sudo pacman -S awww ffmpeg python`

## Usage

Open the browser with the bar widget or:

```sh
noctalia msg panel-toggle ashmitw/wallpaper-station:grid
```

Add the bar widget as `ashmitw/wallpaper-station:widget` and the control center tile under Settings → Control Center.

## Settings

Every setting is described on the plugin's settings page. Rotation sources, weights and presets live in the Rotation screen.

## IPC

```sh
noctalia msg plugin ashmitw/wallpaper-station:core all <verb> [payload]
```

## Notes

Network: only `wallhaven.cc`, `w.wallhaven.cc` and `th.wallhaven.cc`.
