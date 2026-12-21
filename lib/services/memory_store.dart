import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// One thing Echo remembers about the user, e.g. "User's dog is called Max."
class Memory {
  Memory({required this.id, required this.text, required this.createdAt});

  factory Memory.fromJson(Map<String, dynamic> json) => Memory(
    id: json['id'] as String,
    text: json['text'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
  );

  final String id;
  String text;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'text': text,
    'createdAt': createdAt.toIso8601String(),
  };
}

const Set<String> _stopWords = <String>{
  'a',
  'an',
  'the',
  'and',
  'or',
  'but',
  'is',
  'are',
  'was',
  'were',
  'be',
  'to',
  'of',
  'in',
  'on',
  'at',
  'for',
  'with',
  'about',
  'from',
  'by',
  'as',
  'it',
  'its',
  'this',
  'that',
  'these',
  'those',
  'i',
  'me',
  'my',
  'mine',
  'you',
  'your',
  'user',
  'users',
  'user\'s',
  'he',
  'she',
  'they',
  'we',
  'our',
  'do',
  'does',
  'did',
  'have',
  'has',
  'had',
  'can',
  'could',
  'should',
  'would',
  'will',
  'what',
  'which',
  'who',
  'how',
  'when',
  'where',
  'why',
  'please',
  'tell',
  'give',
  'some',
  'any',
  'so',
  'not',
  'no',
  'yes',
  'just',
  'like',
  'also',
  'very',
  'really',
  'am',
  'im',
  'i\'m',
  'than',
};

/// Lower-cased content words of [text], for matching memories to a query.
Set<String> contentWords(String text) => text
    .toLowerCase()
    .split(RegExp(r"[^a-z0-9À-￿']+"))
    .map((String w) => w.replaceAll(RegExp(r"'s$"), ''))
    .where((String w) => w.length > 2 && !_stopWords.contains(w))
    .map(stem)
    .toSet();

/// Words every memory or question shares, which say nothing about the topic.
final Set<String> _memoryNoise = contentWords(
  'user users remember recall know knows tell about like likes want wants',
);

/// Whether [text] asks about the user as a whole, so every memory counts.
bool asksAboutUser(String text) => RegExp(
  r"\b(about me|about myself|who am i|my (memories|details|profile|info)|"
  r"what (do|did) you (know|remember|have saved)|what have you (saved|remembered|learn(ed|t)))\b",
  caseSensitive: false,
).hasMatch(text);

