# Sound

`CodecRules` decides what is copied and what becomes FLAC. FFmpeg makes the FLAC, and AVFoundation is only used [to check the result](01_architecture.md#the-check). [`SoundRepair`](../../Sources/QuickMP4Core/SoundRepair.swift) then fixes what copied sound gets wrong in macOS.

## Damaged AC-3 and E-AC-3

One bad frame can stop playback. A frame with a wrong checksum is replaced by the last good one.

- The FFmpeg engine checks every frame.
- The instant engine only checks frames of an unusual size. The ones that stop macOS are cut short, and reading every frame would cost the speed.

## Headers

- The AC-3 header describes the frame with the most channels, not the first one. Otherwise macOS plays 5.1 as stereo.
- HE-AAC is named in the header. Otherwise macOS plays it at half the sample rate, and version 2 in mono.
