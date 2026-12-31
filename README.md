<h1 align="center">QuickMP4</h1>

<p align="center">Make your videos play in QuickTime Player and Apple TV, without re-encoding them.</p>

<p align="center">
  <a href="#install"><strong>Install</strong></a> ·
  <a href="./docs/README.md">Docs</a> ·
  <a href="./docs/user/subtitles.md">Subtitles</a> ·
  <a href="./docs/user/faq.md">FAQ and limits</a>
</p>

QuickMP4 turns MKV, DVD, TV recordings and other videos into MP4 files that open in Apple's own apps, and in Finder's preview. Most MKVs convert instantly. Your original files are only read, never changed.

## Install

> [!IMPORTANT]
> You need a Mac with Apple silicon, macOS 27 or later, and [Homebrew](https://brew.sh).

```sh
brew install dg02002/tap/quickmp4
quickmp4 --doctor
```

`--doctor` checks everything QuickMP4 needs, and says how to fix what is missing.

<details>
<summary>Update, remove, or fix an install that is refused</summary>

**Update**

```sh
brew upgrade dg02002/tap/quickmp4
```

**Remove.** Run the first line before the second. It removes the Finder action, settings and logs.

```sh
quickmp4 --uninstall-finder
brew uninstall quickmp4
```

**Refused.** Homebrew can ask you to trust the formula first:

```sh
brew trust --formula dg02002/tap/quickmp4
```

</details>

## Use

```sh
quickmp4 Movie.mkv        # saves Movie.mp4
quickmp4 "Season 1"       # saves a new folder, Season 1.quickmp4
```

For every option, run `quickmp4 --help`.

You can also convert from [Finder's right-click menu](./docs/user/finder.md), and follow the progress in the menu bar:

<p align="center">
  <img src="./docs/images/menu-bar.webp" width="357" alt="The QuickMP4 menu, showing the current file, the time left and the queue">
</p>

## What happens to each part

| Part | Result |
| --- | --- |
| Video | Copied, with HDR10, HDR10+, HLG and [Dolby Vision](./docs/user/faq.md#what-happens-to-dolby-vision) |
| Sound | Copied when macOS can play it. The rest becomes FLAC, which is lossless |
| Subtitles | Become text, [even from Blu-ray and DVD pictures](./docs/user/subtitles.md) |
| Chapters, languages and track names | Kept |
| Cover art | Left out on purpose |

Some videos [can't be converted](./docs/user/faq.md#why-was-my-file-refused), because Apple's players can't play them.

## Contributing

A file that goes wrong is the best help. See [CONTRIBUTING.md](./CONTRIBUTING.md).

## License

[MIT](./LICENSE)
