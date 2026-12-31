# Testing with real files

The [checks](../operations/00_development.md) make their own short videos. Real files find what those miss.

> [!CAUTION]
> Never commit samples. Most belong to someone else.

- Test the cause, not one sample. Build the smallest file that has the problem.
- Give new parsers random bytes. They must throw or carry on.

## Where to find files

Open the page first, then copy the link to a media file.

- [HEVC Videos](https://lf-tk-sg.ibytedtos.com/obj/tcs-client-sg/resources/video_demo_hevc.html)
- [MPEG-H Audio](https://mpegh.com/academy/testing-and-qa/)
- [Dolby AC-4 Online Delivery Kit](https://ott.dolby.com/OnDelKits/AC-4/Dolby_AC-4_Online_Delivery_Kit_1.5/help_files/topics/kit_wrapper_MP4_multiplexed_streams.html)
- [PeterPee Atmos](https://www.peterpee.com/demo)
- [Kodi Samples](https://kodi.wiki/view/Samples)
- [Netflix Open Content](https://opencontent.netflix.com/)
- [Jellyfin Test Videos](https://repo.jellyfin.org/test-videos/)
- [4K-8K Dolby Vision Samples by Salty01](https://drive.google.com/drive/folders/1yAq-jgsb8pYa92PnGZkxyEV0E3VVkhiC)
- [Surround Sound by Buzz\*Buzz_Buzz\*](https://drive.google.com/drive/folders/1JxmeedtAtgmoafXv9rroiDOS2vEX7N4b)
- [Dolby Vision, Atmos, DTS-X Demos](https://1drv.ms/f/c/999a020cf5718098/EobEBJqZ92ZFipImX5WugTUB7xX5r5ko-omYcTJQ9chLPA)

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
