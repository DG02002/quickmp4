# Testing

```sh
swift test
```

The tests need FFmpeg and make their own short videos. Command Line Tools are enough.

## What to test

- Show that a new test fails on the old code.
- Test the cause, not one sample. Build the smallest file that has the problem.
- Damaged input gets random bytes. The code must throw or carry on, never crash.

## Compare the engines

`QUICKMP4_ENGINE=ffmpeg` skips the instant engine. Convert the same file with both and compare frames, times and sound.

## Real files

| Variable | Use |
| --- | --- |
| `QUICKMP4_FFMPEG_PATH=<folder>` | Use another FFmpeg |
| `QUICKMP4_PGS="eng=in.sup=out"` | Read a real Blu-ray subtitle file |
| `QUICKMP4_ACCURACY=<folder>` | Measure picture reading |

Never commit samples. Most belong to someone else.

## Subtitle accuracy

Put one file per language in a folder, named by its code, such as `de.json`. Each is a list of lines:

```json
["Where are you going?", "I'll be back\ntomorrow."]
```

```sh
QUICKMP4_ACCURACY=<folder> swift test --filter AccuracyTests | grep ACCURACY
```

Each line is drawn as a Blu-ray and a DVD picture, stored in the real format, read back and compared. The output is the language, the format, lines, letters, wrong letters, perfect lines and the percentage.

It is slow, because only one process can use Vision at a time. Run a few languages first.
