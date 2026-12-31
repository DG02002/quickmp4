# Architecture

[`Planner`](../../Sources/QuickMP4Core/Planner.swift) picks the output names, [`Probe`](../../Sources/QuickMP4Core/Probe.swift) reads the tracks, and [`Remux`](../../Sources/QuickMP4Core/Remux.swift) decides what happens to each track. Then one of two engines runs.

## Two engines

- **Instant** ([`ZeroCopy`](../../Sources/QuickMP4Core/ZeroCopy.swift), [`Matroska`](../../Sources/QuickMP4Core/Matroska.swift)): clones the source with APFS, asks FFmpeg for a short template, and appends a full index that points at the frames already in the file.
- **FFmpeg** ([`FFmpeg`](../../Sources/QuickMP4Core/FFmpeg.swift)): copies everything. It is the fallback for what the instant engine can't do, and the reference it is checked against.

When an instant result doesn't play, the file is converted again with FFmpeg.

## Order of the repairs

Both engines repair the new file in the same order. Each step relies on the one before it.

1. [Dolby Vision](02_video.md#dolby-vision-profile-7)
2. [Half pictures](02_video.md#half-pictures)
3. [Video settings](02_video.md#video-settings)
4. [Seek points](02_video.md#seek-points)
5. [Track length](02_video.md#track-length)
6. [Sound](03_sound.md)
7. Labels, languages and track flags, in [`MP4Finalizer`](../../Sources/QuickMP4Core/MP4Finalizer.swift)

[`Validator`](../../Sources/QuickMP4Core/Validator.swift) then decodes up to five parts of the result. The file gets its final name last.

## Traps

- `main()` is synchronous, and async work starts with `Task.detached`. A plain `Task` with a blocking wait deadlocks.
- Clean-up runs in `defer` inside `withTaskCancellationShield`, so Ctrl+C can't stop it halfway.
- Vision fails when several processes use it at once. `vision.lock` keeps it to one.
- macOS allows few video decoders at once. `DecoderLimit` keeps it to six.
- Scan the source, never a fresh clone. A clone doesn't share the file cache.
- MKV and MP4 bytes can be damaged. Read them with bounds checks and throw an error.
