# AGENTS.md

## Blood viewer

- The Blood microscopy viewer focuses on visualization and export. Start with `viewer/main.blood` and `package.blood`. Keep the Nikon SDK and libCZI adapters in `native/`. The shared SDK is external. Set `ND2SDK_ROOT` to override discovery under `~/Documents`.
- On Apple Silicon, use `./scripts/build-blood.sh --dev --test` for development. The script resolves the pinned compiler, builds the bridge and prepares the native test runtime. Build outputs live in `build-blood/`. Avoid concurrent builds that share this directory.
- For an optimized build with the optional public-data and FFmpeg tests, run `samples="$(python3 scripts/fetch-blood-samples.py)"` then `ND2_TEST_SAMPLES="$samples" ND2_TEST_FFMPEG=1 ./scripts/build-blood.sh --test`. Use `python3 tests/blood/smoke.py` and `python3 tests/blood/reader_cases.py` for end-to-end checks. See [README.md](README.md) and [the sample guide](tests/blood/README.md).
- Use `./scripts/package-blood.sh` after a complete build. On macOS this produces `build-blood/nd2-viewer.app`.
- The native CMake project also provides an optional [metadata query tool](README.md#raw-metadata). Build it explicitly when changing or checking raw vendor metadata.
