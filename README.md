<h1 align="center">QuickMP4</h1>

<p align="center">Make any video play in QuickTime Player, without re-encoding it.</p>

<p align="center">
  <a href="./docs/user/install.md"><strong>Install</strong></a> ·
  <a href="./docs/user/README.md">Docs</a> ·
  <a href="./docs/user/subtitles.md">Subtitles</a> ·
  <a href="./docs/user/quicktime-player.md">What can play</a>
</p>

QuickMP4 turns MKV, DVD, TV recordings and other videos into MP4 files for QuickTime Player, the Apple TV app and Finder. Most MKVs convert instantly, because the video is never copied or changed.

Your original files are only read. HDR10, HDR10+, HLG and Dolby Vision are kept.

## Install

You need a Mac with Apple silicon, macOS 27 or later, and [Homebrew](https://brew.sh).

```sh
brew install dg02002/tap/quickmp4
```

Then check that everything is ready:

```sh
quickmp4 --doctor
```

## Use

```sh
quickmp4 Movie.mkv        # saves Movie.mp4
quickmp4 "Season 1"       # saves a new folder, Season 1.quickmp4
```

To convert from Finder's right-click menu, [add the Quick Action](./docs/user/finder.md).

## What happens to each part

| Part | Result |
| --- | --- |
| Video | Copied. Never re-encoded |
| Sound | Copied when macOS can play it. DTS, TrueHD and others become FLAC, which is lossless |
| Text subtitles | Become MP4 text. Colors, fonts and positions are lost |
| Blu-ray and DVD picture subtitles | Read as text on your Mac, in [35 languages](./docs/user/subtitles.md#picture-subtitle-languages) |
| Chapters, languages and track names | Kept |
| Cover art | Left out |

VP9, VC-1 and most Xvid and DivX files are refused, because QuickTime Player can't play them. See [known limits](./docs/user/faq.md).

## Documentation

[All guides](./docs/user/README.md) · [Command line](./docs/user/cli.md) · [Finder](./docs/user/finder.md) · [Subtitles](./docs/user/subtitles.md) · [FAQ and limits](./docs/user/faq.md) · [Contributor docs](./docs/README.md#working-on-quickmp4)

## Contributing

Bug reports with a sample file help the most. Read [CONTRIBUTING.md](./CONTRIBUTING.md) first.

## License

[MIT](./LICENSE)
