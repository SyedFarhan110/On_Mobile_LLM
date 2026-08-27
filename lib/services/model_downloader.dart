// lib/services/model_downloader.dart
//
// Downloads Qwen2.5-0.5B-Instruct (Q4_K_M quant, ~380MB) from the official
// Hugging Face GGUF repo, once, and caches it in the app's documents
// directory. After this succeeds you can enable Airplane Mode -- everything
// from here on is local.

import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

class ModelDownloader {
  // Official Qwen GGUF repo. Q4_K_M is a good size/quality tradeoff for a
  // 0.5B model on a phone. Swap for q5_k_m or q8_0 if you want higher
  // quality and don't mind a bigger download.
  static const String modelUrl =
      'https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf';

  static const String fileName = 'qwen2.5-0.5b-instruct-q4_k_m.gguf';

  final Dio _dio = Dio();

  /// Throws [WifiRequiredException] if no wifi is available.
  Future<void> ensureWifi() async {
    final results = await Connectivity().checkConnectivity();
    final hasWifi = results.any((r) =>
        r == ConnectivityResult.wifi || r == ConnectivityResult.ethernet);
    if (!hasWifi) {
      throw WifiRequiredException();
    }
  }

  Future<String> get _localPath async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}/$fileName';
  }

  Future<bool> isDownloaded() async {
    final path = await _localPath;
    final file = File(path);
    if (!await file.exists()) return false;
    // Sanity check: a truncated/failed download would be much smaller.
    final size = await file.length();
    return size > 300 * 1024 * 1024; // ~300MB floor for a ~380MB file
  }

  Future<String> localModelPath() => _localPath;

  /// Downloads the model, reporting 0.0-1.0 progress. Safe to call again if
  /// a previous attempt was interrupted -- it just restarts (this demo keeps
  /// things simple; add HTTP range requests yourself for true resume).
  ///
  /// Throws [WifiRequiredException] if wifi is not available.
  Future<String> download({
    required void Function(double progress) onProgress,
  }) async {
    await ensureWifi();

    final path = await _localPath;
    final tmpPath = '$path.part';

    await _dio.download(
      modelUrl,
      tmpPath,
      onReceiveProgress: (received, total) {
        if (total > 0) onProgress(received / total);
      },
    );

    await File(tmpPath).rename(path);
    return path;
  }
}

class WifiRequiredException implements Exception {
  final String message;
  WifiRequiredException()
      : message = 'WiFi is required to download the model. '
            'Please turn on WiFi and try again.';

  @override
  String toString() => message;
}
