# Subtitles

The [user guide](../user/subtitles.md) lists formats, languages and accuracy.

## Pictures

[`PGS`](../../Sources/QuickMP4Core/PGS.swift) and [`VobSub`](../../Sources/QuickMP4Core/VobSub.swift) turn packets into the same picture type. [`TextReader`](../../Sources/QuickMP4Core/TextReader.swift) reads them with Vision.

- Each picture is read at three sizes, and the readings vote on every word. One size alone makes more mistakes.
- DVD files without a palette don't say which color is the text. The color that touches the background least is the inside of the letters.
- Don't add a rule for one wrong word. Add one only for a pattern you have measured.
- Vision skips the Chinese character `的`. The font, letter spacing, language correction and the Cantonese model make no difference.

## Languages

```mermaid
flowchart TD
    track([Picture subtitles]) --> tag{Is there a language tag?}
    tag -- Yes --> model{Does Vision have a model?}
    model -- Yes --> read[Read with that model]
    model -- "No, but a close one" --> borrow[Borrow it and check the alphabet]
    model -- No --> out([Leave out and say so])
    tag -- No --> detect[Read and detect the language]
    detect --> sure{Sure enough?}
    sure -- Yes --> text([Save as text])
    sure -- No --> out
    read --> text
    borrow --> text
```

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
- Translator credits look like speaker names. A speaker must be named twice, or named by another language at the same moment.