/// A rough English stem, so "planning", "planned" and "plans" all match
/// "plan", and "trips" matches "trip".
String stem(String w) {
  String s = w;
  if (s.length > 5 && s.endsWith('ing')) {
    s = s.substring(0, s.length - 3);
  } else if (s.length > 4 && s.endsWith('ed')) {
    s = s.substring(0, s.length - 2);
  } else if (s.length > 3 && s.endsWith('s') && !s.endsWith('ss')) {
    return s.substring(0, s.length - 1);
  }
  // "plann" → "plan", "stopp" → "stop".
  if (s.length > 3 && s[s.length - 1] == s[s.length - 2]) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Word-overlap similarity of two texts, 0 to 1.
double similarity(String a, String b) {
  final Set<String> wa = contentWords(a);
  final Set<String> wb = contentWords(b);
  if (wa.isEmpty || wb.isEmpty) return 0;
  return wa.intersection(wb).length / wa.union(wb).length;
}

/// Long-term memory: facts about the user that carry over between chats.
/// Stored as one JSON file in app support storage, never sent anywhere.
class MemoryStore extends ChangeNotifier {
  MemoryStore._(this._file);

  static Future<MemoryStore> create() async {
    final Directory support = await getApplicationSupportDirectory();
    return inFile(File('${support.path}${Platform.pathSeparator}memory.json'));
  }

  static Future<MemoryStore> inFile(File file) async {
    final MemoryStore store = MemoryStore._(file);
    await store._load();
    return store;
  }

  /// More than this and the oldest memories are dropped.
  static const int capacity = 200;

  final File _file;
  final List<Memory> _items = <Memory>[];

  /// Newest first.
  List<Memory> get all => List.unmodifiable(_items.reversed);
  bool get isEmpty => _items.isEmpty;
  int get length => _items.length;

  Future<void> _load() async {
    if (!await _file.exists()) return;
    try {
      final List<dynamic> list =
          jsonDecode(await _file.readAsString()) as List<dynamic>;
      _items.addAll(
        list.map((dynamic m) => Memory.fromJson(m as Map<String, dynamic>)),
      );
    } on Exception catch (e) {
      debugPrint('Memory file unreadable, starting fresh: $e');
    }
  }

  Future<void> _save() async {
    notifyListeners();
    await _file.parent.create(recursive: true);
    final File tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode(_items.map((Memory m) => m.toJson()).toList()),
      flush: true,
    );
    await tmp.rename(_file.path);
  }

  /// Adds [text], unless it repeats something already known. A newer, more
  /// detailed version of a known fact replaces the old one. Returns the
  /// stored memory, or null if it added nothing new.
  Future<Memory?> add(String text) async {
    final String clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.length < 4) return null;
    for (final Memory m in _items) {
      final double s = similarity(m.text, clean);
      if (m.text.toLowerCase() == clean.toLowerCase() || s >= 0.8) {
        return null;
      }
      if (s >= 0.5) {
        // Same subject, updated details ("lives in Lahore" → "moved to
        // Karachi"): keep the newer wording.
        m.text = clean;
        await _save();
        return m;
      }
    }
    final Memory m = Memory(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      text: clean,
      createdAt: DateTime.now(),
    );
    _items.add(m);
    while (_items.length > capacity) {
      _items.removeAt(0);
    }
    await _save();
    return m;
  }

  Future<void> update(Memory m, String text) async {
    if (text.trim().isEmpty) return remove(m);
    m.text = text.trim();
    await _save();
  }

  Future<void> remove(Memory m) async {
    _items.remove(m);
    await _save();
  }

  /// Removes memories about [topic]. Returns how many were removed.
  Future<int> forget(String topic) async {
    final Set<String> words = contentWords(topic);
    if (words.isEmpty) return 0;
    final List<Memory> hits = _items.where((Memory m) {
      final Set<String> mw = contentWords(m.text);
      final int shared = mw.intersection(words).length;
      return shared > 0 && shared >= math.min(words.length, 2) * 0.5;
    }).toList();
    for (final Memory m in hits) {
      _items.remove(m);
    }
    if (hits.isNotEmpty) await _save();
    return hits.length;
  }

  Future<void> clear() async {
    _items.clear();
    await _save();
  }

  /// The memories that bear on [query]: ones that share a word with it,
  /// plus [alsoIds] (found by meaning). A question about the user as a
  /// whole ("what do you know about me?") gets the newest ones. A message
  /// about something else gets none, so unrelated facts stay out of the
  /// reply.
  List<Memory> relevant(
    String query, {
    int limit = 12,
    Set<String> alsoIds = const <String>{},
  }) {
    if (asksAboutUser(query)) {
      return _items.reversed.take(limit).toList();
    }
    final Set<String> q = contentWords(query).difference(_memoryNoise);
    final List<(Memory, double)> scored = <(Memory, double)>[];
    for (int i = 0; i < _items.length; i++) {
      final Memory m = _items[i];
      final int shared = contentWords(m.text).intersection(q).length;
      final bool byMeaning = alsoIds.contains(m.id);
      if (shared == 0 && !byMeaning) continue;
      // A small nudge towards recent memories breaks ties.
      scored.add((m, shared + (byMeaning ? 1 : 0) + i / _items.length * 0.5));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.take(limit).map(((Memory, double) e) => e.$1).toList();
  }
}
