# Video

These repairs change metadata and the index, never the picture.

## Dolby Vision profile 7

[`DolbyVisionConverter`](../../Sources/QuickMP4Core/DolbyVision.swift) rewrites the metadata at the end of each frame in place, so frames only get smaller. When that isn't possible, the file is converted again as HDR10. The [FAQ](../user/faq.md#what-happens-to-dolby-vision) says what is lost.

> [!CAUTION]
> Off-screen macOS renderers ignore profile 8 metadata. Only a real display shows whether it is used.

## Half pictures

Some H.264 files store the two halves of an interlaced picture as two frames. An MP4 frame must hold both. [`FieldJoiner`](../../Sources/QuickMP4Core/FieldJoiner.swift) joins them.

## Video settings

[`JoinedVideo`](../../Sources/QuickMP4Core/JoinedVideo.swift) reads the settings from the frames when the header lacks them or they change partway through.

## Seek points

[`SeekPoints`](../../Sources/QuickMP4Core/SeekPoints.swift) marks where players may start.

- Open keyframes go in `stps`. macOS shows wrong pictures when they are in `stss`.
- Keyframes that macOS can't start from are left out.
- [`FrameTrimmer`](../../Sources/QuickMP4Core/FrameTrimmer.swift) drops opening frames that can't be decoded.

## Track length

`TrackLength` in [`SoundRepair`](../../Sources/QuickMP4Core/SoundRepair.swift) lengthens a video track whose header ends before its last frame. Without it, macOS hides the end.

## Missing frame times

DVD and TV recordings leave out some frame times, and macOS then drops those frames. `-fflags +genpts` fills them in for MPEG-1, MPEG-2 and MPEG-4. It makes H.264 worse, so H.264 doesn't get it.

## Dolby-only colors

Dolby Vision 5, and 20 with compatibility 0, have no normal HDR colors underneath. They need the `dvh1` tag and their Dolby settings in a `dvcC` box, or the picture turns green and pink. FFmpeg names that box `dvwC` for profile 20, so [`MP4Finalizer`](../../Sources/QuickMP4Core/MP4Finalizer.swift) renames it.

FFmpeg leaves the settings out when it writes profile 20 to an MKV. Nothing in such a file says it is Dolby Vision, so its colors stay wrong.

AVFoundation can't check this for you. Every way of reading frames returned the raw Dolby colors, even for a good file. Watch it in QuickTime Player.

## AV1

Only some chips decode AV1. The plan asks [Video Toolbox](https://developer.apple.com/documentation/videotoolbox), Apple's framework for the video hardware, with `VTIsHardwareDecodeSupported`. If the answer is no, the file is refused before any work is done.

## 3D

MVC keeps the second eye in extra H.264 units that macOS skips. `hidesSecondEye` in [`Probe`](../../Sources/QuickMP4Core/Probe.swift) finds it through the MKV stereo mode, so a file without that mark plays in 2D without a note.

FFmpeg drops the `vexu` box from MV-HEVC with Dolby Vision profile 20. macOS still reports the copy as 3D.
