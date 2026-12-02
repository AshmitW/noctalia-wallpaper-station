# Wallpaper Station

A wallpaper manager plugin for the [Noctalia](https://github.com/noctalia-dev/noctalia) shell: local library, Wallhaven browsing, rotation and animated GIFs.

## Install

```sh
noctalia msg plugins source add ashmitw git https://github.com/AshmitW/noctalia-wallpaper-station
noctalia msg plugins enable ashmitw/wallpaper-station
```

If your Noctalia has no `plugins source add` command, add the source to `~/.local/state/noctalia/settings.toml` instead and restart Noctalia:

```toml
[[plugins.source]]
kind = "git"
location = "https://github.com/AshmitW/noctalia-wallpaper-station"
name = "ashmitw"
```

See the [plugin README](wallpaper-station/README.md) for features and requirements.

## License

MIT, see [LICENSE](LICENSE).
