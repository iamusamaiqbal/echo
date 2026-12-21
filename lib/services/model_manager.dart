import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

import 'catalog.dart';
import 'system_downloads.dart';

/// Downloads, lists and deletes the catalog's models.
///
/// Models live in the app *support* directory, not the cache directory: the
/// OS may clear caches when storage runs low, and losing a 2 GB model to that
/// would be a terrible surprise. llamadart's download manager resumes an
/// interrupted download from its `.part` file and retries transient errors.
class ModelManager extends ChangeNotifier implements ModelShelf {
  ModelManager._(this._downloads, this._dir, this._fetcher)
    : _controller = ModelDownloadController(manager: _downloads) {
    _snapshotSub = _controller.snapshots.listen(_onSnapshot);
  }

  static Future<ModelManager> create() async {
    final Directory support = await getApplicationSupportDirectory();
    return inDirectory(
      '${support.path}${Platform.pathSeparator}models',
      fetcher: systemDownloadsAvailable ? SystemModelFetcher() : null,
    );
  }

  /// [fetcher] downloads through the phone's background transfer service;
  /// without it, Echo downloads in-app.
  static Future<ModelManager> inDirectory(
    String dir, {
    ModelFetcher? fetcher,
  }) async {
    final ModelManager manager = ModelManager._(
      DefaultModelDownloadManager.appPrivate(cacheDirectory: dir),
      dir,
      fetcher,
    );
    await manager.refresh();
    await manager._resumeSystemDownloads();
    return manager;
  }

  final String _dir;
  ModelFetcher? _fetcher;
  ModelInfo? _current;

  /// Whether downloads carry on with Echo closed.
  bool get continuesInBackground => _fetcher != null;

  /// The running download is held until the internet is back.
  bool offline = false;

  String get _systemDir => '$_dir${Platform.pathSeparator}system';
  File _marker(String id) => File('$_systemDir${Platform.pathSeparator}$id.ok');
  File _systemFile(String id) =>
      File('$_systemDir${Platform.pathSeparator}$id.gguf');

  /// Picks up downloads that finished, or are still going, from when Echo
  /// was closed.
  Future<void> _resumeSystemDownloads() async {
    final ModelFetcher? f = _fetcher;
    if (f == null) return;
    try {
      final Map<String, String> finished = await f.start();
      for (final MapEntry<String, String> e in finished.entries) {
        if (_installed.containsKey(e.key)) continue;
        await _markInstalled(e.key, e.value);
      }
      for (final String id in await f.running()) {
        final ModelInfo? m = _byId(id);
        if (m != null && !isInstalled(id)) {
          unawaited(download(m));
          break;
        }
      }
    } on Exception catch (e) {
      debugPrint('Background downloads unavailable, using in-app: $e');
      _fetcher = null;
    }
    notifyListeners();
  }

  static ModelInfo? _byId(String id) {
    for (final ModelInfo m in <ModelInfo>[...modelCatalog, ...helperModels]) {
      if (m.id == id) return m;
    }
    return null;
  }

  Future<void> _markInstalled(String id, String path) async {
    _installed[id] = path;
    try {
      await _marker(id).parent.create(recursive: true);
      await _marker(id).writeAsString(path);
    } on FileSystemException catch (e) {
      debugPrint('Could not mark $id installed: $e');
    }
  }

  final ModelDownloadManager _downloads;
  final ModelDownloadController _controller;
  late final StreamSubscription<ModelDownloadTaskSnapshot> _snapshotSub;

  final Map<String, String> _installed = <String, String>{};

  /// The model being downloaded, if any. One download at a time.
  String? downloadingId;

  /// The model whose last download failed, with [snapshot] saying why.
  String? failedId;
  ModelDownloadTaskSnapshot snapshot = const ModelDownloadTaskSnapshot.idle();

  /// Smoothed download speed in bytes per second, or null before it is known.
  double? bytesPerSecond;
  DateTime? _lastSampleAt;
  int _lastSampleBytes = 0;

  bool isInstalled(String id) => _installed.containsKey(id);
  @override
  String? pathFor(String id) => _installed[id];
  bool get hasAnyModel => installedModels.isNotEmpty;
  @override
  List<ModelInfo> get installedModels =>
      modelCatalog.where((ModelInfo m) => isInstalled(m.id)).toList();

  /// Time left for the running download, when speed and size are known.
  Duration? get timeLeft {
    final ModelDownloadProgress? p = snapshot.progress;
    final double? speed = bytesPerSecond;
    if (p == null || p.totalBytes == null || speed == null || speed < 1) {
      return null;
    }
    return Duration(
      seconds: ((p.totalBytes! - p.receivedBytes) / speed).round(),
    );
  }

  static String _cacheKey(ModelInfo m) => ModelSource.parse(m.uri).cacheKey;

