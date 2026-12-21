import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'catalog.dart';
import 'model_manager.dart';
import 'settings.dart';

/// Which engine turns speech into text.
enum VoiceEngine {
  /// The phone's own recognizer (Android / iOS). No download, words appear
  /// while you speak, but some phones send the audio to their maker.
  phone,

  /// Qwen3-ASR running inside Echo. Fully offline; text appears a few
  /// seconds after recording stops.
  echo,
}

enum VoiceState { idle, recording, transcribing }

/// The engine to use now: Echo's offline model when chosen and installed,
/// otherwise the phone's recognizer.
VoiceEngine voiceEngineFor(Settings settings, ModelManager models) =>
    settings.voiceEngine == 'echo' &&
        models.isInstalled(voiceModel.id) &&
        models.isInstalled(voiceProjector.id)
    ? VoiceEngine.echo
    : VoiceEngine.phone;

VoiceBackend voiceBackend(Settings settings, ModelManager models) =>
    switch (voiceEngineFor(settings, models)) {
      VoiceEngine.echo => EchoVoiceBackend(
        modelPath: models.pathFor(voiceModel.id)!,
        projectorPath: models.pathFor(voiceProjector.id)!,
      ),
      VoiceEngine.phone => PhoneVoiceBackend(),
    };

/// One engine behind [VoiceInput].
abstract class VoiceBackend {
  /// Starts listening. [onLevel] gets loudness from 0 to 1 many times a
  /// second; [onText] gets the words so far, when the engine has them.
  Future<void> start({
    required void Function(double level) onLevel,
    required void Function(String text) onText,
  });

  /// Stops listening and returns the transcript ('' when nothing was heard).
  Future<String> finish();

  /// Stops listening and throws the audio away.
  Future<void> cancel();

  Future<void> dispose() async {}
}

/// Records with the microphone, shows a live waveform, and hands back text
/// for the user to check and edit before sending.
class VoiceInput extends ChangeNotifier {
  VoiceInput(this._backendFor);

  /// Picks the backend each time recording starts, so a settings change
  /// applies to the next recording.
  final VoiceBackend Function() _backendFor;

  /// Longest recording. Long dictation is slow to transcribe on a phone.
  static const Duration maxLength = Duration(minutes: 2);

  /// How many bars the waveform keeps: enough for a wide screen. The bar
  /// shows as many of the newest as fit.
  static const int bars = 72;

  /// A new bar this often, whatever rate the microphone reports at, so the
  /// waveform moves at a calm, steady pace, like WhatsApp's.
  static const Duration barEvery = Duration(milliseconds: 180);

  /// When the newest bar was added, so the waveform can glide between bars
  /// instead of jumping one bar left each time.
  DateTime lastBarAt = DateTime.now();

  /// Quieter than this is background noise, drawn as a dot.
  static const double noiseFloor = 0.07;

  VoiceState state = VoiceState.idle;

  /// Recent loudness, oldest first, 0 to 1.
  final List<double> levels = <double>[];

  /// Words recognized so far (phone engine only).
  String partial = '';
  Duration elapsed = Duration.zero;
  String? error;

  VoiceBackend? _backend;
  Timer? _clock;
  DateTime? _startedAt;

  /// The loudest level heard since the last bar, and the last bar's level.
  double _peak = 0;
  double _last = 0;

  bool get isActive => state != VoiceState.idle;

  /// Starts recording. Returns false (with [error] set) when it can't.
  Future<bool> start() async {
    if (state != VoiceState.idle) return false;
    error = null;
    partial = '';
    levels
      ..clear()
      ..addAll(List<double>.filled(bars, 0));
    final VoiceBackend b = _backendFor();
    _backend = b;
    try {
      await b.start(onLevel: _addLevel, onText: _setPartial);
    } on Exception catch (e) {
      _backend = null;
      error = _message(e);
      notifyListeners();
      return false;
    }
    state = VoiceState.recording;
    _startedAt = DateTime.now();
    elapsed = Duration.zero;
    _peak = 0;
    _last = 0;
    _clock = Timer.periodic(barEvery, (_) {
      elapsed = DateTime.now().difference(_startedAt!);
      _pushBar();
      if (elapsed >= maxLength) unawaited(finish());
      notifyListeners();
    });
    notifyListeners();
    return true;
  }

  /// Stops recording and returns the transcript, or null on failure or when
  /// nothing was said.
  Future<String?> finish() async {
    final VoiceBackend? b = _backend;
    if (b == null || state != VoiceState.recording) return null;
    _clock?.cancel();
    state = VoiceState.transcribing;
    notifyListeners();
    try {
      // Saying nothing isn't an error: the box just comes back.
      final String text = (await b.finish()).trim();
      return text.isEmpty ? null : text;
    } on Exception catch (e) {
      error = _message(e);
      return null;
    } finally {
      _backend = null;
      state = VoiceState.idle;
      notifyListeners();
    }
  }

  /// Stops recording without using it.
  Future<void> cancel() async {
    final VoiceBackend? b = _backend;
    _clock?.cancel();
    _backend = null;
    state = VoiceState.idle;
    notifyListeners();
    await b?.cancel();
  }

