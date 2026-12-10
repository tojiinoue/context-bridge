# Third-party components

- whisper.cpp v1.9.6: https://github.com/ggml-org/whisper.cpp/tree/v1.9.6 — MIT. Official release commit `96ec4d9823e9d0211944172da35f9f29134af990`, with its vendored ggml 1.0.0. Static whisper-cli binary built locally with Accelerate and embedded Metal sources. Full license bundled as `Contents/Resources/whisper-LICENSE.txt`.
- Whisper small multilingual weights: https://huggingface.co/ggerganov/whisper.cpp — converted model from OpenAI Whisper, MIT. File `ggml-small.bin`, SHA-1 `55356645c2b361a969dfd0ef2c5a50d530afd8d5` matches whisper.cpp v1.9.6/models/README.md. SHA-256 `1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b`. OpenAI license is bundled as `Contents/Resources/Whisper-model-LICENSE.txt`. Model size is a quality/performance choice, not an engine security version.
- ffmpeg: used only for development test fixtures. Version 0.2.1 removes this runtime dependency; audio conversion uses Apple's AVAudioConverter. No ffmpeg binary is redistributed.
- Meeting Transcriber: https://github.com/pasrom/meeting-transcriber/blob/0a79bbe23c92f7ef5fd909862f4a9b2ddeec10dd/app/MeetingTranscriber/Sources/PowerAssertionDetector.swift — reference for known native-app / WebRTC power-assertion patterns and avoiding Teams idle-window false positives. This app is an independent implementation, not a fork of Meeting Transcriber.
- WatchRecorder/watch-mcp: https://github.com/Takinggg/watch-mcp — interaction reference for a small floating recorder and copying a local-material prompt into an existing AI client. Its code is not linked into this app.
- Apple system frameworks: AppKit, ScreenCaptureKit, AVFoundation, CoreMedia, IOKit, VideoToolbox via system encoders.

This is an experimental public preview. The app is ad-hoc signed, not Developer ID signed or notarized.

## Dependency review — 2026-12-08

- **whisper.cpp:** updated from 1.7.6 to latest stable 1.9.6. [CVE-2026-110810](https://github.com/advisories/GHSA-v488-xqq5-cf9f) describes an out-of-bounds read in model loading, fixed in 1.9.5. The 1.9.6 source contains the `ttype` validation from upstream fix `60c0be6ac8fa71b1a2ae2dd938a31a34a508e774`. This app uses a bundled model; it does not offer remote model uploads. This review is not a guarantee that all vulnerabilities have been found.
- **Apple tools/frameworks:** Command Line Tools 27.2, Apple Swift 6.4.2, SDK 27.2; host macOS 27.2.1. Apple's `softwareupdate --list` reported no available updates. The [separate Swift.org 6.4.3 toolchain](https://forums.swift.org/t/announcing-swift-6-4-3/90941) exists but is not installed; this release uses the tested Apple toolchain and SDK pair. Swift 5 is the source language mode, not the installed compiler version.
- **CMake:** development-only 4.5.1, matching the [current official release](https://cmake.org/download/). Not shipped in the app.
- **Whisper model:** unchanged upstream small-model checksum; no model replacement is required for this engine update.
- **Reference projects:** Meeting Transcriber and watch-mcp are design/code-reading references, not runtime dependencies. No installed version to update in this app.
- **Other development utilities:** Python and ffmpeg are not shipped. This task does not update unrelated system-wide packages.

Prefer current stable releases, review security advisories and compatibility before adoption, then pin the tested release/commit and retain its provenance. Review dependencies for each distribution build; prioritize applicable security fixes. Do not silently track `main` or nightly builds. No scheduled monitoring or automatic updater is installed.

## Reproducing the 1.9.6 engine build

Source: `https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/96ec4d9823e9d0211944172da35f9f29134af990`.
Downloaded archive SHA-256: `4d46e659151f31535b3947e322a58b0c604d3cbe93dfb284294e989a19d25ad7` (locally recorded checksum, not a separate upstream signature).

From the repository root:

```sh
cmake \
  -S .build/native-runtime/whisper.cpp-96ec4d9823e9d0211944172da35f9f29134af990 \
  -B .build/native-runtime/whisper-build-1.9.6 \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF \
  -DGGML_CPU_ARM_ARCH=armv8.2-a+fp16+dotprod -DGGML_OPENMP=OFF -DGGML_RPC=OFF \
  -DWHISPER_BUILD_IS_DEV=OFF -DWHISPER_BUILD_TESTS=OFF \
  -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF
cmake --build .build/native-runtime/whisper-build-1.9.6 --target whisper-cli --parallel 4
```
