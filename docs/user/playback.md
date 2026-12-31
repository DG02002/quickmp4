# What Apple's players can play

This page covers QuickTime Player and the Apple TV app on a Mac. Both are built on AVFoundation, Apple's media framework, so the codec tables count for both.

[Containers](#container-formats) · [Video](#video-codecs) · [Audio](#audio-codecs) · [Subtitles](#subtitles) · [References](#references)

> [!TIP]
> Check the container and the codecs inside it. QuickMP4 changes the container and keeps the video codec. Sound marked **No** becomes FLAC.

**Tested** means AVFoundation decoded a real file, with macOS 27.3.1 on an M4 Mac. We haven't tried every row in each app. Other rows come from the references below.

## Container formats

These are for QuickTime Player. For videos, the Apple TV app opens only MP4 and MOV.

| Container | Compatibility |
| :--- | :--- |
| MP4 (`.mp4`, `.m4v`, `.m4a`, `.m4b`, `.m4r`) | **Yes** |
| QuickTime movie (`.mov`, `.qt`) | **Yes** |
| 3GPP and 3GPP2 (`.3gp`, `.3g2`) | **Yes** |
| Audio Interchange File Format (`.aif`, `.aiff`, `.aifc`) | **Yes** |
| Waveform Audio File Format (`.wav`, `.wave`) | **Yes** |
| Apple Core Audio Format (`.caf`) | **Yes** |
| Standalone FLAC (`.flac`) | **Yes** (macOS High Sierra 10.13 or later) |
| HTTP Live Streaming (`.m3u8`) | **Yes** |
| Material Exchange Format (`.mxf`) | **Yes**[^pro] |
| Matroska (`.mkv`, `.mka`, `.mks`) | No |
| WebM (`.webm`) | No |
| MPEG Transport Stream (`.ts`, `.m2ts`, `.mts`) | No |
| MPEG Program Stream and VOB (`.mpg`, `.mpeg`, `.vob`, `.evo`) | No |
| AVI (`.avi`) | No |
| Windows Media and ASF (`.wmv`, `.asf`, `.wma`) | No |
| Flash Video (`.flv`, `.f4v`) | No |
| Ogg (`.ogg`, `.ogv`, `.oga`, `.ogx`, `.opus`) | No |
| RealMedia (`.rm`, `.rmvb`, `.ra`) | No |
| DivX Media Format (`.divx`) | No |
| Musepack (`.mpc`) | No |
| WavPack (`.wv`) | No |
| True Audio (`.tta`) | No |
| Shorten (`.shn`) | No |
| DVD-Video (`VIDEO_TS`) | No (requires DVD Player in macOS) |
| Blu-ray Disc (`BDMV`) | No |

## Video codecs

> [!NOTE]
> **macOS can decode VP9, but Apple's players don't use it.** Each app must first turn the decoder on with `VTRegisterSupplementalVideoDecoderIfAvailable`, from Apple's Video Toolbox framework. In our test, every 8-bit and 10-bit frame decoded after that call, and none without it. We found no such call in QuickTime Player or the Apple TV app, so QuickMP4 refuses VP9.

| Codec | Compatibility |
| :--- | :--- |
| H.264 (AVC) SDR | **Yes**. Tested in 8-bit, 10-bit, 4:2:2, 4:4:4 and interlaced |
| H.264 Dolby Vision Profile 9 | **Yes** |
| HEVC (H.265) SDR | **Yes**, with the `hvc1` tag. Tested in 8, 10 and 12-bit, 4:2:2 and 4:4:4. The `hev1` tag doesn't play |
| HEVC HDR10 | **Yes**. Tested |
| HEVC HLG | **Yes** |
| HEVC HDR10+ | **Yes**. Tested |
| HEVC Dolby Vision Profile 5 | **Yes**, with the `dvh1` tag. Tested |
| HEVC Dolby Vision Profile 7 | No. QuickMP4 [changes it](./faq.md#what-happens-to-dolby-vision) |
| HEVC Dolby Vision Profile 8.1 | **Yes**. Tested |
| HEVC Dolby Vision Profile 8.4 | **Yes**. Tested |
| HEVC 3D (MV-HEVC), Dolby Vision Profile 20 | Opens and decodes with the `dvh1` tag. Colors not confirmed yet |
| H.264 3D (MVC) | **Yes**, in 2D only. Tested |
| AV1 SDR | **Yes**[^m3]. Tested in 8 and 10-bit |
| AV1 HDR10 and HDR10+ | **Yes**[^m3]. Tested |
| AV1 HLG | **Yes**[^m3] |
| AV1 Dolby Vision Profile 10 | **Yes**[^m3]. Tested with profile 10.1 |
| Apple ProRes (422, 422 HQ, 422 LT, 422 Proxy, 4444, 4444 XQ, RAW) | **Yes**[^mov] |
| Apple Animation (RLE) | **Yes** |
| Apple Intermediate Codec (AIC) | **Yes** |
| Motion JPEG (M-JPEG) | **Yes**. Tested |
| Motion JPEG 2000 | **Yes**[^mov] |
| DV, DVCPRO, DVCAM, and DVCPRO HD | **Yes** |
| HDV | **Yes**[^mov] |
| Uncompressed video (YUV and RGB) | **Yes**[^mov] |
| Avid DNxHD and DNxHR | **Yes**[^pro] |
| AVC-Intra (50, 100, 200) | **Yes**[^pro] |
| XAVC and XF-AVC | **Yes**[^pro] |
| XDCAM, XDCAM HD, and XDCAM EX | **Yes**[^pro] |
| H.263 | **Yes** (3GP and MOV containers only) |
| H.261 | No |
| VC-1 | No |
| VP8 | No. Tested |
| VP9 | No. Tested. See the note above |
| VVC (H.266) | No |
| EVC (MPEG-5 Part 1) | No |
| LCEVC (MPEG-5 Part 2) | No |
| FFV1 | No. Tested |
| Dirac (VC-2) | No |
| Theora | No |
| Daala | No |
| Snow | No |
| MPEG-1 Video | **Yes** in MP4. Tested |
| MPEG-2 Video | **Yes** in MP4. Tested, including 4:2:2 |
| MPEG-4 Part 2, Simple Profile | **Yes** in MP4. Tested |
| MPEG-4 Part 2 with B-frames or quarter-pixel motion (most DivX and Xvid) | No. Tested. The file opens with sound but no picture |
| RealVideo (RV10, RV20, RV30, RV40) | No |
| Windows Media Video (WMV1, WMV2, WMV3) | No |
| Cinepak | No |
| Sorenson Video (SVQ1, SVQ3) | No |
| Indeo (Indeo 3, 4, 5) | No |
| Bink Video and Smacker | No |

## Audio codecs

| Codec | Compatibility |
| :--- | :--- |
| AAC (AAC-LC, HE-AAC v1 and v2) | **Yes**. Tested |
| AAC (AAC-LD, AAC-ELD, xHE-AAC) | **Yes** |
| Apple Lossless (ALAC) | **Yes**. Tested |
| Dolby Digital (AC-3) | **Yes**. Tested |
| Dolby Digital Plus (E-AC-3) | **Yes**. Tested |
| Dolby Digital Plus with Atmos (E-AC-3 JOC) | **Yes**. Tested |
| MP3 (MPEG Audio Layer 3) | **Yes**. Tested. In MP4 it needs the `.mp3` label, which FFmpeg doesn't write |
| Linear PCM (16-bit or 24-bit signed, 32-bit floating-point) | **Yes**. Little-endian also tested in MP4. Big-endian PCM in MP4 plays as noise or silence |
| G.711 (µ-law and A-law) | **Yes** (WAV, AIFF, and MOV containers only) |
| IMA 4:1 ADPCM | **Yes** (WAV, AIFF, and MOV containers only) |
| AMR-NB and AMR-WB | **Yes** (3GP container only) |
| FLAC | **Yes**, up to 8 channels. Tested up to 192 kHz |
| Opus | **Yes** in MP4, up to 8 channels. Tested |
| Vorbis | No. Tested |
| Speex | No |
| DTS, DTS-HD and DTS:X | No. DTS and DTS-HD Master Audio tested |
| Dolby TrueHD and MLP | No. TrueHD tested |
| Dolby AC-4 | No |
| MPEG Audio Layer 1 (MP1) | No |
| MPEG Audio Layer 2 (MP2) | **Yes** in MP4. Tested. It needs the `.mp2` label, which FFmpeg doesn't write |
| MPEG-4 ALS and SLS | No |
| Monkey's Audio (APE) | No |
| WavPack | No |
| True Audio (TTA) | No |
| Musepack (MPC) | No |
| Shorten (SHN) | No |
| ATRAC (ATRAC1, ATRAC3, ATRAC3plus, ATRAC Advanced Lossless) | No |
| TwinVQ (VQF) | No |
| RealAudio (Cook, Sipro, ATRAC3) | No |
| Windows Media Audio (WMA Standard, WMA Pro, WMA Lossless) | No |

## Subtitles

| Format | Compatibility |
| :--- | :--- |
| QuickTime timed text (`tx3g`) | **Yes** |
| Closed captions (CEA-608 and CEA-708) | **Yes** |
| SubRip, SubStation Alpha, WebVTT, TTML, SAMI, MicroDVD, SubViewer, Ogg Kate | No |
| Pictures: PGS, VobSub, DVB, XSUB | No |

QuickMP4 turns [most of these into timed text](./subtitles.md#formats).

## References

- [Apple Support: QuickTime Player supported media formats](https://support.apple.com/guide/quicktime-player/open-and-play-a-file-qtp6cee0761b/mac)
- [Apple Support: About Apple Pro Video Formats](https://support.apple.com/106396)
- [Apple Developer: High Dynamic Range Metadata for Apple Devices](https://developer.apple.com/av-foundation/High-Dynamic-Range-Metadata-for-Apple-Devices.pdf)
- [Apple Developer: Incorporating HDR video with Dolby Vision into your apps](https://developer.apple.com/av-foundation/Incorporating-HDR-video-with-Dolby-Vision-into-your-apps.pdf)
- [Wikipedia: Comparison of audio coding formats](https://en.wikipedia.org/wiki/Comparison_of_audio_coding_formats)
- [Wikipedia: Comparison of audio player software](https://en.wikipedia.org/wiki/Comparison_of_audio_player_software)
- [Wikipedia: Comparison of video codecs](https://en.wikipedia.org/wiki/Comparison_of_video_codecs)
- [Wikipedia: Comparison of video container formats](https://en.wikipedia.org/wiki/Comparison_of_video_container_formats)
- [Wikipedia: Comparison of video player software](https://en.wikipedia.org/wiki/Comparison_of_video_player_software)
- [Wikipedia: List of codecs](https://en.wikipedia.org/wiki/List_of_codecs)
- [Wikipedia: List of open-source codecs](https://en.wikipedia.org/wiki/List_of_open-source_codecs)
- [MP4 Registration Authority](https://mp4ra.org/)

[^m3]: Needs a Mac with an M3 chip or later.
[^mov]: Only in a MOV file.
[^pro]: Needs Apple Pro Video Formats, a free download from Apple.
