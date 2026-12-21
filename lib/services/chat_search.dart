import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import 'agent.dart';
import 'assistant.dart';
import 'chat_store.dart';
import 'memory_store.dart';

/// Turns text into a vector whose direction captures its meaning.
abstract class TextEmbedder {
  /// [query] marks a search query, as opposed to a stored document: the
  /// search model is trained with a different prefix for each.
  Future<List<double>> embed(String text, {required bool query});
}

/// The search model, run with llama.cpp in its own small engine, separate
/// from the chat model. nomic-embed-text v1.5 expects "search_query: " and
/// "search_document: " prefixes.
class LlamaEmbedder implements TextEmbedder {
  LlamaEmbedder(this.path);

  final String path;
  LlamaEngine? _engine;
  Future<void>? _loading;

  Future<LlamaEngine> _ready() async {
    final LlamaEngine? e = _engine;
    if (e != null && _loading == null) return e;
    if (_loading == null) {
      final LlamaEngine engine = LlamaEngine(LlamaBackend());
      _loading = engine
          .setModel(
            LlamaModel(ModelSource.path(path)),
            params: ModelParams(
              contextSize: 2048,
              device: modelDevice,
              // Runs in the background: one core, so it never slows the app.
              numberOfThreads: Platform.isAndroid ? 1 : 0,
              numberOfThreadsBatch: Platform.isAndroid ? 1 : 0,
            ),
          )
          .then((_) => _engine = engine);
    }
    await _loading;
    _loading = null;
    return _engine!;
  }

  @override
  Future<List<double>> embed(String text, {required bool query}) async {
    final LlamaEngine e = await _ready();
    final String input =
        '${query ? 'search_query' : 'search_document'}: ${clip(text, 1500)}';
    return e.embed(input);
  }

  Future<void> dispose() async {
    final LlamaEngine? e = _engine;
    _engine = null;
    if (e != null) await e.dispose();
  }
}

/// Matryoshka-trained models keep most of their accuracy when cut short, and
/// 256 numbers per exchange keep the index small.
const int indexDimensions = 256;

/// Cosine similarity below which an earlier exchange isn't counted as
/// related. nomic-embed-text puts a reworded question about the same topic
/// at about 0.5 to 0.7, so 0.6 missed real matches; keyword matches are
/// added on top in any case.
const double minSimilarity = 0.5;

/// Memories are short and all about one person, so they look alike to the
/// embedder: a memory needs a closer match than an earlier chat.
const double memorySimilarity = 0.6;

Float32List shorten(List<double> v, [int dims = indexDimensions]) {
  final int n = math.min(dims, v.length);
  double norm = 0;
  for (int i = 0; i < n; i++) {
    norm += v[i] * v[i];
  }
  norm = math.sqrt(norm);
  final Float32List out = Float32List(n);
  for (int i = 0; i < n; i++) {
    out[i] = norm == 0 ? 0 : v[i] / norm;
  }
  return out;
}

double cosine(Float32List a, Float32List b) {
  final int n = math.min(a.length, b.length);
  double dot = 0;
  for (int i = 0; i < n; i++) {
    dot += a[i] * b[i];
  }
  return dot; // Both are unit length.
}

/// One indexed exchange: the user message at [index] in a chat and the
/// reply after it.
class IndexEntry {
  IndexEntry(this.index, this.length, this.vector);

  factory IndexEntry.fromJson(Map<String, dynamic> j) => IndexEntry(
    j['i'] as int,
    j['n'] as int,
    Float32List.view(base64Decode(j['v'] as String).buffer),
  );

  final int index;

  /// Length of the text that was embedded, to notice edits and regenerated
  /// replies.
  final int length;
  final Float32List vector;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'i': index,
    'n': length,
    'v': base64Encode(vector.buffer.asUint8List()),
  };
}

/// The text of the exchange at [i] in [c], as indexed.
String exchangeText(Conversation c, int i) {
  final Message m = c.messages[i];
  final Message? reply =
      i + 1 < c.messages.length && c.messages[i + 1].role == Role.assistant
      ? c.messages[i + 1]
      : null;
  return '${c.title}\n${m.text}\n${reply?.text ?? ''}';
}

