# Contributing

QuickMP4 is a small tool with a narrow job: make a video play in QuickTime Player without re-encoding it.

## Report a bug

The best report is a file that goes wrong.

1. Run the conversion again with `-v`. It prints the path of the log.
2. Open an issue with the log, your macOS version and what you saw.
3. Link a short sample if you can share one. Check the log for private file names first.

"It opens but the sound stops at 4:10" is a great report.

## What fits

- Fixes for files that fail, play wrong or lose something without saying so.
- Support for another source that macOS can play without re-encoding.

These don't fit:

- Re-encoding video
- External Swift packages
- Other platforms or Intel Macs

Open an issue before you start a feature.

## Rules for a change

- **One problem per pull request.**
- **Fix the cause.** Don't add a special case for one file.
- **Show that it works.** Say which file failed, what you changed and what plays now. "Tests pass" is not evidence.
- **Say what you couldn't test,** and what gets slower.

## Setup

See [development](docs/operations/00_development.md).
