# Converting 300 books at once

This is the test behind the launch video's "300 ebooks in 0.44 seconds". PageMink 0.2.0 and Calibre 9.20.0 each converted the same 300 Gutenberg EPUBs to AZW3 on the same Apple M4 (10 cores, 24 GB, macOS 27.0), on 26 December 2026.

| Tool | How it ran | Time for all 300 | Failures |
| --- | --- | ---: | ---: |
| PageMink | one `pagemink batch` command | **0.44 s** (median of 7 runs, 0.42 to 0.56 s) | 0 |
| Calibre | 10 `ebook-convert` jobs at once | **45.2 s** (faster of 2 runs, other 48.0 s) | 0 |
| Calibre | 8 jobs at once | 48.7 s | 0 |
| Calibre | 6 jobs at once | 51.0 s | 0 |

That makes PageMink about **100 times** as fast here.

## Why this differs from the 58.6× in the main table

The [main benchmark](../release-v0.2.0/) converts one book at a time and starts a new process for each book, for both tools. This test lets both tools use every core. `pagemink batch` handles the whole folder in one process, so it starts once. `ebook-convert` takes one book per command, so Calibre starts 300 times. That startup cost is part of Calibre's time here.

## Limits

- PageMink's 0.44 s is the time the program prints, which leaves out its own startup. Nine later runs timed from outside, startup included, took 0.31 to 0.39 s, with a median of 0.35 s. Calibre was timed from outside.
- The tools ran one after the other, not side by side. The video combines the two recordings.
- The books had been read before, so they were probably already in memory for both tools.
- Other programs were open on the computer, so small differences are not meaningful.
- This measures speed only. [BENCHMARKS.md](../../BENCHMARKS.md) covers what each tool preserves.

## Run it yourself

Get the [benchmark books](../README.md), then use a new output folder for each run, because `batch` skips files that already exist.

```sh
pagemink batch corpus/books --to azw3 --out /tmp/pagemink-out
python3 bench/parallel-batch/calibre.py corpus/books /tmp/calibre-out 10 /tmp/calibre.json
```

Raw results: [PageMink](pagemink.csv) · [Calibre, with each book's finish time](calibre.csv)