  void _onSnapshot(ModelDownloadTaskSnapshot s) {
    snapshot = s;
    final ModelDownloadProgress? p = s.progress;
    if (p != null && s.stage == ModelDownloadTaskStage.downloading) {
      final DateTime now = DateTime.now();
      final DateTime? last = _lastSampleAt;
      if (last == null) {
        _lastSampleAt = now;
        _lastSampleBytes = p.receivedBytes;
      } else {
        final int ms = now.difference(last).inMilliseconds;
        if (ms >= 500) {
          final double instant =
              (p.receivedBytes - _lastSampleBytes) * 1000 / ms;
          // Smoothed, so "time left" doesn't jump around.
          bytesPerSecond = bytesPerSecond == null
              ? instant
              : bytesPerSecond! * 0.7 + instant * 0.3;
          _lastSampleAt = now;
          _lastSampleBytes = p.receivedBytes;
        }
      }
    }
    notifyListeners();
  }

  Future<void> refresh() async {
    _installed.clear();
    for (final ModelInfo m in <ModelInfo>[...modelCatalog, ...helperModels]) {
      final ModelCacheEntry? entry = await _downloads.get(_cacheKey(m));
      if (entry != null && File(entry.filePath).existsSync()) {
        _installed[m.id] = entry.filePath;
      } else if (_marker(m.id).existsSync() && _systemFile(m.id).existsSync()) {
        // Downloaded by the system; the path is rebuilt because the app's
        // folder can move between launches on iOS.
        _installed[m.id] = _systemFile(m.id).path;
      }
    }
    notifyListeners();
  }

  /// True while a download that failed for lack of internet waits for the
  /// connection to come back, then continues by itself.
  bool waitingForNetwork = false;
  Timer? _waitTimer;

  /// Why the last download failed, in words for people.
  String? get failureMessage =>
      failedId == null ? null : friendlyDownloadError(snapshot.errorMessage);

  /// Downloads [model]. Returns true when it is ready to load, false when the
  /// download was cancelled or failed (see [failureMessage]). A download
  /// that fails because there is no internet waits for the connection and
  /// continues where it stopped.
  Future<bool> download(ModelInfo model) async {
    _stopWaiting();
    final bool ok = await _download(model);
    if (!ok && failedId == model.id && isNetworkError(snapshot.errorMessage)) {
      _waitForNetwork(model);
    }
    return ok;
  }

