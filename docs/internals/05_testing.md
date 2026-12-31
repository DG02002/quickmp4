# Testing with real files

The [checks](../operations/00_development.md) make their own short videos. Real files find what those miss.

> [!CAUTION]
> Never commit samples. Most belong to someone else.

- Test the cause, not one sample. Build the smallest file that has the problem.
- Give new parsers random bytes. They must throw or carry on.

## Switches

| Variable | Use |
| --- | --- |
| `QUICKMP4_ENGINE=ffmpeg` | Skip the instant engine |
| `QUICKMP4_FFMPEG_PATH=<folder>` | Use another FFmpeg |
| `QUICKMP4_PGS="eng=in.sup=out"` | Read a real Blu-ray subtitle file in the tests |
| `QUICKMP4_ACCURACY=<folder>` | Measure picture reading in the tests |

## Compare the engines

Convert the same file with and without `QUICKMP4_ENGINE=ffmpeg`. Frames, times and sound must match.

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
