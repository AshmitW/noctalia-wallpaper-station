# Wallpaper Station

One place for your wallpapers: browse your folders and Wallhaven, rotate through weighted sources, and play animated GIFs through awww while Noctalia keeps generating your theme colors.

## Plugin

| Field | Value |
| --- | --- |
| ID | `ashmitw/wallpaper-station` |
| Entries | Service: `core`; panel: `grid`; layers: `deck`, `gallery`, `strip`, `identify`; bar widget: `widget`; shortcut: `tile` |

## Features

- Grid panel, coverflow deck, filmstrip and fullscreen gallery, all virtualized for large libraries.
- Local library with thumbnails, favorites, never-show, folder tags, sorting and a color ribbon.
- Wallhaven search with purity, category, toplist, ratio and color filters, saved searches and collections.
- Weighted rotation over folders, saved searches, collections and hand-picked wallpapers, with Local, Wallhaven and Mixed presets. Picks stay on in every preset: Local uses your local picks, Wallhaven your Wallhaven picks, Mixed both.
- Per-monitor wallpapers matched to each monitor's shape, with the theme colors taken from the monitor you choose.
- GIFs play through awww and are pre-scaled per monitor; rotation pauses while a window is fullscreen, and a GIF can freeze on the monitor that shows the fullscreen window while the others keep animating (off by default).
- Video to GIF converter with size and memory estimates, and crop to monitor.
- Status screen with a self-test.

## Requirements

- `find` and `coreutils` for the library scan and cache (required).
- `awww` for GIFs. Without it, everything is drawn by Noctalia and GIFs show their first frame.
- `ffmpeg` and `ffprobe` for thumbnails, picture colors (read in the background for the color ribbon and sort), GIF preparation, the converter and cropping.
- `python3` for the crop tool, and to read picture sizes from file headers (so portrait monitors get portrait pictures from the start; without it sizes come from thumbnails, slowly).
- `hyprctl` for the fullscreen check on Hyprland, and to keep a rotated monitor's shape right.
- `xdg-open` to open Wallhaven pages (otherwise the link is copied).

Fedora: `sudo dnf install awww ffmpeg python3` · Arch: `sudo pacman -S awww ffmpeg python`

## Usage

Click the bar widget (`ashmitw/wallpaper-station:widget`) or toggle the panel:

```sh
noctalia msg panel-toggle ashmitw/wallpaper-station:grid
```

The control center tile pauses rotation on click and cycles presets on right click; with rotation off it reads "Rotation off" and a click opens the Rotation screen. Noctalia shows at most 6 control center shortcuts, so add the tile in place of a default one. Changing any plugin setting makes Noctalia close the open grid panel. In the grid, arrows or `hjkl` move, Enter applies, Shift+Enter applies to the focused monitor, Space previews, `f` favorites, `p` adds to rotation, Ctrl+K keeps, `x` hides ("Never show"; hidden items move to a Hidden tab, where `x` or Show again brings them back), `c` crops, `/` searches and `.` opens the actions (arrows or `jk` and Enter pick one). The crop box starts as the largest monitor-shaped box that fits the image; drag to move it and scroll or use the slider to zoom in.

## Settings

Each setting is described on the plugin's settings page. Rotation sources, weights and presets are edited in the Rotation screen. Folders added there can be removed there (trash button); folders from the Library folders setting are removed in settings (the gear button opens them). Turn on Dry run for a first test: rotation and Apply then only log what they would do.

## IPC

```sh
noctalia msg plugin ashmitw/wallpaper-station:core all <verb> [payload]
```

Verbs: `open [grid|deck|strip|gallery] [tab]`, `close`, `next`, `prev`, `pause`, `resume`, `toggle-pause`, `preset local|wallhaven|mixed`, `cycle-preset`, `keep`, `favorite`, `never` (hides the current wallpaper; the notification offers Show again), `unhide <path|wallhaven:id|all>`, `open-source`, `apply <path|wallhaven:id> [output]`, `convert <file> [start]` (opens the converter on the file, or with `start` converts it right away with the default settings; quote paths with spaces; unquoted ones are joined back, but runs of spaces collapse), `rescan`, `clear-cache [thumbs|wallhaven|gif-scaled|crops-tmp|convert-tmp]`, `save-cached`, `selftest`, `identify` (shows each monitor its name for two seconds), `restore` (show Noctalia's wallpaper on every monitor and stop awww; a wallpaper still in the plugin's cache is first copied to the save folder, so Noctalia does not point at a file the cache may delete).

