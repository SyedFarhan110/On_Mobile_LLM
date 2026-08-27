# Offline LLM Chat — Flutter + llama.cpp + Qwen2.5-0.5B-Instruct

Downloads a small GGUF model once, then runs 100% on-device via llama.cpp
compiled into the Android app and called through `dart:ffi`. Works in
Airplane Mode after the first successful model load.

## How the pieces fit together

```
Flutter UI (chat_screen.dart)
      │  Stream<String>
Background Isolate (llama_service.dart)
      │  dart:ffi calls (blocking, one per token)
libllama_bridge.so
      │  llama_bridge.cpp  (thin C API: init / start_generation / next_token)
      │  links against
libllama.a + libggml.a   (llama.cpp, built from source via CMake/NDK)
      │  reads
qwen2.5-0.5b-instruct-q4_k_m.gguf   (downloaded to app documents dir)
```

Nothing here uses JNI — Dart calls straight into the native `.so` via FFI.
The C++ layer is intentionally minimal: 5 functions, no structs crossing the
boundary, so the FFI bindings stay simple and don't need `ffigen`.

## 1. Create the Flutter project and overlay these files

```bash
flutter create llm_offline_chat
cd llm_offline_chat
```

Now copy everything from this bundle **into** that folder, overwriting
`pubspec.yaml`, `lib/`, and `android/app/build.gradle`, and adding the new
`android/app/src/main/cpp/` folder and `fetch_llama_cpp.sh`.

```bash
flutter pub get
```

## 2. Pull in llama.cpp source (pinned commit)

```bash
chmod +x fetch_llama_cpp.sh
./fetch_llama_cpp.sh b6300   # or whatever recent tag you prefer
```

This clones `https://github.com/ggml-org/llama.cpp` (MIT licensed) into
`android/app/src/main/cpp/llama.cpp/`. It's git-ignored on purpose — you
control the exact pinned version rather than depending on Gradle to fetch
it implicitly.

**If the native build fails to compile after cloning a newer tag:** open
`android/app/src/main/cpp/llama.cpp/examples/simple-chat/simple-chat.cpp` in
the tag you pinned and diff its function calls against
`llama_bridge.cpp`. llama.cpp's public API is fairly stable but does get
renamed occasionally (e.g. `llama_new_context_with_model` →
`llama_init_from_model`, `llama_free_model` → `llama_model_free`). The
*shape* of the pipeline (load model → create context → tokenize → decode
loop → sample) has been consistent for a long time.

## 3. Add the INTERNET permission

Add this line to `android/app/src/main/AndroidManifest.xml` (inside the
`<manifest>` tag, above `<application>`) — it's only needed for the
one-time model download:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
```

## 4. Build and run

```bash
flutter run --release
```

First launch: downloads the ~380MB `.gguf` file (needs internet + a few
minutes depending on connection), then loads it into llama.cpp (a couple
seconds). After that, turn on Airplane Mode and keep chatting — the model
never touches the network again.

Use `--release` rather than debug: NDK debug builds of ggml are noticeably
slower, and CPU inference on a 0.5B model is still fast enough in release
mode to feel snappy on a mid-range phone.

## Tuning

- **Speed vs quality**: `model_downloader.dart` points at `q4_k_m`. Swap the
  URL for `q5_k_m` or `q8_0` (same HF repo) for better quality at the cost
  of size and a bit of speed.
- **Threads**: `llama_service.dart`'s `_LoadCmd` defaults to `nThreads: 4`.
  Match this to your target phone's performance-core count.
- **Context window**: `nCtx: 2048` is plenty for a chat demo. Raising it
  increases the KV-cache memory footprint linearly.
- **GPU offload**: `n_gpu_layers` is hardcoded to `0` (CPU only) in
  `llama_service.dart`'s call to `bindings.init(...)`. llama.cpp does
  support Vulkan/OpenCL backends on Android, but that's a separate,
  more involved CMake configuration — CPU-only is the reliable starting
  point.

## Why a thin C bridge instead of binding llama.cpp's API directly?

llama.cpp's public C API (`llama.h`) is very capable but leans on structs
(`llama_batch`, `llama_model_params`, sampler chains) that are awkward and
error-prone to lay out by hand in Dart FFI. Wrapping it in ~5 functions that
only take/return primitives and C strings means the Dart side
(`llama_bindings.dart`) stays trivial and there's a single, obvious place
(`llama_bridge.cpp`) to fix if the underlying API shifts.

## Why generation runs in a background Isolate

Each call into native code that runs a ggml forward pass blocks the calling
thread for tens of milliseconds. If that happened on Flutter's main
isolate, the UI would freeze mid-generation. `llama_service.dart` spawns a
dedicated worker isolate that owns the native session and streams decoded
token pieces back over a `SendPort`, so the UI isolate is always free to
animate/scroll while generation happens elsewhere.

## Known limitations of this starter

- iOS isn't wired up (Android-only `DynamicLibrary.open` in
  `llama_bindings.dart`). Porting means building llama.cpp as an XCFramework
  and linking it into the Runner Xcode project — the Dart/FFI layer above
  it barely changes.
- The downloader restarts from scratch if interrupted rather than resuming
  via HTTP range requests — fine for a demo, worth hardening for production.
- No sliding-window/context-truncation once you exceed `n_ctx` — long
  conversations will eventually hit the ceiling and `next_token` will just
  stop. Add a summarization or truncation strategy for anything beyond a
  demo.
