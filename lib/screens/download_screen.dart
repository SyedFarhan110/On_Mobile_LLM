import 'package:flutter/material.dart';
import '../services/model_downloader.dart';
import '../services/llama_service.dart';
import 'chat_screen.dart';

class DownloadScreen extends StatefulWidget {
  const DownloadScreen({super.key});

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  final ModelDownloader _downloader = ModelDownloader();
  final LlamaService _llamaService = LlamaService();

  double _downloadProgress = 0;
  String _status = 'Checking for existing model...';
  bool _loadingModel = false;
  String? _error;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _error = null;
      _downloadProgress = 0;
      _retrying = false;
    });

    final already = await _downloader.isDownloaded();
    final path = await _downloader.localModelPath();

    if (!already) {
      setState(() => _status = 'Downloading Qwen2.5-0.5B-Instruct (~380MB)...');
      try {
        await _downloader.download(
          onProgress: (p) => setState(() => _downloadProgress = p),
        );
      } on WifiRequiredException catch (e) {
        if (!mounted) return;
        setState(() {
          _error = e.message;
          _status = 'WiFi required';
        });
        return;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _error = 'Download failed: $e';
          _status = 'Download error';
        });
        return;
      }
    }

    setState(() {
      _loadingModel = true;
      _status = 'Loading model into llama.cpp...';
    });

    try {
      await _llamaService.loadModel(path);
    } catch (e) {
      setState(() => _status = 'Failed to load model: $e');
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => ChatScreen(llamaService: _llamaService)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _error != null ? Icons.wifi_off : Icons.memory,
                size: 56,
                color: _error != null ? Colors.orange : null,
              ),
              const SizedBox(height: 24),
              Text(_status, textAlign: TextAlign.center),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey[600], fontSize: 14),
                ),
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  onPressed: _retrying ? null : _run,
                  icon: _retrying
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                  label: Text(_retrying ? 'Retrying...' : 'Retry'),
                ),
              ],
              const SizedBox(height: 24),
              if (!_loadingModel && _error == null)
                LinearProgressIndicator(
                    value: _downloadProgress == 0 ? null : _downloadProgress),
              if (!_loadingModel && _downloadProgress > 0 && _error == null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      '${(_downloadProgress * 100).toStringAsFixed(0)}%'),
                ),
              if (_error == null) ...[
                const SizedBox(height: 32),
                const Text(
                  'Once this finishes, try Airplane Mode -- everything from '
                  'here runs entirely on-device.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