The deck, strip and gallery open with an empty search field and keep their own search text; in the empty field `.` or `>` and `,` or `<` browse. Commands that take an output accept a connector (`DP-6`) or a monitor name: Left, Right, Middle, Top, Bottom, Monitor 2, or a name from the Monitor names setting (case and spaces ignored, so `monitor2` works), or `focused` for the monitor with keyboard focus. Calling `open` again closes the layout, which is also how to close the deck, strip and gallery from the keyboard. With a tab, `open` closes the layout only when that tab is already showing, and otherwise switches to it, so a key bound to `open grid wallhaven` opens and closes the Wallhaven tab like Noctalia's own Super+Shift+W.

## Keybinds

The grid panel opens attached to the bar, like Noctalia's own panels (switch to Floating under Settings → Plugins → Wallpaper Station → grid). For Hyprland, in `hyprland.lua`:

```lua
local mainMod = "SUPER"
local ipc = "noctalia msg "
local ws = ipc .. "plugin ashmitw/wallpaper-station:core all "

hl.bind(mainMod .. "+W", hl.dsp.exec_cmd(ipc .. "panel-toggle ashmitw/wallpaper-station:grid"))
hl.bind(mainMod .. "+SHIFT+W", hl.dsp.exec_cmd(ws .. "open grid wallhaven"))
hl.bind(mainMod .. "+ALT+N", hl.dsp.exec_cmd(ws .. "next"))
hl.bind(mainMod .. "+ALT+P", hl.dsp.exec_cmd(ws .. "prev"))
hl.bind(mainMod .. "+ALT+K", hl.dsp.exec_cmd(ws .. "keep"))
hl.bind(mainMod .. "+ALT+Space", hl.dsp.exec_cmd(ws .. "toggle-pause"))
hl.bind(mainMod .. "+ALT+M", hl.dsp.exec_cmd(ws .. "cycle-preset"))
```

Escape always closes the whole panel (Noctalia keeps it); `.` closes the action menu and Space the large preview.

When the plugin is switched off while Noctalia keeps it running (a config reload after editing or restoring the settings file), it stops rotating, stops its awww and shows Noctalia's wallpaper again where no other wallpaper tool draws. Otherwise its awww keeps drawing until another wallpaper tool starts or Noctalia exits, so no monitor is left blank. Run `restore` first for a clean hand-back.

## Notes

What this plugin does on your system:

- Network: only `wallhaven.cc` (API), `w.wallhaven.cc` (images) and `th.wallhaven.cc` (thumbnails). The API key is sent only in the `X-API-Key` header. Noctalia 5.6.0 shows the key in plain text on the settings page (the `secret` flag only keeps it out of exported configs), so mind screen sharing while that page is open. The plugin never writes it to its own state, cache or logs.
- Writes: its data folder (state and library index), the cache folder (default `~/.cache/wallpaper-station`), the save folder when you keep or download, and the converter output folder.
- Runs: `sh` (bundled scan and color scripts, process wrapper, and a small watcher that stops the plugin's awww after a disable, using `setsid`, `pgrep` and `pkill`), `awww-daemon` and `awww` in their own `wallpaper-station` namespace, `ffmpeg`/`ffprobe`, `find`, `cp`, `chmod`, `kill` (to cancel conversions), `hyprctl`, `python3` (bundled crop helper and size reader), `xdg-open`, and `noctalia msg config-set wallpaper.automation.enabled false` only when you click "Turn off Noctalia rotation".

Credits: Wallhaven API handling and the crop helper are adapted from the official `noctalia/wallhaven` plugin (MIT). License: MIT.
