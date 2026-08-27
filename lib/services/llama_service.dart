// lib/services/llama_service.dart
//
// Runs the whole llama.cpp session inside a background Isolate so that:
//   1) loading a ~400MB model doesn't freeze the UI thread
//   2) each token-generation FFI call (which blocks while ggml runs) doesn't
//      block Flutter's event loop / animations
//
// The main isolate talks to this one purely with messages (strings, enums,
// doubles) -- no Pointer objects cross the boundary, which keeps things
// simple and safe.

import 'dart:async';
import 'dart:isolate';
import 'dart:ffi';
import 'package:ffi/ffi.dart';

import '../ffi/llama_bindings.dart';

// ---- Messages: main isolate -> worker isolate ------------------------------

class _LoadCmd {
  final String modelPath;
  final int nCtx;
  final int nThreads;
  _LoadCmd(this.modelPath, {this.nCtx = 2048, this.nThreads = 4});
}

class _GenerateCmd {
  final String systemPrompt;
  final String userPrompt;
  final double temperature;
  final double topP;
  final int topK;
  _GenerateCmd(this.systemPrompt, this.userPrompt,
      {this.temperature = 0.7, this.topP = 0.9, this.topK = 40});
}

class _ResetCmd {}

class _DisposeCmd {}

// ---- Messages: worker isolate -> main isolate ------------------------------

class LlamaReady {}

class LlamaLoadError {
  final String message;
  LlamaLoadError(this.message);
}

/// One streamed piece of text.
class LlamaToken {
  final String text;
  LlamaToken(this.text);
}

/// Sent once generation for a turn has finished.
class LlamaDone {}

// ---- Public API -------------------------------------------------------------

class LlamaService {
  Isolate? _isolate;
  SendPort? _toWorker;
  final ReceivePort _fromWorker = ReceivePort();
  StreamController<Object>? _eventsController;

  bool get isLoaded => _toWorker != null;

  /// Boots the worker isolate and loads the model. Completes once the model
  /// is ready to generate (or throws if loading failed).
  Future<void> loadModel(String modelPath) async {
    final readyCompleter = Completer<void>();
    _eventsController = StreamController<Object>.broadcast();

    _isolate = await Isolate.spawn(_workerMain, _fromWorker.sendPort);

    late final StreamSubscription sub;
    sub = _fromWorker.listen((message) {
      if (message is SendPort) {
        _toWorker = message;
        _toWorker!.send(_LoadCmd(modelPath));
      } else if (message is LlamaReady) {
        if (!readyCompleter.isCompleted) readyCompleter.complete();
      } else if (message is LlamaLoadError) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(Exception(message.message));
        }
      } else {
        // Token / Done events during generation.
        _eventsController?.add(message);
      }
    });

    await readyCompleter.future;
  }

  /// Streams response text piece-by-piece for one chat turn.
  Stream<String> generate(
    String userPrompt, {
    String systemPrompt = 'You are a helpful, concise assistant.',
    double temperature = 0.7,
    double topP = 0.9,
    int topK = 40,
  }) {
    if (_toWorker == null) {
      throw StateError('Model not loaded yet -- call loadModel() first.');
    }

    final controller = StreamController<String>();
    late final StreamSubscription sub;

    sub = _eventsController!.stream.listen((event) {
      if (event is LlamaToken) {
        controller.add(event.text);
      } else if (event is LlamaDone) {
        controller.close();
        sub.cancel();
      }
    });

    _toWorker!.send(_GenerateCmd(
      systemPrompt,
      userPrompt,
      temperature: temperature,
      topP: topP,
      topK: topK,
    ));

    return controller.stream;
  }

  void resetConversation() {
    _toWorker?.send(_ResetCmd());
  }

  void dispose() {
    _toWorker?.send(_DisposeCmd());
    _isolate?.kill(priority: Isolate.immediate);
    _eventsController?.close();
    _fromWorker.close();
  }
}

// ---- Worker isolate entry point ---------------------------------------------
//
// Everything below runs on the background isolate. It owns the native
// session handle and is the ONLY place that touches raw FFI Pointers.

void _workerMain(SendPort mainSendPort) {
  final commandPort = ReceivePort();
  mainSendPort.send(commandPort.sendPort);

  Pointer? session;
  final bindings = LlamaBindings.instance;

  commandPort.listen((message) {
    if (message is _LoadCmd) {
      final pathPtr = message.modelPath.toNativeUtf8();
      try {
        final handle = bindings.init(pathPtr, message.nCtx, message.nThreads, 0);
        if (handle.address == 0) {
          mainSendPort.send(LlamaLoadError(
              'llama_bridge_init returned NULL -- check the model path and '
              'that the .gguf file is a valid, fully-downloaded GGUF.'));
          return;
        }
        session = handle;
        mainSendPort.send(LlamaReady());
      } catch (e) {
        mainSendPort.send(LlamaLoadError(e.toString()));
      } finally {
        malloc.free(pathPtr);
      }
    } else if (message is _GenerateCmd) {
      final s = session;
      if (s == null) {
        mainSendPort.send(LlamaDone());
        return;
      }
      final sysPtr = message.systemPrompt.toNativeUtf8();
      final userPtr = message.userPrompt.toNativeUtf8();
      try {
        final rc = bindings.startGeneration(
          s,
          sysPtr,
          userPtr,
          message.temperature,
          message.topP,
          message.topK,
        );
        if (rc != 0) {
          mainSendPort.send(LlamaToken('[error starting generation: rc=$rc]'));
          mainSendPort.send(LlamaDone());
          return;
        }

        // Blocking loop: each call to nextToken() runs one forward pass.
        // This isolate is dedicated to that, so it's fine for it to block.
        while (true) {
          final piecePtr = bindings.nextToken(s);
          if (piecePtr.address == 0) break;
          final text = piecePtr.toDartString();
          bindings.freeString(piecePtr);
          mainSendPort.send(LlamaToken(text));
        }
      } finally {
        malloc.free(sysPtr);
        malloc.free(userPtr);
        mainSendPort.send(LlamaDone());
      }
    } else if (message is _ResetCmd) {
      final s = session;
      if (s != null) bindings.reset(s);
    } else if (message is _DisposeCmd) {
      final s = session;
      if (s != null) bindings.freeSession(s);
      commandPort.close();
    }
  });
}