  /// Waits while [model] is downloading or waiting for the internet, and
  /// says whether it ended up installed.
  Future<bool> settled(ModelInfo model) async {
    while (downloadingId == model.id ||
        (waitingForNetwork && failedId == model.id)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return isInstalled(model.id);
  }

  void _waitForNetwork(ModelInfo model) {
    waitingForNetwork = true;
    notifyListeners();
    final DateTime giveUp = DateTime.now().add(const Duration(minutes: 30));
    _waitTimer = Timer.periodic(const Duration(seconds: 5), (Timer t) async {
      if (DateTime.now().isAfter(giveUp)) {
        _stopWaiting();
        return;
      }
      if (!await _canReach(model.uri) || _waitTimer != t) return;
      _stopWaiting();
      await download(model);
    });
  }

  void _stopWaiting() {
    _waitTimer?.cancel();
    _waitTimer = null;
    if (waitingForNetwork) {
      waitingForNetwork = false;
      notifyListeners();
    }
  }

  static Future<bool> _canReach(String uri) async {
    final String host = uri.startsWith('hf://')
        ? 'huggingface.co'
        : Uri.tryParse(uri)?.host ?? 'huggingface.co';
    try {
      final List<InternetAddress> a = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 4));
      return a.isNotEmpty;
    } on Exception {
      return false;
    }
  }

  Future<bool> _download(ModelInfo model) async {
    if (downloadingId != null) return false;
    downloadingId = model.id;
    _current = model;
    failedId = null;
    offline = false;
    bytesPerSecond = null;
    _lastSampleAt = null;
    notifyListeners();
    if (_fetcher != null) {
      final bool? done = await _systemDownload(model);
      if (done != null) return done;
      // The system service failed to start: download in-app instead.
      downloadingId = model.id;
      notifyListeners();
    }
    try {
      final ModelCacheEntry entry = await _controller.start(
        ModelSource.parse(model.uri),
      );
      _installed[model.id] = entry.filePath;
      return true;
    } on Exception catch (e) {
      debugPrint('Download of ${model.id} ended: $e');
      if (snapshot.stage == ModelDownloadTaskStage.failed) failedId = model.id;
      return false;
    } finally {
      downloadingId = null;
      notifyListeners();
    }
  }

  /// Downloads [model] through the system service. Null when the service
  /// couldn't be used.
  Future<bool?> _systemDownload(ModelInfo model) async {
    snapshot = const ModelDownloadTaskSnapshot(
      stage: ModelDownloadTaskStage.resolving,
    );
    try {
      final FetchResult r = await _fetcher!.fetch(model, (FetchUpdate u) {
        snapshot = ModelDownloadTaskSnapshot(
          stage: ModelDownloadTaskStage.downloading,
          progress: ModelDownloadProgress(
            receivedBytes: u.received,
            totalBytes: u.total,
          ),
        );
        if (u.bytesPerSecond != null) {
          bytesPerSecond = bytesPerSecond == null
              ? u.bytesPerSecond
              : bytesPerSecond! * 0.7 + u.bytesPerSecond! * 0.3;
        }
        offline = u.offline;
        notifyListeners();
      });
      if (r.path != null) {
        await _markInstalled(model.id, r.path!);
        snapshot = const ModelDownloadTaskSnapshot(
          stage: ModelDownloadTaskStage.ready,
        );
        return true;
      }
      if (r.canceled) {
        snapshot = const ModelDownloadTaskSnapshot.idle();
        return false;
      }
      snapshot = ModelDownloadTaskSnapshot(
        stage: ModelDownloadTaskStage.failed,
        errorMessage: r.error,
      );
      failedId = model.id;
      return false;
    } on Exception catch (e) {
      debugPrint('System download unavailable, using in-app: $e');
      _fetcher = null;
      return null;
    } finally {
      offline = false;
      downloadingId = null;
      notifyListeners();
    }
  }

  void cancelDownload() {
    _stopWaiting();
    final ModelInfo? m = _current;
    if (_fetcher != null && m != null && downloadingId == m.id) {
      unawaited(_fetcher!.cancel(m));
    }
    _controller.cancel();
  }

  Future<void> delete(ModelInfo model) async {
    final ModelCacheEntry? entry = await _downloads.get(_cacheKey(model));
    if (entry != null) await _downloads.remove(entry.cacheKey);
    for (final File f in <File>[_systemFile(model.id), _marker(model.id)]) {
      if (await f.exists()) await f.delete();
    }
    _installed.remove(model.id);
    notifyListeners();
  }

  /// For screenshots and widget tests: pretend [id] is installed.
  @visibleForTesting
  void debugMarkInstalled(String id) {
    _installed[id] = '/debug/$id.gguf';
    notifyListeners();
  }

  /// For screenshots and widget tests: pretend [id] is downloading.
  @visibleForTesting
  void debugShowDownload(String id, int received, int total, double speed) {
    downloadingId = id;
    bytesPerSecond = speed;
    snapshot = ModelDownloadTaskSnapshot(
      stage: ModelDownloadTaskStage.downloading,
      progress: ModelDownloadProgress(
        receivedBytes: received,
        totalBytes: total,
      ),
    );
    notifyListeners();
  }

  /// For screenshots and widget tests: pretend [id] failed with [error].
  @visibleForTesting
  void debugShowFailure(String id, String error, {bool waiting = false}) {
    failedId = id;
    waitingForNetwork = waiting;
    snapshot = ModelDownloadTaskSnapshot(
      stage: ModelDownloadTaskStage.failed,
      errorMessage: error,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _waitTimer?.cancel();
    unawaited(_snapshotSub.cancel());
    unawaited(_controller.dispose());
    super.dispose();
  }
}

/// Whether a download error means the phone couldn't reach the internet.
bool isNetworkError(String? raw) => RegExp(
  r'Failed host lookup|SocketException|Network is unreachable|'
  r'No address associated|Connection (refused|reset|closed|timed out)|'
  r'HandshakeException|TimeoutException|Software caused connection abort',
  caseSensitive: false,
).hasMatch(raw ?? '');

/// A download error in words for people, instead of the exception text.
String friendlyDownloadError(String? raw) {
  final String r = raw ?? '';
  if (RegExp(
    r'Failed host lookup|No address associated',
    caseSensitive: false,
  ).hasMatch(r)) {
    return "Can't reach huggingface.co. Check that Wi-Fi or mobile data is "
        'on. If it is, a VPN, Private DNS or ad blocker may be blocking it. '
        'Echo will continue by itself when the connection is back.';
  }
  if (isNetworkError(r)) {
    return 'The connection dropped. Echo will continue where it stopped '
        'when the internet is back.';
  }
  if (RegExp(r'No space|ENOSPC|disk full', caseSensitive: false).hasMatch(r)) {
    return 'Not enough storage on the phone. Free up some space and try '
        'again.';
  }
  if (RegExp(r'\b(401|403|404)\b').hasMatch(r)) {
    return "The model file couldn't be found. Try again later, or choose "
        'another model.';
  }
  return 'The download stopped. Tap Try again: it continues where it '
      'stopped.';
}
