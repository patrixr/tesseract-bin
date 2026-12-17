# tesseract-bin

Prebuilt, statically linked [Tesseract OCR](https://github.com/tesseract-ocr/tesseract)
command-line binaries — built in the open by GitHub Actions, published as
immutable GitHub release assets with sha256 checksums.

Nothing here is novel code: the pipeline compiles pinned upstream sources
(tesseract + leptonica) inside an Alpine/musl container, so the result is a
fully static binary with no runtime library dependencies — drop it anywhere
on a compatible architecture and it runs.

## Targets

| Asset | Arch | Notes |
|---|---|---|
| `tesseract-<ver>-x86_64-linux.tar.gz` | linux amd64 | fully static (musl) |
| `tesseract-<ver>-aarch64-linux.tar.gz` | linux arm64 | fully static (musl) |

Each tarball contains:

```
bin/tesseract          # the binary
tessdata/              # language packs (see LANGS in the workflow)
LICENSES/              # upstream licenses (tesseract, leptonica)
```

Bundled languages cover the world's most common scripts: english,
simplified + traditional Chinese (Cantonese has no official
tessdata — `chi_tra` is the closest coverage), japanese, korean,
spanish, french, german, portuguese, italian, russian, arabic,
hindi, vietnamese, thai, dutch, polish, turkish, ukrainian.

Every asset has a sibling `.tar.gz.sha256` (sha256sum format), and every
release carries a build-provenance attestation.

## Releases

Releases are **immutable**: a rebuild is always a new tag (`v5.5.0_1`,
`v5.5.0_2`, ...), never a mutation — so checksums pinned by consumers stay
valid forever.

Run the build from the Actions tab (workflow_dispatch); the version inputs
default to the pinned versions below. Tag the result `v<version>_<n>`.

## Pinned versions

| Component | Version |
|---|---|
| tesseract | 5.5.0 |
| leptonica | 1.85.0 |
| alpine (build env) | 3.20 |
| tessdata_fast `eng` | fetched at build; its sha256 is recorded in the release checksums |

Bumping a version is an input change at dispatch time; after a successful
build, update the pins here (and the consumers' pinned checksums) in the
same commit.

## Why this repo exists

[tronicapps](https://github.com/patrixr/tronicapps) installs tesseract at
runtime (opt-in, checksum-verified) instead of requiring it at boot. That
needs a trustworthy, permanent, checksum-stable download URL for static
binaries on every target arch — this is it.
