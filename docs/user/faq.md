# FAQ and known limits

## Does it lose quality?

No. Video is copied. Sound that macOS can't play becomes FLAC, which is lossless. The one exception is [Dolby Vision profile 7](#what-happens-to-dolby-vision).

## Why was my file refused?

macOS can't play its video in an MP4, and QuickMP4 never re-encodes.

- **VP9, VC-1, and most Xvid and DivX files.**
- **AV1** on a Mac older than M3.
- **Some interlaced H.264 TV recordings.**

See [what QuickTime Player can play](./quicktime-player.md).

## My Mac can decode VP9. Why is it refused?

macOS has a VP9 decoder, but each app must turn it on. QuickTime Player and the TV app don't, so a VP9 file wouldn't show a picture there.

## What happens to Dolby Vision?

- **Profiles 5, 8.1, 8.4 and 10** are kept. Profile 10 is AV1, so it needs an M3 chip or later.
- **Profile 7** is changed to profile 8.1, because macOS can't play profile 7. The picture isn't re-encoded, but the second video layer is removed, and any extra detail in it is lost.
- **Profile 7 is saved as HDR10** if its Dolby Vision data is damaged, or if the second layer is a separate track.

## What happens to damaged sound?

macOS can stop at a damaged piece of AC-3 sound. QuickMP4 plays the last good piece again, about 0.03 seconds.

## Why is the instant MP4 as large as the source?

It keeps every byte of the source, including the fonts and tracks that were left out. The two files share disk space while both exist. If you delete the source, the MP4 takes about as much space as the source did.

## Can I stream these files?

They are made for playing on a Mac. An instant MP4 has its index at the end.

## Where is the cover art?

It is left out on purpose.

## Where are my subtitles?

See [what is left out](./subtitles.md#what-is-left-out). The summary names every track that was left out, and why.