  /// Levels arrive at the microphone's pace, often many times a bar: keep
  /// the loudest for the next bar instead of drawing each one.
  void _addLevel(double level) {
    if (state != VoiceState.recording) return;
    _peak = math.max(_peak, level.clamp(0.0, 1.0));
  }

  /// Adds one bar: the loudest level since the last, or a fading echo of the
  /// last when the microphone reported nothing.
  void _pushBar() {
    final double v = _peak > 0 ? _peak : _last * 0.5;
    _last = v;
    _peak = 0;
    lastBarAt = DateTime.now();
    levels
      ..add(v < noiseFloor ? 0 : v)
      ..removeAt(0);
  }

  @visibleForTesting
  void debugPushBar() => _pushBar();

  void _setPartial(String text) {
    partial = text;
    notifyListeners();
  }

  static String _message(Object e) => switch (e) {
    VoicePermissionException() =>
      'Echo needs microphone access. Turn it on in Settings.',
    LlamaException(:final String message) => message,
    VoiceUnavailableException(:final String message) => message,
    _ => '$e',
  };

  @override
  void dispose() {
    _clock?.cancel();
    unawaited(_backend?.cancel());
    super.dispose();
  }
}

class VoicePermissionException implements Exception {
  const VoicePermissionException();
}

class VoiceUnavailableException implements Exception {
  const VoiceUnavailableException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The phone's own speech recognizer.
class PhoneVoiceBackend extends VoiceBackend {
  PhoneVoiceBackend([SpeechToText? speech])
    : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  String _text = '';
  Completer<void>? _final;
  double _min = double.infinity;
  double _max = -double.infinity;

  @override
  Future<void> start({
    required void Function(double level) onLevel,
    required void Function(String text) onText,
  }) async {
    final bool ok = await _speech.initialize(
      onError: (_) => _final?.complete(),
      onStatus: (String s) {
        if (s == 'done' || s == 'notListening') {
          if (!(_final?.isCompleted ?? true)) _final!.complete();
        }
      },
    );
    if (!ok) {
      throw (await _speech.hasPermission)
          ? const VoiceUnavailableException(
              'Speech recognition isn\'t available on this phone. Try '
              'Echo\'s offline voice model in Settings.',
            )
          : const VoicePermissionException();
    }
    _text = '';
    _final = Completer<void>();
    await _speech.listen(
      onResult: (r) {
        _text = r.recognizedWords;
        onText(_text);
        if (r.finalResult && !_final!.isCompleted) _final!.complete();
      },
      // Platforms report loudness on their own scales (Android about -2 to
      // 10 dB, iOS negative dB), so scale to what this session has seen.
      onSoundLevelChange: (double l) {
        _min = math.min(_min, l);
        _max = math.max(_max, l);
        // At least 8 units of range, so the first quiet moments don't
        // look like shouting.
        onLevel((l - _min) / math.max(_max - _min, 8));
      },
      listenOptions: SpeechListenOptions(
        listenMode: ListenMode.dictation,
        partialResults: true,
        pauseFor: const Duration(seconds: 30),
        listenFor: VoiceInput.maxLength,
        autoPunctuation: true,
      ),
    );
  }

  @override
  Future<String> finish() async {
    await _speech.stop();
    // The final result arrives shortly after stopping.
    await _final?.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    return _text;
  }

  @override
  Future<void> cancel() => _speech.cancel();
}

/// Records 16 kHz mono WAV and transcribes it with Qwen3-ASR inside Echo,
/// so the audio never leaves the phone.
class EchoVoiceBackend extends VoiceBackend {
  EchoVoiceBackend({required this.modelPath, required this.projectorPath});

  final String modelPath;
  final String projectorPath;
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Amplitude>? _levels;
  String? _path;

