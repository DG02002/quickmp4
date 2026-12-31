# Subtitles

QuickTime Player shows only text subtitles. QuickMP4 turns every kind it can into MP4 text, on your Mac. Nothing is sent anywhere.

## Formats

| Format | Result | Languages |
| --- | --- | --- |
| SRT, ASS, SSA, WebVTT | Copied as text, letter for letter | Every language |
| MP4 text | Kept | Every language |
| Blu-ray pictures (PGS) | Read as text | [The 35 below](#picture-subtitle-languages) |
| DVD pictures (VobSub) | Read as text | [The 35 below](#picture-subtitle-languages) |
| DVB pictures, teletext, closed captions, XSUB | Left out | None |

Italics are kept. Colors, fonts and positions are lost.

## Picture subtitle languages

Blu-ray and DVD subtitles are pictures of text, so your Mac has to read them. It can do that in these 35 languages, and in no others.

"Letters right" counts every letter, space and punctuation mark. "Perfect" means a whole subtitle without a single mistake.

| Language | Letters right, Blu-ray | Letters right, DVD | Perfect subtitles, Blu-ray | Perfect subtitles, DVD | Usual mistake |
| --- | --- | --- | --- | --- | --- |
| Arabic | 99.9% | 99.9% | 97 of 100 | 98 of 100 |  |
| Bosnian | 99.5% | 99.5% | 84 of 100 | 84 of 100 | `đ` read as `d` |
| Bulgarian | 99.9% | 99.9% | 99 of 100 | 98 of 100 | `ъ` missing |
| Chinese, Simplified | 98.7% | 98.3% | 88 of 100 | 85 of 100 | **`的` missing about half the time** |
| Chinese, Traditional | 97.9% | 97.7% | 80 of 100 | 76 of 100 | **`的` missing about half the time** |
| Croatian | 99.7% | 99.8% | 94 of 100 | 95 of 100 | `đ` read as `d` |
| Czech | 99.7% | 99.7% | 96 of 100 | 94 of 100 | `ě` read as `é` |
| Danish | 100% | 100% | 100 of 100 | 100 of 100 |  |
| Dutch | 100% | 99.9% | 100 of 100 | 99 of 100 |  |
| English | 99.9% | 100% | 99 of 100 | 100 of 100 |  |
| Estonian | 99.3% | 99.4% | 83 of 100 | 85 of 100 | `õ` read as `ö` |
| Finnish | 99.9% | 99.8% | 97 of 100 | 95 of 100 | A letter missing |
| French | 99.9% | 100% | 99 of 100 | 100 of 100 |  |
| German | 99.9% | 100% | 99 of 100 | 100 of 100 |  |
| Hindi | 99.6% | 99.5% | 93 of 100 | 91 of 100 | Dots and marks on letters missing |
| Hungarian | 99.1% | 99.2% | 77 of 100 | 78 of 100 | `ő` read as `ö` or `ó`, `ű` as `ü` |
| Indonesian | 100% | 100% | 100 of 100 | 100 of 100 |  |
| Italian | 99.9% | 99.9% | 98 of 100 | 98 of 100 |  |
| Japanese | 99.3% | 99.3% | 91 of 100 | 90 of 100 | `―` read as `ー`, and `的` missing |
| Korean | 100% | 100% | 100 of 100 | 100 of 100 |  |
| Malay | 100% | 100% | 100 of 100 | 100 of 100 |  |
| Marathi | 99.8% | 99.7% | 96 of 100 | 95 of 100 | Short and long `u` swapped |
| Norwegian Bokmål | 99.9% | 100% | 99 of 100 | 100 of 100 |  |
| Norwegian Nynorsk | 99.7% | 99.9% | 93 of 100 | 98 of 100 |  |
| Polish | 99.8% | 99.7% | 96 of 100 | 95 of 100 | A letter missing in `nn` |
| Portuguese | 100% | 100% | 100 of 100 | 100 of 100 |  |
| Romanian | 99.7% | 99.7% | 94 of 100 | 92 of 100 | `I` read as `l`, `ț` as `t` |
| Russian | 99.9% | 99.9% | 99 of 100 | 99 of 100 |  |
| Slovenian | 99.7% | 99.9% | 93 of 100 | 98 of 100 |  |
| Spanish | 100% | 100% | 100 of 100 | 100 of 100 |  |
| Swedish | 99.9% | 99.9% | 99 of 100 | 97 of 100 |  |
| Thai | 99.9% | 99.8% | 98 of 100 | 96 of 100 | Similar letters swapped |
| Turkish | 99.7% | 99.9% | 92 of 100 | 99 of 100 | `İ` read as `I` |
| Ukrainian | 100% | 99.9% | 100 of 100 | 99 of 100 |  |
| Vietnamese | 99.6% | 99.7% | 87 of 100 | 88 of 100 | Tone marks swapped |

Percentages are rounded down, so 100% means no mistakes at all. "Usual mistake" is empty when there was no pattern.

- **Chinese needs care.** macOS often skips the character `的`. In a separate check it lost about half of them, in every font and setting we tried.
- **Hungarian, Estonian, Bosnian and Vietnamese** are readable, but expect a mistake, usually a wrong accent, in one of every four to eight subtitles.
- **Norwegian** without a variant is read as Bokmål, and **Cantonese** as Chinese.
- **Hindi in Latin letters** is read like English. It isn't measured.

### How it was measured

- **Text:** 100 subtitles for each language and format, 223,228 letters in total.
  - 20 languages use real film subtitles only: Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Hungarian, Italian, Norwegian Bokmål, Polish, Portuguese, Romanian, Slovenian, Spanish, Swedish and Turkish.
  - 9 mix about 40 film subtitles with macOS menu text: Arabic, Chinese (both), Hindi, Indonesian, Japanese, Korean, Malay and Thai.
  - 6 use menu text only: Russian, Ukrainian and Vietnamese from macOS, and Bosnian, Marathi and Nynorsk from web browsers.
- **Pictures:** each subtitle was drawn in a plain font at Blu-ray or DVD size, stored in the real format, and read back by QuickMP4.
- **Not counted as mistakes:** curly or straight quotes, the length of a dash between words, line breaks, and spaces in Chinese, Japanese and Thai.
- **Mac:** M4, macOS 27.3.1, December 31, 2026. Another macOS version can read differently.

**These are clean pictures.** A real disc can score lower if its letters are thin, blurred, decorated or slanted. On real DVDs we have only checked small samples.

Contributors can [run the test again](../internals/05_testing.md#subtitle-accuracy).

## What is left out

- **Pictures in any other language,** such as Greek, Hebrew, Slovak, Serbian, Lithuanian, Latvian, Icelandic, Persian or Tamil. Text subtitles in these languages are fine.
- **Pictures without a language tag,** when your Mac can't tell which language they are in or isn't sure enough.
- **Empty tracks.**

The summary names each track that was left out, and why.

## Names in the menu

| Name | Meaning |
| --- | --- |
| English | Text subtitles |
| English PGS, English VobSub | Read from Blu-ray or DVD pictures |
| SDH | For deaf viewers, with notes such as `[door slams]` |
| Commentary | What the makers say about the film |
| Forced | Only the lines everyone needs, such as an alien language |
| English 2 | Another track of the same kind |

QuickMP4 uses the title and flags in the source first. When they say nothing, it compares the text of the tracks, and adds a name only when it is clear.

## Forced subtitles

If the source marks a track as forced, it shows even when subtitles are off. If QuickMP4 only recognised it from its text, it gets the name **Forced**, and you choose it in the menu.

## Why is a DVD subtitle there twice?

A DVD can store one copy for wide screens and one for narrow screens. Both become the same text.

## Skip picture subtitles

Reading pictures takes the most time. To leave them out:

```sh
quickmp4 --skip-picture-subtitles Movie.mkv
```
