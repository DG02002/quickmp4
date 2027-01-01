# Release

> [!CAUTION]
> A `vX.Y.Z` tag starts [the release](../../.github/workflows/release.yml) and publishes it. There is no dry run, so never push a test tag.

1. Change `QuickMP4.version` in [`Version.swift`](../../Sources/QuickMP4Core/Version.swift) and commit. The release fails if it doesn't match the tag.
2. Run [`check.sh`](../../scripts/check.sh) on a real Mac, then push the tag. GitHub's Mac is virtual. It can't read picture subtitles or decode AV1, so those tests are skipped there.
3. Copy the SHA-256 from the release into `Formula/quickmp4.rb` in `DG02002/homebrew-tap`, together with the new `url`.
4. Install it with Homebrew on a Mac and run `quickmp4 --doctor`.
