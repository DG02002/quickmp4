# Command line

`quickmp4 --help` lists every option. This page covers what it leaves out.

- **Try first.** Every conversion starts by showing what happens to each track. `--dry-run` shows the same, and writes nothing.
- **Save somewhere else.** End a folder with `/`, as in `-o ~/Movies/`. Without it, the name must end in `.mp4`.
- **Existing files are skipped,** unless you add `--overwrite`.
- **Logs** are in `~/Library/Logs/QuickMP4`. `--verbose` prints the path.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Everything was saved or skipped |
| 1 | Something failed |
| 2 | Wrong usage |
| 130 | Canceled |