/// Past-chat search ("reference chat history"): a semantic index of every
/// exchange in saved chats, with keyword search as the fallback when the
/// search model isn't installed. Everything stays on the phone.
class ChatSearch extends ChangeNotifier {
  ChatSearch(
    this._file,
    this._store, {
    TextEmbedder? embedder,
    this.minScore = minSimilarity,
  })
    // ignore: prefer_initializing_formals
    : _embedder = embedder {
    _store.addListener(_prune);
  }

  static Future<ChatSearch> inFile(
    File file,
    ChatStore store, {
    TextEmbedder? embedder,
    double minScore = minSimilarity,
  }) async {
    final ChatSearch s = ChatSearch(
      file,
      store,
      embedder: embedder,
      minScore: minScore,
    );
    await s._load();
    return s;
  }

  final File _file;
  final ChatStore _store;

  /// Similarity an earlier exchange needs to count as related.
  final double minScore;
  Future<void> _saving = Future<void>.value();
  TextEmbedder? _embedder;
  final Map<String, List<IndexEntry>> _index = <String, List<IndexEntry>>{};
  Future<void>? _indexing;
  bool _disposed = false;

  bool get semantic => _embedder != null;
  bool get isIndexing => _indexing != null;
  int get indexedCount =>
      _index.values.fold(0, (int n, List<IndexEntry> l) => n + l.length);

  /// Switches to semantic search with [e], or back to keywords with null,
  /// and indexes any chats not indexed yet.
  set embedder(TextEmbedder? e) {
    final TextEmbedder? old = _embedder;
    _embedder = e;
    if (old is LlamaEmbedder && !identical(old, e)) unawaited(old.dispose());
    notifyListeners();
    if (e != null) unawaited(indexAll());
  }

  Future<void> _load() async {
    if (!await _file.exists()) return;
    try {
      final Map<String, dynamic> j =
          jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      for (final MapEntry<String, dynamic> e in j.entries) {
        _index[e.key] = (e.value as List<dynamic>)
            .map((dynamic x) => IndexEntry.fromJson(x as Map<String, dynamic>))
            .toList();
      }
    } on Exception catch (e) {
      debugPrint('Chat index unreadable, rebuilding: $e');
      _index.clear();
    }
  }

  /// Completes when every pending write has reached the disk.
  Future<void> get saved => _saving;

  /// Writes one at a time, so two saves never race on the temp file.
  Future<void> _save() => _saving = _saving.then((_) => _write());

  Future<void> _write() async {
    final File tmp = File(
      '${_file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await tmp.writeAsString(
      jsonEncode(<String, dynamic>{
        for (final MapEntry<String, List<IndexEntry>> e in _index.entries)
          e.key: e.value.map((IndexEntry x) => x.toJson()).toList(),
      }),
      flush: true,
    );
    await tmp.rename(_file.path);
  }

  /// Drops deleted chats from the index, so nothing of them is kept.
  void _prune() {
    final Set<String> live = <String>{
      for (final Conversation c in _store.conversations) c.id,
    };
    final int before = _index.length;
    _index.removeWhere((String id, _) => !live.contains(id));
    if (_index.length != before) unawaited(_save());
  }

  /// Indexes the exchanges of [c] that are new or changed.
  Future<void> indexChat(Conversation c) async {
    final TextEmbedder? e = _embedder;
    if (e == null || c.temporary) return;
    final List<IndexEntry> old = _index[c.id] ?? <IndexEntry>[];
    final List<IndexEntry> next = <IndexEntry>[];
    bool changed = false;
    for (int i = 0; i < c.messages.length; i++) {
      if (c.messages[i].role != Role.user || c.messages[i].text.isEmpty) {
        continue;
      }
      final String text = exchangeText(c, i);
      final IndexEntry? have = old
          .where((IndexEntry x) => x.index == i && x.length == text.length)
          .firstOrNull;
      if (have != null) {
        next.add(have);
        continue;
      }
      next.add(
        IndexEntry(i, text.length, shorten(await e.embed(text, query: false))),
      );
      changed = true;
    }
    changed |= next.length != old.length;
    _index[c.id] = next;
    if (changed) await _save();
  }

