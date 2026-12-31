# Video

The video is copied. These repairs only change metadata and the index, except where noted.

## Dolby Vision profile 7

macOS can't play profile 7. [`DolbyVisionConverter`](../../Sources/QuickMP4Core/DolbyVision.swift) changes it to 8.1 and rewrites the metadata at the end of each frame in place, so frames only get smaller. The second layer is removed. When that isn't possible, the file is converted again as HDR10.

Off-screen macOS renderers ignore profile 8 metadata. Only a real display shows whether it is used.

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

## VP9

macOS has a VP9 decoder, but an app must call `VTRegisterSupplementalVideoDecoderIfAvailable`. Checked on macOS 27.3.1 with an M4:

| | Without the call | With the call |
| --- | --- | --- |
| 8-bit and 10-bit VP9 in MP4 | Not playable, error -11833 | Every frame decodes |

QuickTime Player and the TV app don't contain the call. QuickMP4 refuses VP9, because decoding it in our own process proves nothing about the player.
