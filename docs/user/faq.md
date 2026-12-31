# FAQ and known limits

## Why was my file refused?

macOS can't play its video in an MP4, and QuickMP4 never re-encodes. The usual reasons are VP9, VC-1, most Xvid and DivX files, some interlaced H.264 TV recordings, and AV1 on a Mac older than M3. See [every codec](./playback.md#video-codecs).

## How does QuickMP4 know that the file plays?

Before it saves, it decodes parts of the new file with AVFoundation, the Apple framework that QuickTime Player and the Apple TV app are built on. It [checks samples](../internals/01_architecture.md#the-check), not every frame. If most of them don't play, nothing is saved. If only a few don't, the summary says so.

## What happens to Dolby Vision?

| Profile | Result |
| --- | --- |
| 5, 8.1, 8.4, 10 and 20 | Kept |
| 7 | Changed to 8.1, because macOS can't play 7. The picture isn't re-encoded, but the second video layer is removed, and any extra detail in it is lost |
| 7, when its Dolby Vision data is damaged or the second layer is a separate track | Saved as HDR10 |

## Does 3D work?

- **MV-HEVC,** the kind Apple uses, stays 3D.
- **MVC,** the kind on 3D Blu-rays, plays in 2D. macOS shows only one eye. QuickMP4 tells you when this happens.

## What happens to damaged sound?

macOS can stop at a damaged piece of AC-3 sound. QuickMP4 plays the last good piece again, about 0.03 seconds.

## Why is the instant MP4 as large as the source?

It keeps every byte of the source, including fonts and tracks that were left out. The two files [share disk space](../internals/01_architecture.md#two-engines) while both exist. If you delete the source, the MP4 takes about as much space as the source did.

## Can I stream these files?

They are made for playing on a Mac. An instant MP4 has its index at the end, which is slow to start over a network.

## Is anything left out without a message?

Hidden data tracks in an MP4, such as the depth of 3D subtitles. Every other track that is left out is named in the summary.
