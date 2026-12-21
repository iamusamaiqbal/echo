import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

enum EngineStatus { empty, loading, ready, failed }

/// Where models run. On Android the CPU: llama.cpp's default there is the
/// Vulkan GPU path, which on many phone GPUs takes long to start (shaders
/// are compiled and weights copied on every launch) and can crash the app
/// in the driver. On the CPU the model file is memory-mapped, so loading is
/// quick and replies are about as fast. iPhones keep Metal.
ComputeDevice get modelDevice =>
    Platform.isAndroid ? ComputeDevice.cpu : ComputeDevice.auto;

/// CPU threads for writing a reply on Android. Phones have only a few fast
/// cores, and the engine keeps its threads spinning between words, so each
/// thread holds a whole core for as long as Echo writes. Writing is limited
/// by memory speed, not cores: two threads write nearly as fast as four,
/// and leave the fast cores to the app's own drawing (scrolling, the
/// drawer, moving between screens).
int get modelThreads {
  if (!Platform.isAndroid) return 0; // the engine's own choice
  return Platform.numberOfProcessors >= 6 ? 2 : 1;
}

/// CPU threads for reading the prompt on Android: short bursts that do
/// gain from another core.
int get modelBatchThreads {
  if (!Platform.isAndroid) return 0;
  return Platform.numberOfProcessors >= 6 ? 3 : 2;
}

/// Owns the one llama.cpp engine for the whole app and the model loaded in
/// it. llamadart runs inference on a worker isolate, so the UI thread never
/// blocks on token generation.
class Assistant extends ChangeNotifier {
  Assistant({bool Function()? useGpu, this.onGpuTrial}) {
    if (useGpu != null) this.useGpu = useGpu;
  }

  /// Whether to try the phone's GPU (Android; iPhones always use Metal).
  bool Function() useGpu = () => false;

  /// Told when a GPU load starts (true) and ends without crashing (false),
  /// so a load that takes the app down can be undone at the next launch.
  final void Function(bool trying)? onGpuTrial;

  /// Set when the GPU couldn't load the model and Echo went back to the CPU.
  bool gpuFailed = false;

  /// Tokens the model sees at once: system prompt, trimmed history and the
  /// reply. 4K keeps memory and prompt-processing time phone-sized.
  static const int contextSize = 4096;

  // Created on first use, so screens can be built (and screenshotted)
  // without loading the native runtime.
  LlamaEngine? _engineInstance;
  LlamaEngine get _engine => _engineInstance ??= LlamaEngine(LlamaBackend());

  EngineStatus status = EngineStatus.empty;
  String? error;
  String? _loadedPath;
  Future<void>? _loading;

  bool get isReady => status == EngineStatus.ready;

  /// Loads the model file at [path], replacing any model already loaded.
  /// Loading the same file twice is a no-op.
  /// Loads run one at a time: two at once on one engine (the chat opening
  /// while Echo hands a question to a bigger model, say) could crash it.
  Future<void> load(String path) {
    if (_loadedPath == path && status == EngineStatus.ready) {
      return Future<void>.value();
    }
    if (_loadingPath == path && _loading != null) return _loading!;
    final Future<void>? before = _loading;
    _loadingPath = path;
    final Future<void> next = () async {
      if (before != null) await before;
      if (_loadedPath == path && status == EngineStatus.ready) return;
      await _load(path);
    }();
    _loading = next;
    return next.whenComplete(() {
      if (identical(_loading, next)) {
        _loading = null;
        _loadingPath = null;
      }
    });
  }

  String? _loadingPath;

  /// Loads the current model again, e.g. after switching between CPU and GPU.
  Future<void> reload() {
    final String? path = _loadedPath ?? _loadingPath;
    if (path == null) return Future<void>.value();
    _loadedPath = null;
    return load(path);
  }

  Future<void> _load(String path) async {
    status = EngineStatus.loading;
    error = null;
    notifyListeners();
    final bool gpu = Platform.isAndroid && useGpu();
    try {
      if (gpu) onGpuTrial?.call(true);
      try {
        await _setModel(path, gpu ? ComputeDevice.auto : modelDevice);
      } on Exception catch (e) {
        if (!gpu) rethrow;
        // The GPU couldn't take the model: carry on with the CPU.
        debugPrint('GPU load failed, using the CPU: $e');
        gpuFailed = true;
        await _setModel(path, modelDevice);
      } finally {
        if (gpu) onGpuTrial?.call(false);
      }
      _loadedPath = path;
      status = EngineStatus.ready;
    } on Exception catch (e) {
      _loadedPath = null;
      status = EngineStatus.failed;
      error = e is LlamaException ? e.message : e.toString();
    } finally {
      notifyListeners();
    }
  }

  Future<void> _setModel(String path, ComputeDevice device) => _engine.setModel(
    LlamaModel(ModelSource.path(path)),
    params: ModelParams(
      contextSize: contextSize,
      device: device,
      numberOfThreads: modelThreads,
      numberOfThreadsBatch: modelBatchThreads,
    ),
  );

  /// Unloads the model, e.g. before deleting its file.
  Future<void> unload() async {
    await _loading;
    if (_loadedPath == null) return;
    await _engineInstance?.unloadModel();
    _loadedPath = null;
    status = EngineStatus.empty;
    notifyListeners();
  }

  bool isLoaded(String path) => _loadedPath == path && isReady;

  /// Streams a reply to [messages]. Only one reply can run at a time.
  Stream<LlamaCompletionChunk> reply(
    List<LlamaChatMessage> messages, {
    required int maxTokens,
    required double temperature,
    required bool thinking,
    Map<String, dynamic>? responseFormat,
  }) {
    return _engine.create(
      messages,
      // Qwen's recommended sampling for Qwen 3.5: a small top-k and a
      // presence penalty stop small models looping or repeating replies.
      params: GenerationParams(
        maxTokens: maxTokens,
        temp: temperature,
        topK: 20,
        topP: thinking ? 0.95 : 0.8,
        penalty: 1.0,
        presencePenalty: responseFormat == null ? 1.5 : 0.0,
      ),
      enableThinking: thinking,
      responseFormat: responseFormat,
    );
  }

  /// Stops the running reply. The stream then ends normally with the text
  /// generated so far.
  void stop() => _engineInstance?.cancelGeneration();

  /// For screenshots and widget tests: pretend a model is in [s].
  @visibleForTesting
  void debugSetStatus(EngineStatus s, {String? loadedPath}) {
    status = s;
    _loadedPath = loadedPath;
    notifyListeners();
  }

  @override
  void dispose() {
    final LlamaEngine? engine = _engineInstance;
    if (engine != null) {
      engine.cancelGeneration();
      unawaited(engine.dispose());
    }
    super.dispose();
  }
}
