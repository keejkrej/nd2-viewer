# Public microscopy samples for the Blood viewer

Run from the repository root with Python 3.8 or newer. The downloader uses the
standard library and prints the directory containing the verified images.

```sh
python3 scripts/fetch-blood-samples.py           # 9.40 MiB
python3 scripts/fetch-blood-samples.py --check   # verify offline
python3 scripts/fetch-blood-samples.py --large   # optional, 182.81 MiB total
```

The default is `nd2-viewer/blood-samples` under the user cache directory
(`~/Library/Caches` on macOS, `%LOCALAPPDATA%` on Windows, `$XDG_CACHE_HOME` or
`~/.cache` on Linux). Use `--cache DIR` to override it. Each file is checked by
byte count and SHA-256 before use. If an existing file fails verification, move
it aside or use a different cache directory. The viewer and build never fetch
these images automatically.

## Test the built viewer

After the [Blood build](../../README.md#build-and-launch) and the default
download, run the following from the repository root.

```sh
python3 tests/blood/smoke.py --inspect-only
python3 tests/blood/smoke.py
python3 tests/blood/reader_cases.py
```

The first command checks acquisition axes, calibration, sample counts, raw
minima, maxima and sums at specific coordinates, plus invalid file and selection
handling. Reference values came from direct Nikon SDK 1.7.6.0 reads and
`aicspylibczi` 4.0.1. The test uses the downloader's offline verification.

The second command also captures offscreen PNGs of the actual Blood UI. It
requires a GPU session and FFmpeg on `PATH` or set via `FFMPEG`. It checks the
image area for coordinate and channel changes, black output with all channels
hidden, and distinct, consistently oriented Balanced, Volume and Detail views.
The third command uses the default build's C++ compiler and libCZI to generate
temporary cases for sparse planes, partial pyramids and float data.

After fetching with `--large`, run `python3 tests/blood/smoke.py --large`
to include the 33-slice ND2, the SIM stack, the 14-bit time series and three
CZI scenes. Use `--screenshots DIR` to keep the PNGs in a new directory.
Pass another executable as a positional argument to test a packaged build,
`--nd2-only` for a build without CZI, or `--cache DIR` to select a different
sample cache. The default executable is `build-blood/nd2-viewer`.

## Expected data

Sizes are in MiB. Dimensions are width × height in pixels, followed by
channels (C), time points (T), positions (P), scenes (S) and slices (Z).
Mosaic dimensions describe the composed image.

| File | MiB | Expected dimensions |
| --- | ---: | --- |
| `dims_c1y32x32.nd2` | 0.23 | 32 × 32, C1 |
| `dims_t3c2y32x32.nd2` | 0.34 | 32 × 32, C2 T3 |
| `dims_z5t3c2y32x32.nd2` | 0.44 | 32 × 32, C2 T3 Z5 |
| `dims_p4z5t3c2y32x32.nd2` | 0.80 | 32 × 32, C2 T3 P4 Z5 |
| `CD_s_1_t_3_c_2_z_5.czi` | 2.88 | 240 × 170, C2 T3 Z5 |
| `mosaic_test.czi` | 2.66 | 1756 × 624, C1, two overlapping tiles |
| `tiles_time_z.czi` | 2.05 | 512 × 512, C2 T2 Z2, four tiles per channel |
| **Also with `--large`** | | |
| `jonas_header_test1.nd2` | 29.25 | 696 × 520, C2 T7 Z3 |
| `train_TR67_Inj7_fr50.nd2` | 66.33 | 512 × 512, C4 Z33 |
| `rylie_SIM_A6L2m67_Reconstructed.nd2` | 63.84 | 1004 × 1004, C3 Z11 |
| `s_3_t_1_c_3_z_5.czi` | 13.99 | 475 × 325 per scene on a shared 5476 × 4029 canvas, C3 S3 Z5 |

For a visual 3D check open `train_TR67_Inj7_fr50.nd2` and hide the transmitted
light channel (`TD`). Its voxel spacing is 0.504 × 0.504 × 2 µm. For a
multichannel time series with depth use `jonas_header_test1.nd2`.

## Sources

- Talley Lambert and contributors, [nd2 test data](https://github.com/tlambert03/nd2/releases/tag/test-data).
  The ND2 hashes come from the [sample manifest](https://github.com/tlambert03/nd2/blob/b87574a465267191fe9928a9e309f97a39a278bf/scripts/samples.sha256).
- BioIO contributors, [aicspylibczi test resources](https://github.com/bioio-devs/aicspylibczi/tree/418b4ff0a83c615e11acb80179906fd6b73493e3/c_tests/resources).
  The CZI hashes were calculated from the files at that revision and checked
  against the Git object IDs.

The repositories publish these files for testing. The release and fixture
directory do not specify separate licenses for individual images. The images
remain external to this repository. Consult the upstream providers before
redistributing them.
