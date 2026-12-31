# Contributing

QuickMP4 has a narrow job: make a video play in QuickTime Player and the Apple TV app without re-encoding it.

| Fits | Doesn't fit |
| --- | --- |
| A file that fails, plays wrong or loses something without saying so | Re-encoding video |
| Another source that macOS can play without re-encoding | External Swift packages |
| Clearer words in messages and docs | Other platforms or Intel Macs |

- **To report a problem,** [open an issue](https://github.com/DG02002/quickmp4/issues/new/choose). The form asks for what we need.
- **To add a feature,** open an issue first, so nobody builds something that doesn't fit.
- **To change code,** [set up the project](docs/operations/00_development.md) and read [what we expect of a change](AGENTS.md#before-you-propose-or-ship). Keep one problem per pull request.
