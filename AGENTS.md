# QuickMP4

A Swift 6.4 command-line and menu bar tool for macOS 27 on Apple silicon. It makes MP4 files that QuickTime Player can play, without re-encoding video.

## Rules

- No comments in `Sources/` or `Tests/`. Only `Package.swift` has its tools version line.
- No external Swift packages. FFmpeg and ffprobe are the only outside tools.
- Never change an input file, and never replace a file without `--overwrite`.
- Never say a file is fine because it opens. Decode it and check frames and sound.
- Don't push, tag or publish unless asked. A `v1.2.3` tag starts a release.
- Don't publish a speed figure without the file, the method and whether the source was cached.

## Checks

Run these before each commit:

```sh
swift format lint --recursive --strict --parallel Package.swift Sources Tests
if grep -rnE '(^|[^:])//|/\*' Sources Tests; then exit 1; fi
swift test
swift build -c release --arch arm64 -Xswiftc -cross-module-optimization
```

- Command Line Tools are enough. Xcode isn't needed.
- Don't add `-lto=llvm-thin`. The link step fails.
- Don't write the comment check as `! grep`. `bash -e` ignores it.
- The tests need FFmpeg and make their own short videos.

| Variable | Use |
| --- | --- |
| `QUICKMP4_ENGINE=ffmpeg` | Skip the instant engine, to compare both |
| `QUICKMP4_FFMPEG_PATH=<folder>` | Use another FFmpeg |
| `QUICKMP4_PGS="eng=in.sup=out"` | Let the tests read real picture subtitle files |

## How it works

`Planner` picks the output names, `Probe` reads the tracks, and `Remux` decides what happens to each track. Then one of two engines runs:

- **Instant** (`ZeroCopy`, `Matroska`): clones the source with APFS, asks FFmpeg for a short template, and appends a full index that points at the frames already in the file.
- **FFmpeg** (`FFmpeg`): copies everything. It is the fallback for what the instant engine can't do, and the reference it is checked against.

Both engines then repair the new file, in this order:

1. `DolbyVisionConverter` changes Dolby Vision profile 7 to 8.1. It rewrites the metadata at the end of each frame in place, so frames only get smaller. When that isn't possible, the file is converted again as HDR10.
2. `FieldJoiner` joins H.264 half pictures that are stored as two frames. An MP4 frame must hold both.
3. `JoinedVideo` reads the video settings from the frames when the header lacks them or they change.
4. `SeekPoints` marks where players may start. Open keyframes go in `stps`, because macOS shows wrong pictures when they are in `stss`. Keyframes that macOS can't start from are left out. `FrameTrimmer` drops opening frames that can't be decoded.

`TrackLength` then lengthens a video track whose header ends before its last frame. `SoundRepair` fixes copied sound:

- AC-3 and E-AC-3 frames with a wrong checksum are replaced by the last good frame, because one bad frame can stop playback in macOS. The FFmpeg engine checks every frame. The instant engine only checks frames of an unusual size, because the ones that stop macOS are cut short.
- The AC-3 header describes the frame with the most channels, not the first one. Otherwise macOS plays 5.1 as stereo.
- HE-AAC is named in the header. Otherwise macOS plays it at half the sample rate, and version 2 in mono.

`SubtitleKinds` recognises commentary, SDH and forced-only text by comparing the subtitle tracks. Titles and flags always win, and a track that isn't clear stays unnamed. A track recognised as forced-only gets the name but not the forced flag, so it stays in the menu.

`MP4Finalizer` then writes labels, languages and track flags, `Validator` decodes up to five parts of the result, and the file gets its final name last.

Code that isn't obvious:

- `main()` is synchronous, and async work starts with `Task.detached`. A plain `Task` with a blocking wait deadlocks.
- Clean-up runs in `defer` inside `withTaskCancellationShield`, so Ctrl+C can't stop it halfway.
- Vision fails when several processes use it at once. `vision.lock` keeps it to one.
- macOS allows few video decoders at once. `DecoderLimit` keeps it to six.
- Scan the source, never a fresh clone, because a clone doesn't share the file cache.
- Off-screen macOS renderers ignore Dolby Vision profile 8 metadata. Only a real display shows whether it is used.
- DVD and TV recordings leave out some frame times. `-fflags +genpts` fills them for MPEG-1, MPEG-2 and MPEG-4. It makes H.264 worse.
- When an instant result doesn't play, the file is converted again with FFmpeg.
- MKV and MP4 bytes can be damaged. Read them with bounds checks and throw an error.

## Release

1. Change `QuickMP4.version` in `Sources/QuickMP4Core/Version.swift` and commit.
2. Push a tag with the same number, such as `v0.1.0`.
3. Copy the SHA-256 from the release into `Formula/quickmp4.rb` in `DG02002/homebrew-tap`, together with the new `url`.
