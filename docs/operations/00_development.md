# Development

## First checkout

You need macOS 27, Swift 6.4 and FFmpeg. Command Line Tools are enough. Xcode isn't needed. Clone the repository, then run this inside it:

```sh
brew install ffmpeg
swift build
swift test
```

## Run it

```sh
swift run quickmp4 --dry-run Movie.mkv
swift run quickmp4 Movie.mkv -o /tmp/quickmp4/ -v
```

Before you commit, run the [checks](../../AGENTS.md#verifying).

## Traps

- Don't add `-lto=llvm-thin`. The link step fails.
- Don't write the comment check as `! grep`. `bash -e` ignores it.
- Measure speed with the release build, and say whether the source was cached.
