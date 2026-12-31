# What QuickTime Player can play

[Containers](#container-formats) · [Video](#video-codecs) · [Audio](#audio-codecs) · [Subtitles](#subtitles) · [References](#references)

> [!TIP]
> Check the container and the codecs inside it. QuickMP4 changes the container and keeps the original video codec.

**Tested** means a file was made and decoded with macOS 27.3.1 on an M4 Mac. Other rows come from the references below.

## Container formats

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
| Material Exchange Format (`.mxf`) | **Yes** (requires Apple Pro Video Formats) |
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

| Codec | Compatibility |
| :--- | :--- |
| H.264 (AVC) SDR | **Yes**. Tested in 8-bit, 10-bit, 4:2:2, 4:4:4 and interlaced |
| H.264 Dolby Vision Profile 9 | **Yes** |
| HEVC (H.265) SDR | **Yes**, with the `hvc1` tag. Tested in 8, 10 and 12-bit, 4:2:2 and 4:4:4. The `hev1` tag doesn't play |
| HEVC HDR10 | **Yes**. Tested |
| HEVC HLG | **Yes** |
| HEVC HDR10+ | **Yes**. Tested |
| HEVC Dolby Vision Profile 5 | **Yes**, with the `dvh1` tag. Tested |
| HEVC Dolby Vision Profile 7 | **Yes**, after it is changed to Profile 8.1 or HDR10. Tested |
| HEVC Dolby Vision Profile 8.1 | **Yes**. Tested |
| HEVC Dolby Vision Profile 8.4 | **Yes**. Tested |
| AV1 SDR | **Yes** (requires a Mac with an M3 chip or later). Tested in 8 and 10-bit |
| AV1 HDR10 | **Yes** (requires a Mac with an M3 chip or later) |
| AV1 HLG | **Yes** (requires a Mac with an M3 chip or later) |
| AV1 Dolby Vision Profile 10 | **Yes** (requires a Mac with an M3 chip or later). Tested with profile 10.1 |
| Apple ProRes (422, 422 HQ, 422 LT, 422 Proxy, 4444, 4444 XQ, RAW) | **Yes** (MOV container only) |
| Apple Animation (RLE) | **Yes** |
| Apple Intermediate Codec (AIC) | **Yes** |
| Motion JPEG (M-JPEG) | **Yes**. Tested |
| Motion JPEG 2000 | **Yes** (MOV container only) |
| DV, DVCPRO, DVCAM, and DVCPRO HD | **Yes** |
| HDV | **Yes** (MOV container only) |
| Uncompressed video (YUV and RGB) | **Yes** (MOV container only) |
| Avid DNxHD and DNxHR | **Yes** (requires Apple Pro Video Formats) |
| AVC-Intra (50, 100, 200) | **Yes** (requires Apple Pro Video Formats) |
| XAVC and XF-AVC | **Yes** (requires Apple Pro Video Formats) |
| XDCAM, XDCAM HD, and XDCAM EX | **Yes** (requires Apple Pro Video Formats) |
| H.263 | **Yes** (3GP and MOV containers only) |
| H.261 | No |
| VC-1 | No |
| VP8 | No. Tested |
| VP9 | No. Tested. macOS decodes 8-bit and 10-bit VP9 only for apps that turn the decoder on. QuickTime Player and the TV app don't |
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
| Dolby Digital Plus with Atmos (E-AC-3 JOC) | **Yes** |
| MP3 (MPEG Audio Layer 3) | **Yes**. Tested. In MP4 it needs the `.mp3` label, which FFmpeg doesn't write |
| Linear PCM (16-bit or 24-bit signed, 32-bit floating-point) | **Yes**. Little-endian also tested in MP4. Big-endian PCM in MP4 plays as noise or silence |
| G.711 (µ-law and A-law) | **Yes** (WAV, AIFF, and MOV containers only) |
| IMA 4:1 ADPCM | **Yes** (WAV, AIFF, and MOV containers only) |
| AMR-NB and AMR-WB | **Yes** (3GP container only) |
| FLAC | **Yes**, up to 8 channels. Tested up to 192 kHz |
| Opus | **Yes** in MP4, up to 8 channels. Tested |
| Vorbis | No. Tested |
| Speex | No |
| DTS and DTS-HD High Resolution Audio | No. DTS tested |
| DTS-HD Master Audio | No. Tested. QuickMP4 converts it to FLAC |
| DTS:X | No |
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
| SubRip (`.srt`) | **Yes** (requires conversion to `mov_text` / `tx3g`). Tested |
| SubStation Alpha (`.ass`, `.ssa`) | **Yes** (requires conversion to `mov_text` / `tx3g`). Tested. Colors, fonts and positions are lost |
| WebVTT (`.vtt`) | **Yes** (requires conversion to `mov_text` / `tx3g`) |
| TTML, IMSC1, and SMPTE-TT (`.ttml`, `.xml`) | No |
| SAMI (`.smi`) | No |
| MicroDVD (`.sub`) | No |
| SubViewer (`.sub`) | No |
| PGS (Blu-ray bitmap) | No. QuickMP4 reads the pictures and saves them as text |
| VobSub (DVD bitmap) | No. QuickMP4 reads the pictures and saves them as text |
| DVB Subtitles | No |
| XSUB (DivX bitmap) | No |
| Ogg Kate and Ogg Writ | No |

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