  @override
  Future<void> start({
    required void Function(double level) onLevel,
    required void Function(String text) onText,
  }) async {
    if (!await _recorder.hasPermission()) {
      throw const VoicePermissionException();
    }
    final Directory tmp = await getTemporaryDirectory();
    _path =
        '${tmp.path}${Platform.pathSeparator}voice_'
        '${DateTime.now().millisecondsSinceEpoch}.wav';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: _path!,
    );
    _levels = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 60))
        // dBFS: about -50 for a quiet room, 0 at full scale.
        // About -45 dBFS is a quiet room; -5 is a raised voice.
        .listen((Amplitude a) => onLevel((a.current + 45) / 40));
  }

  @override
  Future<String> finish() async {
    await _levels?.cancel();
    final String? path = await _recorder.stop() ?? _path;
    if (path == null) return '';
    final File file = File(path);
    try {
      return await EchoTranscriber.shared.transcribe(
        await file.readAsBytes(),
        modelPath: modelPath,
        projectorPath: projectorPath,
      );
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  @override
  Future<void> cancel() async {
    await _levels?.cancel();
    await _recorder.cancel();
  }

  @override
  Future<void> dispose() => _recorder.dispose();
}

/// Keeps the speech model loaded between recordings for a little while,
/// then frees its memory.
class EchoTranscriber {
  EchoTranscriber._();
  static final EchoTranscriber shared = EchoTranscriber._();

  /// Qwen3-ASR handles clips of up to about 30 seconds well; longer ones
  /// can drop or repeat sentences, so recordings are cut into pieces.
  static const int clipSeconds = 25;
  static const Duration keepLoaded = Duration(minutes: 2);

  SpeechToTextEngine? _engine;
  String? _loaded;
  Timer? _unload;

  Future<String> transcribe(
    Uint8List wav, {
    required String modelPath,
    required String projectorPath,
  }) async {
    _unload?.cancel();
    if (_engine == null || _loaded != modelPath) {
      await _engine?.dispose();
      _engine = await SpeechToTextEngine.load(
        SpeechToTextModel(
          ModelSource.path(modelPath),
          projector: ModelSource.path(projectorPath),
          adapter: const Qwen3AsrAdapter(),
        ),
      );
      _loaded = modelPath;
    }
    final List<String> parts = <String>[];
    for (final Uint8List clip in splitWav(wav, clipSeconds)) {
      try {
        final SpeechToTextResult r = await _engine!.transcribeOnce(
          SpeechToTextRequest(
            audio: SpeechAudioBytesInput(
              clip,
              format: const SpeechAudioFormat(encoding: 'wav'),
            ),
          ),
        );
        parts.add(r.text.trim());
      } on LlamaSpeechTranscriptTruncatedException catch (e) {
        parts.add(e.partialTranscript.trim());
      } on LlamaSpeechException {
        // A silent piece has no words: skip it.
      }
    }
    _unload = Timer(keepLoaded, () {
      final SpeechToTextEngine? e = _engine;
      _engine = null;
      _loaded = null;
      unawaited(e?.dispose());
    });
    return parts.where((String p) => p.isNotEmpty).join(' ');
  }
}

/// Cuts a 16-bit PCM WAV file into WAV clips of at most [seconds] each.
/// Anything that isn't a plain PCM WAV is returned whole.
List<Uint8List> splitWav(Uint8List wav, int seconds) {
  final ({
    int sampleRate,
    int channels,
    int bits,
    int dataStart,
    int dataLength,
  })?
  info = readWavInfo(wav);
  if (info == null) return <Uint8List>[wav];
  final int bytesPerSecond = info.sampleRate * info.channels * info.bits ~/ 8;
  final int blockAlign = info.channels * info.bits ~/ 8;
  int chunk = bytesPerSecond * seconds;
  chunk -= chunk % blockAlign;
  if (info.dataLength <= chunk) return <Uint8List>[wav];
  final List<Uint8List> out = <Uint8List>[];
  for (int off = 0; off < info.dataLength; off += chunk) {
    final int len = math.min(chunk, info.dataLength - off);
    // Very short tails (under half a second) are mostly the stop tap.
    if (off > 0 && len < bytesPerSecond ~/ 2) break;
    out.add(
      wavBytes(
        Uint8List.sublistView(
          wav,
          info.dataStart + off,
          info.dataStart + off + len,
        ),
        sampleRate: info.sampleRate,
        channels: info.channels,
        bits: info.bits,
      ),
    );
  }
  return out;
}

/// Reads the format and data position of a PCM WAV file, or null.
({int sampleRate, int channels, int bits, int dataStart, int dataLength})?
readWavInfo(Uint8List wav) {
  if (wav.length < 44) return null;
  final ByteData d = ByteData.sublistView(wav);
  String tag(int at) => String.fromCharCodes(wav.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  int? rate, channels, bits;
  int at = 12;
  while (at + 8 <= wav.length) {
    final String id = tag(at);
    final int size = d.getUint32(at + 4, Endian.little);
    if (id == 'fmt ') {
      if (d.getUint16(at + 8, Endian.little) != 1) return null; // not PCM
      channels = d.getUint16(at + 10, Endian.little);
      rate = d.getUint32(at + 12, Endian.little);
      bits = d.getUint16(at + 22, Endian.little);
    } else if (id == 'data') {
      if (rate == null || channels == null || bits == null) return null;
      // Recorders that stop abruptly can leave the size unset.
      final int len = size == 0 || at + 8 + size > wav.length
          ? wav.length - at - 8
          : size;
      return (
        sampleRate: rate,
        channels: channels,
        bits: bits,
        dataStart: at + 8,
        dataLength: len,
      );
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

/// A PCM WAV file around [pcm].
Uint8List wavBytes(
  Uint8List pcm, {
  required int sampleRate,
  int channels = 1,
  int bits = 16,
}) {
  final ByteData h = ByteData(44);
  void tag(int at, String s) {
    for (int i = 0; i < 4; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, channels, Endian.little);
  h.setUint32(24, sampleRate, Endian.little);
  h.setUint32(28, sampleRate * channels * bits ~/ 8, Endian.little);
  h.setUint16(32, channels * bits ~/ 8, Endian.little);
  h.setUint16(34, bits, Endian.little);
  tag(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList(<int>[...h.buffer.asUint8List(), ...pcm]);
}
