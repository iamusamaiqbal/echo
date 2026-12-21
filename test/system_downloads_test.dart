import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_ai/services/catalog.dart';
import 'package:local_ai/services/model_manager.dart';
import 'package:local_ai/services/system_downloads.dart';

/// Stands in for the phone's background transfer service: writes the file
/// itself, or finishes the way a test says.
class FakeFetcher implements ModelFetcher {
  FakeFetcher(this.dir);
  final String dir;
  Map<String, String> finishedWhileClosed = <String, String>{};
  List<String> stillRunning = <String>[];
  final List<String> fetched = <String>[];
  final List<String> canceled = <String>[];

  /// How the next download ends; null writes a good model file.
  FetchResult? outcome;
  Completer<void>? hold;

  @override
  Future<Map<String, String>> start() async => finishedWhileClosed;

  @override
  Future<List<String>> running() async => stillRunning;

  @override
  Future<FetchResult> fetch(
    ModelInfo model,
    void Function(FetchUpdate) onUpdate,
  ) async {
    fetched.add(model.id);
    onUpdate(const FetchUpdate(received: 10, total: 100));
    onUpdate(const FetchUpdate(received: 10, total: 100, offline: true));
    if (hold != null) await hold!.future;
    if (outcome != null) return outcome!;
    final File f = File('$dir/system/${model.id}.gguf');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(<int>[
      ...'GGUF'.codeUnits,
      ...List<int>.filled(2000, 1),
    ]);
    return FetchResult.done(f.path);
  }

  @override
  Future<void> cancel(ModelInfo model) async => canceled.add(model.id);
}

void main() {
  late Directory tmp;
  late String dir;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('sysdl');
    dir = '${tmp.path}/models';
  });
  tearDown(() => tmp.delete(recursive: true));

  final ModelInfo quick = modelCatalog.first;

  test('hf:// models download from huggingface.co', () {
    expect(
      downloadUrl('hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf'),
      'https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/'
      'Qwen3.5-0.8B-Q4_K_M.gguf',
    );
  });

  test('only a whole GGUF file counts as a model', () async {
    final File f = File('${tmp.path}/m.gguf');
    await f.writeAsBytes(<int>[
      ...'GGUF'.codeUnits,
      ...List<int>.filled(2000, 0),
    ]);
    expect(await isCompleteModel(f), isTrue);
    expect(await isCompleteModel(f, expectedBytes: 2004), isTrue);
    expect(await isCompleteModel(f, expectedBytes: 5000), isFalse);
    await f.writeAsBytes(List<int>.filled(2004, 60)); // an HTML error page
    expect(await isCompleteModel(f), isFalse);
    expect(await isCompleteModel(File('${tmp.path}/none')), isFalse);
  });

  test('a system download installs the model and survives a restart', () async {
    final FakeFetcher f = FakeFetcher(dir);
    final ModelManager m = await ModelManager.inDirectory(dir, fetcher: f);
    expect(m.continuesInBackground, isTrue);
    bool sawOffline = false;
    m.addListener(() => sawOffline |= m.offline);
    expect(await m.download(quick), isTrue);
    expect(sawOffline, isTrue);
    expect(m.offline, isFalse);
    expect(m.isInstalled(quick.id), isTrue);
    expect(m.pathFor(quick.id), endsWith('${quick.id}.gguf'));

    // Next launch: found without asking the service.
    final ModelManager again = await ModelManager.inDirectory(dir);
    expect(again.isInstalled(quick.id), isTrue);

    await again.delete(quick);
    expect(again.isInstalled(quick.id), isFalse);
    expect(File('$dir/system/${quick.id}.gguf').existsSync(), isFalse);
    expect(
      (await ModelManager.inDirectory(dir)).isInstalled(quick.id),
      isFalse,
    );
  });

  test('a download that finished while Echo was closed is picked up', () async {
    final File done = File('$dir/system/${quick.id}.gguf');
    await done.parent.create(recursive: true);
    await done.writeAsBytes(<int>[
      ...'GGUF'.codeUnits,
      ...List<int>.filled(2000, 1),
    ]);
    final FakeFetcher f = FakeFetcher(dir)
      ..finishedWhileClosed = <String, String>{quick.id: done.path};
    final ModelManager m = await ModelManager.inDirectory(dir, fetcher: f);
    expect(m.isInstalled(quick.id), isTrue);
    expect(f.fetched, isEmpty);
  });

  test('a download still running is followed again at startup', () async {
    final FakeFetcher f = FakeFetcher(dir)
      ..stillRunning = <String>[quick.id]
      ..hold = Completer<void>();
    final ModelManager m = await ModelManager.inDirectory(dir, fetcher: f);
    await Future<void>.delayed(Duration.zero);
    expect(m.downloadingId, quick.id);
    m.cancelDownload();
    expect(f.canceled, <String>[quick.id]);
    f.hold!.complete();
    f.outcome = const FetchResult.canceled();
    expect(await m.settled(quick), isFalse);
    expect(m.failedId, isNull);
  });

  test('failures are explained; a corrupt file is not installed', () async {
    final FakeFetcher f = FakeFetcher(dir)
      ..outcome = const FetchResult.failed('HTTP 404: model file not found');
    final ModelManager m = await ModelManager.inDirectory(dir, fetcher: f);
    expect(await m.download(quick), isFalse);
    expect(m.failedId, quick.id);
    expect(m.failureMessage, contains("couldn't be found"));
    expect(m.isInstalled(quick.id), isFalse);
  });
}
