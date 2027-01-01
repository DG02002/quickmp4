# QuickMP4

<img align="right" src="./docs/images/menu-bar.webp" width="357" alt="The QuickMP4 menu, showing the current file, the time left and the queue">

QuickMP4 turns MKV, DVD, TV recordings and other videos into MP4 files that play in QuickTime Player and the Apple TV app.

- **Same picture.** The video moves to a new file and is never re-encoded.
- **Fast.** Most MKVs convert instantly.
- **Safe.** Your original files are only read, never changed.
- **Easy.** Right-click a video in Finder, and follow the progress in the menu bar.

<br clear="right">

## Why it exists

The first time I played an [HDR10+ test video](https://ff.de/hdr10plus-metadata-test/) in QuickTime Player, the video took control of my whole display. Brightness and contrast changed with every scene. On a Mac, I have only seen that in Apple's own players, QuickTime Player and the Apple TV app.

[HDR](https://en.wikipedia.org/wiki/High-dynamic-range_television) is a family, not one format. [HDR10](https://en.wikipedia.org/wiki/HDR10) has one set of brightness values for the whole film. [HDR10+](https://en.wikipedia.org/wiki/HDR10%2B) and [Dolby Vision](https://en.wikipedia.org/wiki/Dolby_Vision) also carry instructions that change from scene to scene. When something only says "HDR", it often means plain HDR10.

There is no magic player. Most Mac players are built on FFmpeg, on mpv, which uses FFmpeg, or on Apple's own frameworks. Decoding isn't the problem. In our test, FFmpeg and Apple's hardware gave exactly the same pixels. What matters is what happens next:

- **Apple's players hand the video to macOS.** With it goes the HDR10+ or Dolby Vision data of every frame, so macOS can follow the film's own instructions for each scene.
- **IINA, VLC, Plex, Jellyfin and Kodi draw the picture themselves.** macOS gives such apps no way to pass that data on. They have to imitate it with their own [tone mapping](https://en.wikipedia.org/wiki/Tone_mapping), or leave it out.

That is why Dolby Vision 5 turns green and pink in some players. In others the colors look right, but brightness and contrast don't follow the film. Right colors alone are not real HDR10+ or Dolby Vision playback. Some apps promise the real thing, even for money, but I haven't seen one prove it.

Sound is similar. [Dolby Atmos](https://en.wikipedia.org/wiki/Dolby_Atmos) adds objects, which are sounds placed around and above you. Films usually carry it in one of two ways:

- **[Dolby Digital Plus](https://en.wikipedia.org/wiki/Dolby_Digital_Plus) with Atmos**, also called E-AC-3 with JOC (Joint Object Coding). It is [lossy](https://en.wikipedia.org/wiki/Lossy_compression), and it's what streaming services use. macOS decodes the objects. FFmpeg plays only the channels.
- **[Dolby TrueHD](https://en.wikipedia.org/wiki/Dolby_TrueHD) with Atmos**, mostly found on Blu-ray. Its channels, up to 7.1, are [lossless](https://en.wikipedia.org/wiki/Lossless_compression). FFmpeg decodes them without any loss, but not the objects. macOS can't decode TrueHD at all.

So for real playback, you want Apple's players. The catch is that they can't open MKV and many other files, and the usual ways around that have a price:

- **Re-encoding** is slow, and lossy in almost every tool.
- **A plain FFmpeg copy** keeps the video, but by default it gives HEVC, the format of most HDR films, a label that Apple's players refuse.

QuickMP4 isn't another player, and it isn't a video encoder. It moves the same video into an MP4, fixes what Apple's players need, and checks that the result plays. Sound that macOS can't play becomes [FLAC](https://en.wikipedia.org/wiki/FLAC), which is lossless, so TrueHD keeps every channel but not its Atmos objects. The player your Mac came with does the rest.

**[See the proof](./docs/user/players.md)**: what is possible on a Mac, player by player, with source code and tests.

### See it yourself

You need a Mac with an HDR display. The built-in one is best.

1. Download the [HDR10+ test video](https://ff.de/hdr10plus-metadata-test/). Apple's players can't open it as it is, so run it through QuickMP4 first.
2. Play the new file in QuickTime Player or the Apple TV app. Watch the brightness and contrast.
3. Play the downloaded file in any other player, and compare.

Your own Dolby Vision and HDR10+ MKV files work the same way.

## Install

> [!IMPORTANT]
> You need a Mac with Apple silicon, macOS 27 or later, and [Homebrew](https://brew.sh).

```sh
brew trust --formula dg02002/tap/quickmp4
brew install dg02002/tap/quickmp4
quickmp4 --install-finder
quickmp4 --doctor
```

`brew trust` lets Homebrew load QuickMP4, which isn't one of its own formulae. `--install-finder` adds QuickMP4 to Finder. `--doctor` checks everything QuickMP4 needs, and says how to fix what is missing.

<details>
<summary>Update or remove</summary>

**Update**

```sh
brew upgrade dg02002/tap/quickmp4
```

**Remove.** Run the first line before the second. It removes the Finder action, settings and logs.

```sh
quickmp4 --uninstall-finder
brew uninstall quickmp4
```

</details>

## Use

### In Finder

Right-click videos or folders and choose **Quick Actions › QuickMP4**. Files you add later [join the same queue](./docs/user/finder.md).

<p align="center">
  <img src="./docs/images/finder.webp" width="700" alt="A video in Finder with its right-click menu open at Quick Actions, QuickMP4">
</p>

### In Terminal

```sh
quickmp4 Movie.mkv        # saves Movie.mp4
quickmp4 "Season 1"       # saves a new folder, Season 1.quickmp4
```

You see what happens to each track before the conversion starts. For every option, run `quickmp4 --help`.

<p align="center">
  <img src="./docs/images/terminal.webp" width="760" alt="QuickMP4 in Terminal, listing what happens to the video, sound, subtitles and chapters of Movie.mkv">
</p>

## What happens to each part

| Part | Result |
| --- | --- |
| Video | Copied, with HDR10, HDR10+, HLG and [Dolby Vision](./docs/user/faq.md#what-happens-to-dolby-vision) |
| Sound | Copied when macOS can play it. The rest becomes FLAC, which is lossless |
| Subtitles | Become text, [even from Blu-ray and DVD pictures](./docs/user/subtitles.md) |
| Chapters, languages and track names | Kept |
| Cover art | Left out on purpose |

Some videos [can't be converted](./docs/user/faq.md#why-was-my-file-refused), because Apple's players can't play them. The [docs](./docs/README.md) have the details.

## Contributing

A file that goes wrong is the best help. See [CONTRIBUTING.md](./CONTRIBUTING.md).

## License

[MIT](./LICENSE)
