import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';

import 'catalog.dart';

// Models are big (0.5 to 2.7 GB), so they are downloaded by the phone's own
// background transfer service rather than inside Echo: on Android the
// download keeps going with Echo closed and shows a progress notification;
// on iPhone it continues in the background. The service waits for the
// internet when the connection drops and resumes where it stopped.

/// How far a download has got.
class FetchUpdate {
  const FetchUpdate({
    this.received = 0,
    this.total,
    this.bytesPerSecond,
    this.timeLeft,
    this.offline = false,
  });

  final int received;
  final int? total;
  final double? bytesPerSecond;
  final Duration? timeLeft;

  /// Held until the internet is back.
  final bool offline;
}

/// How a download ended: [path] on success, else [error] (null when it
/// was cancelled).
class FetchResult {
  const FetchResult.done(String this.path) : error = null, canceled = false;
  const FetchResult.failed(String this.error) : path = null, canceled = false;
  const FetchResult.canceled() : path = null, error = null, canceled = true;

  final String? path;
  final String? error;
  final bool canceled;
}

/// Downloads model files. [SystemModelFetcher] uses the phone's background
/// transfer service; tests use a fake.
abstract class ModelFetcher {
  /// Starts tracking. Returns the models whose download finished while
  /// Echo was closed, with their files.
  Future<Map<String, String>> start();

  /// Models still downloading from an earlier run of the app.
  Future<List<String>> running();

  /// Downloads [model] (or follows its download already under way),
  /// reporting progress to [onUpdate].
  Future<FetchResult> fetch(
    ModelInfo model,
    void Function(FetchUpdate) onUpdate,
  );

  Future<void> cancel(ModelInfo model);
}

/// The https address of an "hf://owner/repo/path/file.gguf" model.
String downloadUrl(String uri) {
  if (!uri.startsWith('hf://')) return uri;
  final List<String> parts = uri.substring(5).split('/');
  final String repo = '${parts[0]}/${parts[1]}';
  final String file = parts.skip(2).join('/');
  return 'https://huggingface.co/$repo/resolve/main/$file';
}

/// Whether [file] is a whole model: it starts with the GGUF signature and,
/// when the size is known, has every byte.
Future<bool> isCompleteModel(File file, {int? expectedBytes}) async {
  if (!await file.exists()) return false;
  final int length = await file.length();
  if (length < 1024) return false;
  if (expectedBytes != null && expectedBytes > 0 && length != expectedBytes) {
    return false;
  }
  final RandomAccessFile f = await file.open();
  try {
    final List<int> head = await f.read(4);
    return String.fromCharCodes(head) == 'GGUF';
  } finally {
    await f.close();
  }
}

class SystemModelFetcher implements ModelFetcher {
  static const String group = 'models';
  final FileDownloader _d = FileDownloader();
  final Map<String, int> _sizes = <String, int>{};

  static String _taskId(ModelInfo m) => 'model-${m.id}';

  DownloadTask _task(ModelInfo m, {required bool notify}) => DownloadTask(
    taskId: _taskId(m),
    url: downloadUrl(m.uri),
    filename: '${m.id}.gguf',
    directory: 'models/system',
    baseDirectory: BaseDirectory.applicationSupport,
    group: group,
    displayName: m.name,
    metaData: m.id,
    retries: 10,
    updates: Updates.statusAndProgress,
    // userInitiated lifts Android's background time limit, but needs the
    // progress notification to be allowed.
    transferHints: <TransferHint>{
      TransferHint.largeFile,
      if (notify) TransferHint.userInitiated,
    },
  );

