# Changelog

## 0.4.0

- Self-test from the Status screen or the `selftest` verb: dependencies, cache, state, outputs, compositor events, Noctalia rotation conflict, awww and Wallhaven.
- Faster color and random sorting on large libraries; library index saves are batched.
- Store page README.

## 0.3.0

- Video to GIF converter with start, length, fps, size, crop position, dithering and loop smoothing, live estimates, progress and cancel.
- Watched folder offers new videos for conversion.
- GIFs are prepared per monitor at the exact pixel size before awww plays them, with an awww memory estimate and warning.
- Crop to monitor: drag a monitor-shaped box over the image, save the crop and apply it.

## 0.2.0

- Coverflow deck layer with eased sliding, dimmed backdrop of the selected wallpaper and full screen peek.
- Filmstrip layer docked to the bottom or top edge.
- Fullscreen gallery layer with a virtualized grid, full details preview and color ribbon.
- Layers browse with the focused search field, Tab focus and an arrow-key scrubber; `open` toggles them.

## 0.1.0

- Grid panel with Local, Wallhaven, Favorites, Picks and History tabs, a virtualized grid, preview pane and keyboard map.
- Rotation and Status screens, first-run card, color ribbon, disabled-with-reason hints.
- Bar widget (click opens, right click next, scroll next/prev) and control center tile (pause, cycle presets).
- Weighted rotation over folders, saved Wallhaven searches, collections and picks, with presets, per-monitor scope, queue, history and no-repeat memory.
- Hybrid renderer: Noctalia draws stills, awww draws GIFs in its own namespace; fullscreen pause on Hyprland.
- Wallhaven client with header-only auth, client-side purity and ratio checks, seeds, rate limiting and backoff.
- Cache with LRU pruning, Keep/Download, auto-save and startup cleanup.
- Dry run mode for safe first tests.
