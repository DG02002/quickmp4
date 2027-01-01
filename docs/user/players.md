# Real playback on a Mac

This is the proof behind [Why it exists](../../README.md#why-it-exists): what macOS allows, what it doesn't, and what each player does with it.

It was checked in January 2027 on macOS 27.3 and an M4 MacBook Air. Where the source code is public, we read the part that shows the picture. What an app says about itself doesn't count as proof.

## The words

| Word | Meaning | What you lose |
| --- | --- | --- |
| **Remux** | Move the same video and sound into another [container](https://en.wikipedia.org/wiki/Container_format), such as MKV to MP4 | Nothing |
| **Re-encode**, or [transcode](https://en.wikipedia.org/wiki/Transcoding) | Decode it, then compress it again | Depends on the format you encode to |
| [**Lossless**](https://en.wikipedia.org/wiki/Lossless_compression) | Decoding gives back exactly what went in: [TrueHD](https://en.wikipedia.org/wiki/Dolby_TrueHD), [FLAC](https://en.wikipedia.org/wiki/FLAC), [ALAC](https://en.wikipedia.org/wiki/Apple_Lossless_Audio_Codec) | Nothing |
| [**Lossy**](https://en.wikipedia.org/wiki/Lossy_compression) | Decoding gives back something close: H.264 and HEVC as films use them, [AC-3](https://en.wikipedia.org/wiki/Dolby_Digital) (Dolby Digital), [E-AC-3](https://en.wikipedia.org/wiki/Dolby_Digital_Plus) (Dolby Digital Plus), AAC | A little, [each time you encode](https://en.wikipedia.org/wiki/Generation_loss) |

QuickMP4 remuxes the video, and every sound format that macOS can play in an MP4. It encodes other sound to FLAC, which is lossless. One exception: macOS can't play Dolby Vision 7, so it [becomes 8.1](./faq.md#what-happens-to-dolby-vision). That isn't re-encoding either, but the second video layer is removed.

## What HDR means

[HDR](https://en.wikipedia.org/wiki/High-dynamic-range_television) is the name of a family. All four of these are HDR:

| Format | Instructions for fitting the picture to a display |
| --- | --- |
| [HDR10](https://en.wikipedia.org/wiki/HDR10) | One set of brightness values for the whole film. This is the most common kind, so "HDR" alone often means HDR10 |
| [HLG](https://en.wikipedia.org/wiki/Hybrid_log%E2%80%93gamma) | None. It is made for TV broadcasts, and iPhones use it under their Dolby Vision 8.4 |
| [HDR10+](https://en.wikipedia.org/wiki/HDR10%2B) | HDR10, plus data that can change with every scene |
| [Dolby Vision](https://en.wikipedia.org/wiki/Dolby_Vision) | Its own data that can change with every scene. Profile 8.1 has an HDR10 picture underneath and 8.4 has an HLG one. Profile 5 has neither, so a player that ignores its data shows green and pink |

On a camera, "HDR" usually means something else: [combining several exposures](https://en.wikipedia.org/wiki/Multi-exposure_HDR_capture) into one picture. That doesn't need an HDR display.

## There is no magic player

Most Mac players are built from the same parts:

- **Apple's frameworks:** [AVKit and AVFoundation](https://developer.apple.com/documentation/avfoundation) play a file from start to finish. [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) only decodes video. QuickTime Player and the Apple TV app use AVKit and AVFoundation.
- **FFmpeg:** opens and decodes almost anything. mpv is built on it, and IINA, Plex and Jellyfin are built on mpv. VLC and Kodi use FFmpeg too.

Whatever an app uses, macOS shows the picture. An app can't go around it, so the question is how much it tells macOS.

**Decoding isn't the difference.** We took four HDR10+ and Dolby Vision files, and decoded 240 frames of each with FFmpeg's own decoder and with Apple's hardware. Every pixel was identical. What matters is what happens next.

## Two ways to show HDR

HDR10+ and Dolby Vision carry instructions that change with the scene. The brightness scale behind most HDR [goes up to 10,000 nits](https://en.wikipedia.org/wiki/Perceptual_quantizer), and no Mac display gets close, so someone has to fit the picture to it. That is [tone mapping](https://en.wikipedia.org/wiki/Tone_mapping), and macOS does it too. What matters is who does it, and with which instructions.

| | The app hands the video to macOS | The app draws the picture itself |
| --- | --- | --- |
| What macOS can be told | [HDR10+ data for every frame](https://developer.apple.com/documentation/coremedia/kcmsampleattachmentkey_hdr10plusperframedata), or Dolby Vision | [Plain HDR10 or HLG](https://developer.apple.com/documentation/quartzcore/caedrmetadata). There is no way to add HDR10+ or Dolby Vision |
| Who follows the instructions | macOS | The app, if it can. Otherwise nobody |
| Who does it this way | QuickTime Player and the Apple TV app | IINA, mpv, VLC 3, Plex, Jellyfin and Kodi |

An app's own tone mapping can look good, and the colors can be right. It is still the app's version, not the HDR10+ or Dolby Vision of macOS.

**Test.** We remuxed an HDR10+, a Dolby Vision 5 and a Dolby Vision 8.1 file with QuickMP4, and decoded about 6 seconds of each with AVFoundation. macOS kept the HDR10+ or Dolby Vision data on every frame.

## What is possible on a Mac

| | Possible? |
| --- | --- |
| HDR10+ and Dolby Vision, shown by macOS | **Yes**, if the app hands over the video with its data. Apple [lists both](https://www.apple.com/macbook-air/specs/). An app can even do this with an MKV, through [`AVSampleBufferDisplayLayer`](https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer). In the public code we read, we found no released player that does |
| HDR10+ and Dolby Vision, shown by macOS, in an app that draws its own picture | **No** |
| Dolby Vision sent to an external HDR10 display | **No.** macOS [turns it into HDR10](https://support.apple.com/102205) |
| More brightness than the display has | **No.** A MacBook Air [reaches 500 nits](https://www.apple.com/macbook-air/specs/), and a MacBook Pro [1,600 at its peak](https://www.apple.com/macbook-pro/specs/) |
| Atmos in Dolby Digital Plus (E-AC-3 with JOC) | **Yes**, with Apple's decoder. **No** with FFmpeg |
| Atmos in TrueHD, decoded on the Mac | **No** with Apple's frameworks or FFmpeg. Neither can decode the objects |
| Atmos in TrueHD, sent to a receiver over HDMI | **Not officially.** Apple [lists](https://support.apple.com/guide/mac-help/mchle3a1461c/mac) Dolby Digital, Dolby Digital Plus and its Atmos. Testers got TrueHD through with [a change to mpv](https://github.com/mpv-player/mpv/pull/18801) that isn't released |

## Player by player

| Player | What it does on a Mac |
| --- | --- |
| IINA 1.5 | Built on mpv. It [draws into its own layer, with its own tone mapping settings](https://github.com/iina/iina/blob/develop/iina/VideoView.swift). [Dolby Vision 5 has the wrong colors](https://github.com/iina/iina/issues/3573), and a user reports HDR that is [much too bright next to Apple's own apps](https://github.com/iina/iina/issues/6714). Its developers keep [a list of open HDR problems](https://github.com/iina/iina/issues/6164) |
| mpv | The newest versions fix the colors of Dolby Vision 5, but [only that part of Dolby Vision](https://github.com/mpv-player/mpv/wiki/GPU-Next-vs-GPU). They can follow HDR10+ themselves, but [don't send the full HDR10+ or Dolby Vision data](https://mpv.io/manual/master/#options-target-colorspace-hint-mode) on |
| VLC 3 | [Draws with OpenGL](https://github.com/videolan/vlc/blob/3.0.x/modules/video_output/macosx.m). Its Mac decoder has no Dolby Vision support |
| Jellyfin Desktop 1.12 | Built on mpv. A user traced why it [turns HDR into SDR](https://github.com/jellyfin/jellyfin-desktop/issues/972) on a Mac |
| Plex | Built on mpv. A user's [profile of the app](https://forums.plex.tv/t/943799) shows that it draws through mpv. Users report that [HDR doesn't work in the Mac app](https://forums.plex.tv/t/hdr-not-working-on-plex-app-for-macbook-pro/898762), last confirmed in December 2025 |
| Kodi 21 | Its [Mac display code](https://github.com/xbmc/xbmc/tree/Omega/xbmc/windowing/osx) has nothing that turns on HDR |
| Infuse, Movist and other closed apps | Nobody outside can read their code. Infuse said in 2021 that [its player is its own](https://community.firecore.com/t/dolby-vision-on-macos/26064), and Movist [lets you choose](https://apps.apple.com/us/app/movist/id461788075) Apple's or FFmpeg's decoder, but decoding isn't the difference. Some list HDR10+ and Dolby Vision, and we found no independent test that proves it. In a friend's test of the paid Infuse, the HDR10+ video had the right colors, but brightness and contrast never changed |

This can change. VLC's unreleased code now [hands Dolby Vision to macOS](https://github.com/videolan/vlc/commit/96c6fc409cbb845355771fba1aa0027e72fe34fa), and mpv has [a proposal](https://github.com/mpv-player/mpv/pull/18954) to do the same with HDR. If something here is out of date, [open an issue](https://github.com/DG02002/quickmp4/issues).

## Sound

### Lossless sound is a solved problem

We encoded a 24-bit 5.1 WAV to six formats, decoded each one with FFmpeg, and compared the [hash](https://en.wikipedia.org/wiki/Cryptographic_hash_function) of the sound.

| Format | Same hash as the WAV? |
| --- | --- |
| TrueHD, FLAC, ALAC | **Yes.** Every sample is identical |
| AC-3, E-AC-3, AAC | No. They are lossy, so no decoder can bring the original back |

Then we put the TrueHD version in an MKV, ran QuickMP4, and decoded the FLAC in the new MP4 with Apple's decoder. The hash was still the same as the WAV. TrueHD sounds the same in every player that decodes it correctly, and the same after QuickMP4.

### Except for Atmos

[Atmos](https://en.wikipedia.org/wiki/Dolby_Atmos) adds objects, sounds that are placed around and above you. "Atmos" alone doesn't say how the sound is stored. Films usually carry it in one of two ways:

| | Dolby Digital Plus with Atmos | Dolby TrueHD with Atmos |
| --- | --- | --- |
| Other names | E-AC-3 with JOC (Joint Object Coding), DD+ Atmos | TrueHD Atmos |
| The channels | Lossy | Lossless, up to 7.1 |
| Mostly found on | Streaming services. Apple's own [streaming rules](https://developer.apple.com/documentation/http-live-streaming/hls-authoring-specification-for-apple-devices) name this kind | Blu-ray |
| macOS | Decodes the channels and the objects | Can't decode it |
| FFmpeg | Decodes only the channels | Decodes only the channels, without any loss |
| QuickMP4 | Copies it, so the objects stay | Encodes the channels to FLAC without any loss. The objects are lost |

- **In TrueHD,** the objects are in an extra part that [FFmpeg skips](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/mlpdec.c). This is true for every player that decodes TrueHD with FFmpeg, and for QuickMP4, which tells you when it happens. Apple's frameworks [have no TrueHD decoder](https://developer.apple.com/documentation/coreaudiotypes/audio-format-identifiers) at all.
- **In Dolby Digital Plus,** FFmpeg [recognizes them but doesn't decode them](https://ffmpeg.org/pipermail/ffmpeg-trac/2024-September/070964.html). Apple's decoder does, [even for built-in speakers](https://www.apple.com/macbook-air/specs/).

**Test.** We ran QuickMP4 on a film with a Dolby Digital Plus Atmos track, and played the new file with Apple's AVPlayer. The track came out as 12 channels (7.1.4), with sound in all four height channels. FFmpeg gives 6 channels for the same track.

### Lossy Dolby sound

Two decoders can play the same lossy file slightly differently.

- FFmpeg's Dolby Digital Plus decoder [lists what it ignores](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/eac3dec.c), including data that reduces sound artifacts.
- We encoded one minute of 5.1 sound as AC-3 and E-AC-3. Apple's decoder came 0.1 to 0.7 dB closer to the original than FFmpeg's, on all five channels that had sound. That is probably too small to hear.

## Making an MP4 with other tools

An encoder makes a file and a player shows it, so they fail in different ways. Many of these tools use FFmpeg underneath.

- **Re-encoding the video** is lossy in almost every tool, and much slower than a remux.
- **Remuxing with FFmpeg** keeps the video, but by default it gives HEVC the `hev1` label, which Apple's players refuse. We remuxed an HDR10+, a Dolby Vision 5 and a Dolby Vision 8.1 file this way, and macOS refused all three.
- **Encoding to Dolby Digital** is lossy. FFmpeg's encoder also [leaves out dynamic range control](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/ac3enc.c), the data that a TV or receiver can use to even out quiet and loud scenes.

## The rest of the Mac

- **AirPlay.** QuickTime Player can [send the video to a TV](https://support.apple.com/guide/quicktime-player/qtp6cee0761b/mac). IINA's developers say that is [unlikely](https://github.com/iina/iina/issues/63).
- **Battery.** Users measured [more CPU use in IINA](https://github.com/iina/iina/issues/2459) than in QuickTime Player, in one case more than four times as much. The measurements are from 2019 to 2021, and the issue is still open.
