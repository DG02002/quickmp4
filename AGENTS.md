# QuickMP4

QuickMP4 is a command-line and menu bar tool that makes MP4 files QuickTime Player can play. It never re-encodes video. It is written in Swift 6.4 for macOS 27 on Apple silicon.

You can think of it as the missing step between a video you have and the player your Mac came with.

## What makes QuickMP4 special?

These are the things we can never compromise on.

### 1. The picture is untouched

Video is copied, never re-encoded. HDR10, HDR10+, HLG and Dolby Vision survive. When something can't be kept, we say so before and after the conversion.

### 2. Your files are safe

The source is only ever read. Nothing is replaced without `--overwrite`. The new file gets its final name last, so a crash never leaves a broken MP4 that looks finished.

### 3. It really plays

A file that opens can still be broken. We decode the result and check frames and sound before calling it done.

### 4. Instant when possible

Most MKVs convert without copying the video. The [instant engine](docs/internals/01_architecture.md#two-engines) clones the file and adds an index. Keep it fast, and keep it honest: when it can't do something, FFmpeg does it.

## A note from DG02002

I like ambitious ideas, simple systems, and software that feels obvious. Do not preserve complexity just because it already exists. Do not introduce machinery because it looks architecturally impressive. Understand the real constraint, then fight for the smallest model that makes the correct behavior unsurprising.

Channel both "measure twice, cut once" and "yagni". Fight scope creep. Try to honor the dev's intent in both a minimal and realistic fashion.

The rest of this document is meant to help you navigate the codebase and make changes effectively. Think of these instructions less as "hard rules", more as "good defaults". The developer's preferences should be able to override anything here.

## Before you propose or ship

- **Fix the cause, not the file.** A bug in one video is a bug in every video like it. Find out why it happens, then fix that. No special case for one sample.
- **Test, don't guess.** Every claim about macOS comes from a test on a real file. If a result doesn't match the docs, say so and correct the docs.
- **Don't bury the cost.** Right after the fix, say what gets slower, what is lost and what you couldn't test. Use plain words. If there is nothing, add nothing.
- **Keep the diff the size of the ask.** If it doubles, stop, look for a simpler design, and tell the developer.
- **Publish speed figures only with proof:** the file, the method, and whether the source was cached.

## Protect the developer's files

- Treat every input video as read-only. Never delete, rename or edit test videos.
- Write test output to a temporary folder and delete it when done. Some samples are gigabytes.
- Don't push, tag or publish unless asked. A `v1.2.3` tag [starts a release](docs/operations/01_release.md).

## Hit every surface

The most common defect here is fixing only the path you tested.

- **Both engines.** Compare the instant engine with `QUICKMP4_ENGINE=ffmpeg` on the same file.
- **Both ways in.** The terminal and the [Finder action](docs/user/finder.md) share the same core. A new option also belongs in `--help`, the zsh completions and the [CLI reference](docs/user/cli.md).
- **Every kind of source:** MKV, MP4, and the DVD and TV recordings that leave out times, start mid-picture or contain damaged sound.
- **Every subtitle kind:** text, Blu-ray pictures and DVD pictures, tagged and untagged, forced and not.

## Taste

Read the [internal docs](docs/README.md#internals) before changing an engine or a repair step.

- No comments in `Sources/` or `Tests/`. Only `Package.swift` has its tools version line. Use names, and put constraints the code can't show in `docs/internals/`.
- No external Swift packages. FFmpeg and ffprobe are the only outside tools.
- Video bytes come from strangers. Read them with bounds checks and throw an error, never crash.
- Errors tell a person what happened and what was saved. No codes, no blame.

## Verifying

Run these before each commit:

```sh
swift format lint --recursive --strict --parallel Package.swift Sources Tests
if grep -rnE '(^|[^:])//|/\*' Sources Tests; then exit 1; fi
swift test
swift build -c release --arch arm64 -Xswiftc -cross-module-optimization
```

- Prove every fix. Show that the test fails on the old code, then passes.
- Never say a file is fine because it opens. Decode it and count frames and sound.
- Dolby Vision can only be judged on a real display. Ask the developer to look.
- See [testing](docs/internals/05_testing.md) for real recordings, the FFmpeg comparison and the subtitle accuracy test.

## Documentation

Correct outdated guidance in place. Most changes need no new docs.

- `docs/user/` helps people use QuickMP4. `docs/internals/` holds decisions, constraints and traps the code can't explain. `docs/operations/` holds runbooks.
- Link to source. Skip field lists, control flow and change summaries.
- Write short sentences in plain words. Say what doesn't work as clearly as what does.
- Keep plans, research and cloned repositories in `.temps/`, which Git ignores.
