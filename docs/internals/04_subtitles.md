# Subtitles

The [user guide](../user/subtitles.md) lists formats, languages and accuracy.

## Pictures

[`PGS`](../../Sources/QuickMP4Core/PGS.swift) and [`VobSub`](../../Sources/QuickMP4Core/VobSub.swift) turn packets into the same picture type. [`TextReader`](../../Sources/QuickMP4Core/TextReader.swift) reads them with `RecognizeTextRequest` from Apple's Vision framework.

Three more Apple frameworks help:

- **AppKit:** its spell checker finds opening quote marks that were read as a letter.
- **Core Text** draws `♪`, `♫` and `♬` to compare with the picture. Vision drops them or reads them as letters, such as `J`, `s` or `F`.
- **Natural Language** finds the language of text subtitles without a tag.

```mermaid
flowchart LR
    subgraph mkv [Movie.mkv]
        picture[Subtitle picture]
    end
    subgraph vision [Vision reads it three times]
        small[Smaller]
        normal[Normal size]
        large[Larger]
    end
    subgraph mp4 [Movie.mp4]
        text[Text]
    end
    picture --> small & normal & large
    small --> text
    normal -- vote on each word --> text
    large --> text
```

One size alone makes more mistakes.

- DVD files without a palette don't say which color is the text. The color that touches the background least is the inside of the letters.
- Don't add a rule for one wrong word. Add one only for a pattern you have measured.
- Vision skips the Chinese character `的`. The font, letter spacing, language correction and the Cantonese model make no difference.

## Languages

- **With a language tag,** the track is read with that language's Vision model. If there is none, a close one is borrowed and the letters are checked against the real alphabet. If nothing is close, the track is left out.
- **Without a tag,** the language is detected while reading. The track is left out if Vision isn't sure enough.

`PictureLanguage` borrows these:

| Language | Borrows |
| --- | --- |
| Bosnian, Croatian, Slovenian | Czech |
| Bulgarian | Russian |
| Estonian | Finnish |
| Hungarian | Automatic detection |

Don't add a language without running the [accuracy test](05_testing.md#subtitle-accuracy) and putting its result in the user guide.

## Names

[`SubtitleKinds`](../../Sources/QuickMP4Core/SubtitleKinds.swift) recognises commentary, SDH and forced-only text by comparing the tracks.

- Titles and flags always win. A track that isn't clear stays unnamed.
- A track recognised as forced-only gets the name but not the forced flag, so it stays in the menu.
- macOS ignores a forced track in another language than the sound, whatever the system language is. `Labeler` drops the forced flag when that would leave no way to see the text.
- Translator credits look like speaker names. A speaker must be named twice, or named by another language at the same moment.
