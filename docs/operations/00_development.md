# Development

You need macOS 27, Swift 6.4 and FFmpeg. Command Line Tools are enough. Xcode isn't needed.

```sh
brew install ffmpeg
scripts/check.sh
swift run quickmp4 --dry-run Movie.mkv
```

[`check.sh`](../../scripts/check.sh) runs everything a change must pass.

> [!WARNING]
> Don't add `-lto=llvm-thin` to the build. The link step fails.