  /// Indexes every saved chat, one at a time, in the background.
  Future<void> indexAll() {
    return _indexing ??= () async {
      notifyListeners();
      try {
        for (final Conversation c in _store.conversations) {
          if (_disposed || _embedder == null) break;
          await indexChat(c);
        }
      } on Exception catch (e) {
        debugPrint('Indexing chats stopped: $e');
      } finally {
        _indexing = null;
        if (!_disposed) notifyListeners();
      }
    }();
  }

  /// Earlier exchanges related to [query], best first, at most one per chat,
  /// never from [exclude] (the chat being answered).
  Future<List<PastChat>> find(
    String query, {
    String? exclude,
    int limit = maxPastChatsInPrompt,
  }) async {
    final List<Conversation> chats = _store.conversations
        .where((Conversation c) => c.id != exclude && !c.temporary)
        .toList();
    // Words still count when the embedder is on: a chat that shares the
    // place or thing being asked about is found even if its wording differs.
    final List<PastChat> byWords = recallFromChats(
      query: query,
      chats: chats,
      limit: limit,
    );
    final Float32List? q = await _embedQuery(query);
    if (q == null) return byWords;
    final Map<String, PastChat> hits = <String, PastChat>{};
    for (final Conversation c in chats) {
      IndexEntry? best;
      double bestScore = minScore;
      for (final IndexEntry x in _index[c.id] ?? const <IndexEntry>[]) {
        if (x.index >= c.messages.length) continue;
        final double s = cosine(q, x.vector);
        if (s >= bestScore) {
          best = x;
          bestScore = s;
        }
      }
      if (best != null) {
        hits[c.id] = PastChat.from(c, best.index, score: bestScore);
      }
    }
    final List<PastChat> ranked = hits.values.toList()
      ..sort((PastChat a, PastChat b) => b.score.compareTo(a.score));
    // Meaning first, then the keyword matches it missed.
    for (final PastChat w in byWords) {
      if (!hits.containsKey(w.chatId)) ranked.add(w);
    }
    return ranked.take(limit).toList();
  }

  Future<Float32List?> _embedQuery(String query) async {
    final TextEmbedder? e = _embedder;
    if (e == null) return null;
    try {
      return shorten(await e.embed(query, query: true));
    } on Exception catch (err) {
      debugPrint('Semantic search failed, using keywords: $err');
      return null;
    }
  }

  final Map<String, Float32List> _memoryVectors = <String, Float32List>{};

  /// The ids of [memories] whose meaning is close to [query], e.g. "peanut
  /// allergy" for "what snacks can I eat?". Empty without an embedder.
  Future<Set<String>> relatedMemories(
    String query,
    List<Memory> memories,
  ) async {
    final TextEmbedder? e = _embedder;
    if (e == null || memories.isEmpty) return const <String>{};
    final Float32List? q = await _embedQuery(query);
    if (q == null) return const <String>{};
    final Set<String> ids = <String>{};
    try {
      for (final Memory m in memories) {
        // "User is…" starts every memory and says nothing about its topic.
        final Float32List v = _memoryVectors[m.text] ??= shorten(
          await e.embed(
            m.text.replaceFirst(RegExp(r"^User(?:'s)?\s+"), ''),
            query: false,
          ),
        );
        if (cosine(q, v) >= math.max(minScore, memorySimilarity)) {
          ids.add(m.id);
        }
      }
    } on Exception catch (err) {
      debugPrint('Matching memories by meaning failed: $err');
    }
    return ids;
  }

  /// Forgets the whole index, e.g. when all chats are deleted.
  Future<void> clear() async {
    _index.clear();
    await _saving;
    if (await _file.exists()) await _file.delete();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _store.removeListener(_prune);
    final TextEmbedder? e = _embedder;
    if (e is LlamaEmbedder) unawaited(e.dispose());
    super.dispose();
  }
}
