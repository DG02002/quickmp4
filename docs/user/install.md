# Install QuickMP4

You need a Mac with Apple silicon, macOS 27 or later, and [Homebrew](https://brew.sh).

```sh
brew install dg02002/tap/quickmp4
quickmp4 --doctor
```

`--doctor` checks macOS, FFmpeg, the text reader and the Finder action, and says how to fix what is missing.

Use the full name. Homebrew can refuse the short name `quickmp4` until you trust it:

```sh
brew trust --formula dg02002/tap/quickmp4
```

## Update

```sh
brew upgrade dg02002/tap/quickmp4
```

## Remove

Remove the [Finder action](./finder.md#remove-it) **first**. It also deletes the settings and logs.

```sh
quickmp4 --uninstall-finder
brew uninstall quickmp4
```
