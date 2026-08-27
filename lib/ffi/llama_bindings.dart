// lib/ffi/llama_bindings.dart
//
// Raw dart:ffi bindings to libllama_bridge.so. These signatures must match
// llama_bridge.h exactly. Kept in one file so it's obvious what the native
// surface area is.

import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

// --- Native C signatures ----------------------------------------------------

typedef _InitNative = Pointer Function(
  Pointer<Utf8> modelPath,
  Int32 nCtx,
  Int32 nThreads,
  Int32 nGpuLayers,
);
typedef _InitDart = Pointer Function(
  Pointer<Utf8> modelPath,
  int nCtx,
  int nThreads,
  int nGpuLayers,
);

typedef _StartGenNative = Int32 Function(
  Pointer session,
  Pointer<Utf8> systemPrompt,
  Pointer<Utf8> userPrompt,
  Float temperature,
  Float topP,
  Int32 topK,
);
typedef _StartGenDart = int Function(
  Pointer session,
  Pointer<Utf8> systemPrompt,
  Pointer<Utf8> userPrompt,
  double temperature,
  double topP,
  int topK,
);

typedef _NextTokenNative = Pointer<Utf8> Function(Pointer session);
typedef _NextTokenDart = Pointer<Utf8> Function(Pointer session);

typedef _FreeStringNative = Void Function(Pointer<Utf8> str);
typedef _FreeStringDart = void Function(Pointer<Utf8> str);

typedef _ResetNative = Void Function(Pointer session);
typedef _ResetDart = void Function(Pointer session);

typedef _FreeNative = Void Function(Pointer session);
typedef _FreeDart = void Function(Pointer session);

// --- Bindings wrapper --------------------------------------------------------

class LlamaBindings {
  LlamaBindings._(this._lib)
      : init = _lib.lookupFunction<_InitNative, _InitDart>('llama_bridge_init'),
        startGeneration = _lib
            .lookupFunction<_StartGenNative, _StartGenDart>('llama_bridge_start_generation'),
        nextToken =
            _lib.lookupFunction<_NextTokenNative, _NextTokenDart>('llama_bridge_next_token'),
        freeString =
            _lib.lookupFunction<_FreeStringNative, _FreeStringDart>('llama_bridge_free_string'),
        reset = _lib.lookupFunction<_ResetNative, _ResetDart>('llama_bridge_reset'),
        freeSession = _lib.lookupFunction<_FreeNative, _FreeDart>('llama_bridge_free');

  final DynamicLibrary _lib;
  final _InitDart init;
  final _StartGenDart startGeneration;
  final _NextTokenDart nextToken;
  final _FreeStringDart freeString;
  final _ResetDart reset;
  final _FreeDart freeSession;

  static LlamaBindings? _instance;

  static LlamaBindings get instance {
    return _instance ??= LlamaBindings._(_open());
  }

  static DynamicLibrary _open() {
    if (Platform.isAndroid) {
      // Matches `add_library(llama_bridge SHARED ...)` in CMakeLists.txt.
      return DynamicLibrary.open('libllama_bridge.so');
    }
    throw UnsupportedError(
      'This demo is wired up for Android only. iOS needs the .so swapped '
      'for a static XCFramework built the same way -- see README.md.',
    );
  }
}