  @override
  Future<Map<String, String>> start() async {
    await _d.start(autoCleanDatabase: true);
    _d.configureNotificationForGroup(
      group,
      running: const TaskNotification(
        'Downloading {displayName}',
        '{progress} · {timeRemaining} left',
      ),
      complete: const TaskNotification(
        '{displayName} is ready',
        'Open Echo to start chatting.',
      ),
      error: const TaskNotification(
        "{displayName} didn't finish",
        'Open Echo to try again.',
      ),
      paused: const TaskNotification(
        'Download paused',
        '{displayName} will continue when possible.',
      ),
      progressBar: true,
    );
    final Map<String, String> finished = <String, String>{};
    for (final TaskRecord r in await _d.database.allRecords(group: group)) {
      if (r.status != TaskStatus.complete) continue;
      final String id = r.task.metaData;
      final String path = await r.task.filePath();
      if (await isCompleteModel(File(path))) finished[id] = path;
    }
    return finished;
  }

  @override
  Future<List<String>> running() async {
    final List<String> ids = <String>[];
    for (final TaskRecord r in await _d.database.allRecords(group: group)) {
      if (const <TaskStatus>{
        TaskStatus.enqueued,
        TaskStatus.running,
        TaskStatus.waitingToRetry,
        TaskStatus.paused,
      }.contains(r.status)) {
        ids.add(r.task.metaData);
      }
    }
    return ids;
  }

  Future<bool> _notificationsAllowed() async {
    try {
      PermissionStatus s = await _d.permissions.status(
        PermissionType.notifications,
      );
      if (s != PermissionStatus.granted) {
        s = await _d.permissions.request(PermissionType.notifications);
      }
      return s == PermissionStatus.granted;
    } on Exception {
      return false;
    }
  }

  @override
  Future<FetchResult> fetch(
    ModelInfo model,
    void Function(FetchUpdate) onUpdate,
  ) async {
    final bool notify = await _notificationsAllowed();
    final DownloadTask task = _task(model, notify: notify);
    final Transfer transfer = await _d.transfers.getOrStart(
      task,
      matchBy: (Task t) => t.taskId == task.taskId,
    );
    void report([double? progress]) {
      final double p = progress ?? transfer.progress ?? 0;
      final int? total = _sizes[model.id];
      final double speed = transfer.networkSpeed;
      final Duration left = transfer.timeRemainingNotifier.value;
      onUpdate(
        FetchUpdate(
          received: total == null || p <= 0 ? 0 : (p * total).round(),
          total: total,
          bytesPerSecond: speed > 0 ? speed * 1000 * 1000 : null,
          timeLeft: left.isNegative ? null : left,
          offline: transfer.isOffline,
        ),
      );
    }

    final StreamSubscription<TaskProgressUpdate> progress = transfer
        .progressUpdates
        .listen((TaskProgressUpdate u) {
          if (u.hasExpectedFileSize && u.progress > 0 && u.progress < 1) {
            _sizes[model.id] = u.expectedFileSize;
          }
          if (u.progress >= 0) report(u.progress);
        });
    void onHold() => report();
    transfer.holdReasonNotifier.addListener(onHold);
    try {
      final TaskStatusUpdate result = await transfer.result;
      switch (result.status) {
        case TaskStatus.complete:
          final String path = await task.filePath();
          if (!await isCompleteModel(
            File(path),
            expectedBytes: _sizes[model.id],
          )) {
            await File(path).delete().catchError((_) => File(path));
            return const FetchResult.failed(
              'The downloaded file was incomplete.',
            );
          }
          return FetchResult.done(path);
        case TaskStatus.canceled:
          return const FetchResult.canceled();
        case TaskStatus.notFound:
          return const FetchResult.failed('HTTP 404: model file not found');
        default:
          return FetchResult.failed(
            result.exception?.description ?? 'The download stopped.',
          );
      }
    } finally {
      transfer.holdReasonNotifier.removeListener(onHold);
      await progress.cancel();
    }
  }

  @override
  Future<void> cancel(ModelInfo model) async {
    await _d.cancelTaskWithId(_taskId(model));
  }
}

/// Whether this platform has a background transfer service.
bool get systemDownloadsAvailable =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);
