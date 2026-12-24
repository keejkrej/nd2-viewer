# AGENTS.md

## Blood viewer

- The Blood microscopy viewer focuses on visualization and export. Start with `viewer/main.blood` and `package.blood`. Keep the Nikon SDK and libCZI adapters in `native/`. Follow the [UI guide](docs/blood-design.md) for color tokens, controls and layout.
- Keep the Nikon SDK outside the checkout. Set `ND2SDK_ROOT` to an absolute path to override both build discovery and the bundled reader. The default build searches `~/Documents` on macOS and Linux or `%ProgramFiles%\nd2readsdk-shared` on Windows. Use `--external-sdk` or `-ExternalSdk` to work without staging Nikon libraries.
- Use `./scripts/build-blood.sh --dev --test` on Apple Silicon or Linux, or `./scripts/build-blood.ps1 -Dev -Test` in x64 PowerShell 7 on Windows. The scripts resolve the pinned compiler, build the bridge and prepare the native test runtime. Avoid concurrent builds sharing `build-blood/`.
- For an optimized build with the optional public-data and FFmpeg tests, run `samples="$(python3 scripts/fetch-blood-samples.py)"` then `ND2_TEST_SAMPLES="$samples" ND2_TEST_FFMPEG=1 ./scripts/build-blood.sh --test`. Use `python3 tests/blood/smoke.py` and `python3 tests/blood/reader_cases.py` for end-to-end checks. See [README.md](README.md) and [the sample guide](tests/blood/README.md).
- For packages that include the Nikon runtime, use `./scripts/package-blood.sh` or `./scripts/package-blood.ps1 -IncludeNikonRuntime` after a complete optimized build with the SDK. Check the extracted viewer against the [public samples](tests/blood/README.md) with `--bundled-sdk`. Keep Nikon SDK files out of Git and SDK headers and installers out of app packages.
- The native CMake project also provides an optional [metadata query tool](README.md#raw-metadata). Build it explicitly when changing or checking raw vendor metadata.
