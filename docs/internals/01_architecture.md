# Architecture

1. Read the tracks and plan each one.
2. Use the instant engine if it can do the job. Otherwise use FFmpeg.
3. [Repair](#order-of-the-repairs) the new file.
4. [Check](#the-check) that it plays. If an instant file doesn't play, start again with FFmpeg. If an FFmpeg file doesn't play, say why and save nothing.
5. Give it the final name.

[`Remux`](../../Sources/QuickMP4Core/Remux.swift) holds the plan and this flow, and [`Probe`](../../Sources/QuickMP4Core/Probe.swift) reads the tracks.

## Two engines

**FFmpeg** ([`FFmpeg`](../../Sources/QuickMP4Core/FFmpeg.swift)) copies everything. It can do every job, and it is the reference that instant results are compared with.

**Instant** ([`ZeroCopy`](../../Sources/QuickMP4Core/ZeroCopy.swift)) never copies the video. It clones the source with APFS, writes an MP4 header over the first bytes, and adds an index at the end that points at the frames already in the file. FFmpeg makes a short template for that index.

```mermaid
flowchart LR
    subgraph mkv [Movie.mkv]
        header[MKV header]
        frames[Frames, fonts and the rest]
    end
    subgraph mp4 [Movie.mp4]
        start[Small MP4 header]
        shared[The same bytes, shared on disk]
        index[Index and subtitle text]
    end
    header -. replaced by .-> start
    frames == cloned ==> shared
    shared ~~~ index
    index -- points at each frame --> shared
```

## Order of the repairs

Both engines repair the new file in this order. Each step relies on the one before it.

1. [Dolby Vision](02_video.md#dolby-vision-profile-7)
2. [Half pictures](02_video.md#half-pictures)
3. [Video settings](02_video.md#video-settings)
4. [Seek points](02_video.md#seek-points)
5. [Track length](02_video.md#track-length)
6. [Sound](03_sound.md)
7. Names, languages and track flags, in [`MP4Finalizer`](../../Sources/QuickMP4Core/MP4Finalizer.swift)

## The check

[`Validator`](../../Sources/QuickMP4Core/Validator.swift) decodes the new file with [AVFoundation](https://developer.apple.com/documentation/avfoundation/avassetreader), Apple's media framework. QuickTime Player and the Apple TV app are built on it too, so it is the closest test to a real player.

It decodes up to 12 frames at each of up to five places, and the start of every audio track. Decoding everything would take away the speed, so damage between those places isn't found. The file is refused when fewer than half of the places play.

## Menu bar

[`MenuBar`](../../Sources/QuickMP4Core/MenuBar.swift) uses AppKit, Apple's framework for Mac apps. Only one copy runs. Later ones send it their files through [`QueueSocket`](../../Sources/QuickMP4Core/QueueSocket.swift) and quit.

## Traps

- `main()` is synchronous, and async work starts with `Task.detached`. A plain `Task` with a blocking wait deadlocks.
- Clean-up runs in `defer` inside `withTaskCancellationShield`, so Ctrl+C can't stop it halfway.
- Vision fails when several processes use it at once. `vision.lock` keeps it to one.
- macOS allows few video decoders at once. `DecoderLimit` keeps it to six.
- Scan the source, never a fresh clone. A clone doesn't share the file cache.
