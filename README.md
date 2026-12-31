# QuickMP4

QuickMP4 turns MKV, MP4 and other videos into MP4 files that QuickTime Player, the Apple TV app and Finder can play. The video is never re-encoded, so it keeps its quality, including HDR10, HDR10+, HLG and Dolby Vision profiles 5 and 8.

- **Video** is copied.
- **Audio** is copied when macOS can play it. DTS, TrueHD and other formats it can't play are converted to FLAC.
- **Text subtitles** such as SRT and ASS become MP4 text.
- **Picture subtitles** from Blu-rays (PGS) and DVDs (VobSub) are read as text, on your Mac.
- **Subtitle names** say Commentary, SDH or Forced. QuickMP4 uses the track's title and flags first, and compares the text of the tracks when they don't say.
- **Forced subtitles** that the source marks as forced show even when subtitles are off.
- **Chapters, languages and track names** are kept.

Most MKVs convert instantly: QuickMP4 clones the file and adds an MP4 index that points at the video already in it. When that isn't possible, FFmpeg does the work.

## Install

You need a Mac with Apple silicon, macOS 27 or later, and [Homebrew](https://brew.sh).

```sh
brew install dg02002/tap/quickmp4
```

Use the full name. Homebrew can refuse the short name `quickmp4` until you trust it:

```sh
brew trust --formula dg02002/tap/quickmp4
```

Check that everything is ready with `quickmp4 --doctor`.

## Use

```sh
quickmp4 Movie.mkv                  # saves Movie.mp4
quickmp4 Movie.mp4                  # saves Movie.quicktime.mp4
quickmp4 "Season 1"                 # saves a new folder, Season 1.quickmp4
quickmp4 Movie.mkv -o ~/Movies/     # saves into another folder
quickmp4 --dry-run Movie.mkv        # shows what would happen, writes nothing
```

The original files are never changed.

| Option | What it does |
| --- | --- |
| `-o`, `--output <path>` | Save as this `.mp4` file, or into this `folder/` |
| `-n`, `--dry-run` | Show what would happen, and write nothing |
| `--overwrite` | Replace files that already exist. Without it they are skipped |
| `--allow-damaged` | Save what can be saved from a damaged file |
| `--skip-picture-subtitles` | Don't read picture subtitles, which take the most time |
| `-v`, `--verbose` | Show every track |

The exit code is 0 when everything was saved or skipped, 1 when something failed, 2 for wrong usage and 130 when canceled.

## Finder

```sh
quickmp4 --install-finder
```

Then right-click videos or folders in Finder and choose **Quick Actions › QuickMP4**. Progress appears in the menu bar. Files you add later join the same queue.

Remove the action, its settings and its logs **before** uninstalling QuickMP4:

```sh
quickmp4 --uninstall-finder
brew uninstall quickmp4
```

<details>
<summary>Do it by hand</summary>

**Add it**

1. Open Automator and create a new **Quick Action**.
2. Set "Workflow receives current" to **files or folders** in **Finder**.
3. Add **Run Shell Script**. Set "Shell" to `/bin/zsh` and "Pass input" to **as arguments**.
4. Replace the script with this, and save it as `QuickMP4`:

   ```sh
   /opt/homebrew/bin/quickmp4 --finder "$@" </dev/null >/dev/null 2>&1 &!
   ```

**Remove it**

1. Finish or cancel the queue, and choose **Close** in the menu bar.
2. Move these to the Trash:
   - `~/Library/Services/QuickMP4.workflow`
   - `~/Library/Application Support/QuickMP4`
   - `~/Library/Logs/QuickMP4`

</details>

## Good to know

- **VP9, most Xvid and DivX files, and VC-1 are refused**, because macOS can't play them in an MP4. AV1 needs an M3 chip or later. See [what QuickTime Player can play](docs/quicktime-player-compatibility.md).
- **Some interlaced H.264 TV recordings are refused**, because macOS can't decode them.
- **Dolby Vision profile 7** is changed to profile 8.1, because macOS can't play profile 7. The picture isn't re-encoded, but the second video layer is removed, so any extra detail in it is lost. If the Dolby Vision data is damaged, or the second layer is a separate track, the video is saved as HDR10.
- **Damaged AC-3 sound in recordings is patched.** The last good piece, about 0.03 seconds, is played again, because macOS can stop at a damaged one.
- **Subtitle colors, fonts and positions are lost.** Italics are kept.
- **Picture subtitles can contain small mistakes.** A lone `I` can be missed, and `I` and `l` look the same in some fonts. Languages the Mac can't read, such as Greek and Slovak, are left out, and QuickMP4 says so.
- **A DVD can list each subtitle twice.** It stores one copy for wide and one for narrow screens, and both become the same text.
- **Cover art** is left out.
- **An instant MP4 keeps every byte of the source**, including the fonts and tracks that were left out. The two files share disk space while both exist. If you delete the source, the MP4 takes about as much space as the source did.
- **Files are made for playing on a Mac**, not for streaming.
- Logs are in `~/Library/Logs/QuickMP4`.

## License

[MIT](LICENSE)
