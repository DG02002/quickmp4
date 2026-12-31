# Command line reference

```sh
quickmp4 <files or folders>… [options]
```

## Names

| Command | Saves |
| --- | --- |
| `quickmp4 Movie.mkv` | `Movie.mp4` |
| `quickmp4 Movie.mp4` | `Movie.quicktime.mp4` |
| `quickmp4 "Season 1"` | A new folder, `Season 1.quickmp4` |
| `quickmp4 Movie.mkv -o ~/Movies/` | Into another folder. End it with `/` |
| `quickmp4 Movie.mkv -o Film.mp4` | With another name |

The original files are never changed.

## Options

| Option | What it does |
| --- | --- |
| `-o`, `--output <path>` | Save as this `.mp4` file, or into this `folder/` |
| `-n`, `--dry-run` | Show what would happen, and write nothing |
| `--overwrite` | Replace files that already exist. Without it they are skipped |
| `--allow-damaged` | Save what can be saved from a damaged file |
| `--skip-picture-subtitles` | Don't read [picture subtitles](./subtitles.md#picture-subtitle-languages), which take the most time |
| `-v`, `--verbose` | Show every track, and where the log is |

## Setup

| Option | What it does |
| --- | --- |
| `--install-finder`, `--uninstall-finder` | Add or remove the [Finder action](./finder.md) |
| `--finder` | Convert in the menu bar instead of the terminal |
| `--doctor` | Check that everything QuickMP4 needs is installed |
| `--completions zsh` | Print completions for zsh |
| `--version`, `-h`, `--help` | Print the version or the help |

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Everything was saved or skipped |
| 1 | Something failed |
| 2 | Wrong usage |
| 130 | Canceled |

Logs are in `~/Library/Logs/QuickMP4`.
