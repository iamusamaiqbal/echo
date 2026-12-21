import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'agent.dart';
import 'memory_store.dart';

// Echo learns from how it is used, on the phone, without retraining the
// model: it keeps short notes that shape every later reply. The notes are
// all in one file, visible on the "What Echo has learned" page, and each can
// be deleted.
//
// Three kinds of notes:
// - Lessons: how the user likes replies ("keep replies short", "reply in
//   Roman Urdu", "no emojis"), learned from what they say and from 👎.
// - Model choices: messages a small model handled badly (retried or 👎),
//   so similar ones go to a stronger model next time.
// - Liked answers: replies the user gave 👍, shown to the model as an
//   example when a similar question comes up.

/// What a lesson is about. One lesson per kind, except [accuracy] and
/// [format], so a newer preference replaces an older one.
enum LessonKind { length, language, emoji, format, accuracy }

class Lesson {
  Lesson({
    required this.kind,
    required this.text,
    required this.because,
    DateTime? learnedAt,
  }) : learnedAt = learnedAt ?? DateTime.now();

  factory Lesson.fromJson(Map<String, dynamic> j) => Lesson(
    kind: LessonKind.values.byName(j['kind'] as String),
    text: j['text'] as String,
    because: j['because'] as String? ?? '',
    learnedAt: DateTime.parse(j['at'] as String),
  );

  final LessonKind kind;

  /// The rule, as the model reads it: "Keep replies short."
  final String text;

  /// Why Echo learned it, for the user: 'You said "shorter"'.
  final String because;
  final DateTime learnedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'kind': kind.name,
    'text': text,
    'because': because,
    'at': learnedAt.toIso8601String(),
  };
}

/// A message that needed a stronger model than the one that answered it.
class ModelChoice {
  ModelChoice({
    required this.example,
    required this.effort,
    required this.because,
    DateTime? learnedAt,
  }) : learnedAt = learnedAt ?? DateTime.now();

  factory ModelChoice.fromJson(Map<String, dynamic> j) => ModelChoice(
    example: j['example'] as String,
    effort: Effort.values.byName(j['effort'] as String),
    because: j['because'] as String? ?? '',
    learnedAt: DateTime.parse(j['at'] as String),
  );

  /// The message, clipped: similar messages get at least [effort].
  final String example;
  Effort effort;
  final String because;
  DateTime learnedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'example': example,
    'effort': effort.name,
    'because': because,
    'at': learnedAt.toIso8601String(),
  };
}

/// A reply the user liked, kept as an example of what works for them.
class LikedAnswer {
  LikedAnswer({
    required this.question,
    required this.answer,
    DateTime? likedAt,
    this.uses = 0,
  }) : likedAt = likedAt ?? DateTime.now();

  factory LikedAnswer.fromJson(Map<String, dynamic> j) => LikedAnswer(
    question: j['question'] as String,
    answer: j['answer'] as String,
    likedAt: DateTime.parse(j['at'] as String),
    uses: j['uses'] as int? ?? 0,
  );

  final String question;
  final String answer;
  final DateTime likedAt;

  /// How often it has been shown to the model; the review keeps the useful.
  int uses;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'question': question,
    'answer': answer,
    'at': likedAt.toIso8601String(),
    'uses': uses,
  };
}

/// Why the user gave a reply 👎. Each teaches something different.
enum Complaint {
  madeUp('Made things up'),
  tooLong('Too long'),
  tooShort('Too short'),
  wrongLanguage('Wrong language'),
  notHelpful('Not helpful');

  const Complaint(this.label);
  final String label;
}

class LearningStore extends ChangeNotifier {
  LearningStore._(this._file);

  static Future<LearningStore> create() async {
    final Directory support = await getApplicationSupportDirectory();
    return inFile(
      File('${support.path}${Platform.pathSeparator}learning.json'),
    );
  }

  static Future<LearningStore> inFile(File file) async {
    final LearningStore s = LearningStore._(file);
    await s._load();
    return s;
  }

  static const int maxLessons = 12;
  static const int maxModelChoices = 60;
  static const int maxLikedAnswers = 40;

  /// A preference said this many times becomes a lesson; said once with
  /// "always", "from now on" or "stop", it becomes one at once.
  static const int timesToLearn = 2;

  final File _file;
  final List<Lesson> _lessons = <Lesson>[];
  final List<ModelChoice> _choices = <ModelChoice>[];
  final List<LikedAnswer> _liked = <LikedAnswer>[];

  /// Preferences heard but not yet learned, with how often: "length:short".
  final Map<String, int> _heard = <String, int>{};

  DateTime? lastReview;
  String lastReviewSummary = '';

  List<Lesson> get lessons => List<Lesson>.unmodifiable(_lessons);
  List<ModelChoice> get modelChoices =>
      List<ModelChoice>.unmodifiable(_choices.reversed);
  List<LikedAnswer> get likedAnswers =>
      List<LikedAnswer>.unmodifiable(_liked.reversed);
  bool get isEmpty => _lessons.isEmpty && _choices.isEmpty && _liked.isEmpty;

  Future<void> _load() async {
    if (!await _file.exists()) return;
    try {
      final Map<String, dynamic> j =
          jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      for (final dynamic l in j['lessons'] as List<dynamic>? ?? <dynamic>[]) {
        _lessons.add(Lesson.fromJson(l as Map<String, dynamic>));
      }
      for (final dynamic c in j['models'] as List<dynamic>? ?? <dynamic>[]) {
        _choices.add(ModelChoice.fromJson(c as Map<String, dynamic>));
      }
      for (final dynamic a in j['liked'] as List<dynamic>? ?? <dynamic>[]) {
        _liked.add(LikedAnswer.fromJson(a as Map<String, dynamic>));
      }
      (j['heard'] as Map<String, dynamic>? ?? <String, dynamic>{}).forEach(
        (String k, dynamic v) => _heard[k] = v as int,
      );
      final String? at = j['lastReview'] as String?;
      lastReview = at == null ? null : DateTime.parse(at);
      lastReviewSummary = j['lastReviewSummary'] as String? ?? '';
    } on Exception catch (e) {
      debugPrint('Learning file unreadable, starting fresh: $e');
    }
  }

  Future<void> _saving = Future<void>.value();

  /// Waits for pending writes (for tests).
  Future<void> get saved => _saving;

  Future<void> save() {
    notifyListeners();
    final String json = jsonEncode(<String, dynamic>{
      'lessons': _lessons.map((Lesson l) => l.toJson()).toList(),
      'models': _choices.map((ModelChoice c) => c.toJson()).toList(),
      'liked': _liked.map((LikedAnswer a) => a.toJson()).toList(),
      'heard': _heard,
      'lastReview': lastReview?.toIso8601String(),
      'lastReviewSummary': lastReviewSummary,
    });
    return _saving = _saving.then((_) async {
      await _file.parent.create(recursive: true);
      final File tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(_file.path);
    });
  }

  // ---- Lessons ----

  /// Learns [lesson] now, replacing an older one of the same kind (or the
  /// same rule). Returns it, or null if it was already known.
  Future<Lesson?> learn(Lesson lesson) async {
    final bool single =
        lesson.kind != LessonKind.accuracy && lesson.kind != LessonKind.format;
    if (_lessons.any((Lesson l) => l.text == lesson.text)) return null;
    _lessons.removeWhere((Lesson l) => single && l.kind == lesson.kind);
    _lessons.add(lesson);
    while (_lessons.length > maxLessons) {
      _lessons.removeAt(0);
    }
    await save();
    return lesson;
  }

  /// Hears the user's message for preferences. Returns what it learned.
  Future<List<Lesson>> hear(String message) async {
    final List<Lesson> learned = <Lesson>[];
    final bool firm = firmPreference.hasMatch(message);
    for (final Preference pref in preferencesIn(message)) {
      final int n = (_heard[pref.key] ?? 0) + 1;
      _heard[pref.key] = n;
      if (firm || pref.explicit || n >= timesToLearn) {
        _heard.remove(pref.key);
        final Lesson? l = await learn(pref.lesson);
        if (l != null) learned.add(l);
      }
    }
    if (learned.isEmpty && preferencesIn(message).isNotEmpty) await save();
    return learned;
  }

  Future<void> removeLesson(Lesson l) async {
    _lessons.remove(l);
    await save();
  }

  // ---- Model choices ----

  /// Remembers that [message] needed at least [effort].
  Future<void> needsMore(
    String message,
    Effort effort, {
    required String because,
  }) async {
    final String example = clip(message.trim(), 160);
    for (final ModelChoice c in _choices) {
      if (similarity(c.example, example) >= 0.6) {
        if (effort.index > c.effort.index) c.effort = effort;
        c.learnedAt = DateTime.now();
        await save();
        return;
      }
    }
    _choices.add(
      ModelChoice(example: example, effort: effort, because: because),
    );
    while (_choices.length > maxModelChoices) {
      _choices.removeAt(0);
    }
    await save();
  }

  /// The least effort [message] needs, from earlier messages like it.
  Effort effortFloor(String message) {
    Effort floor = Effort.light;
    final Set<String> words = contentWords(message);
    for (final ModelChoice c in _choices) {
      final Set<String> cw = contentWords(c.example);
      final int shared = cw.intersection(words).length;
      final bool alike =
          similarity(c.example, message) >= 0.34 ||
          (shared >= 2 && shared * 2 >= math.min(cw.length, words.length));
      if (alike && c.effort.index > floor.index) floor = c.effort;
    }
    return floor;
  }

  Future<void> removeModelChoice(ModelChoice c) async {
    _choices.remove(c);
    await save();
  }

  // ---- Liked answers ----

  Future<void> like(String question, String answer) async {
    _liked.removeWhere((LikedAnswer a) => a.question == question);
    _liked.add(
      LikedAnswer(question: clip(question, 400), answer: clip(answer, 1200)),
    );
    while (_liked.length > maxLikedAnswers) {
      _liked.removeAt(0);
    }
    await save();
  }

  Future<void> unlike(String question) async {
    final int before = _liked.length;
    _liked.removeWhere((LikedAnswer a) => a.question == clip(question, 400));
    if (_liked.length != before) await save();
  }

  /// The liked answer to the question most like [query], if any is close.
  LikedAnswer? exampleFor(String query) {
    LikedAnswer? best;
    double bestScore = 0.3;
    for (final LikedAnswer a in _liked) {
      final double s = similarity(a.question, query);
      if (s >= bestScore) {
        best = a;
        bestScore = s;
      }
    }
    if (best != null) best.uses++;
    return best;
  }

  Future<void> removeLikedAnswer(LikedAnswer a) async {
    _liked.remove(a);
    await save();
  }

  /// Forgets everything learned.
  Future<void> clear() async {
    _lessons.clear();
    _choices.clear();
    _liked.clear();
    _heard.clear();
    lastReview = null;
    lastReviewSummary = '';
    await save();
  }

  /// The tidy-up part of the daily review: drops model choices not needed
  /// for two months and the least used liked answers beyond the limit.
  /// Returns a summary line for each change.
  Future<List<String>> prune({DateTime? now}) async {
    final DateTime t = now ?? DateTime.now();
    final List<String> done = <String>[];
    final int choices = _choices.length;
    _choices.removeWhere(
      (ModelChoice c) => t.difference(c.learnedAt).inDays > 60,
    );
    if (_choices.length < choices) {
      done.add('Dropped ${choices - _choices.length} old model choices');
    }
    const int keep = 30;
    if (_liked.length > keep) {
      final List<LikedAnswer> ranked = List<LikedAnswer>.of(_liked)
        ..sort((LikedAnswer a, LikedAnswer b) {
          final int byUse = b.uses.compareTo(a.uses);
          return byUse != 0 ? byUse : b.likedAt.compareTo(a.likedAt);
        });
      final Set<LikedAnswer> kept = ranked.take(keep).toSet();
      final int n = _liked.length - keep;
      _liked.retainWhere(kept.contains);
      done.add('Kept the $keep most useful liked answers, dropped $n');
    }
    // Preferences heard once are forgotten at each review, so only ones
    // said again within a day or so are learned.
    _heard.clear();
    if (done.isNotEmpty) await save();
    return done;
  }

  Future<void> markReviewed(String summary, {DateTime? at}) async {
    lastReview = at ?? DateTime.now();
    lastReviewSummary = summary;
    await save();
  }
}

/// A preference heard in a message, and the lesson it teaches.
class Preference {
  const Preference(this.key, this.lesson, {this.explicit = false});

  /// "length:short": the same preference heard twice is learned.
  final String key;
  final Lesson lesson;

  /// Said as a standing instruction ("reply in English"), so learned at once.
  final bool explicit;
}

/// "Always", "from now on", "stop", "never": a standing preference, not a
/// one-off request.
final RegExp firmPreference = RegExp(
  r"\b(always|from now on|in future|going forward|every time|stop|never|don'?t ever|please keep)\b",
  caseSensitive: false,
);

final RegExp _shorter = RegExp(
  r"\b(shorter|too long|be brief|keep (it|them|(your |the )?(answers?|replies|responses)) (short|brief)|short(er)? (answers?|replies|responses)|less detail|tl;?dr|concise|fewer words)\b",
  caseSensitive: false,
);
final RegExp _longer = RegExp(
  r"\b(more detail(ed)?|too short|in detail|longer (answers?|replies)|elaborate|more thorough)\b",
  caseSensitive: false,
);
final RegExp _noEmoji = RegExp(
  r"\b(no|stop using|without|fewer|less|don'?t use|stop with the) emojis?\b",
  caseSensitive: false,
);
final RegExp _bullets = RegExp(
  r"\b(bullet points?|in bullets|as a list|use (a )?list)\b",
  caseSensitive: false,
);
final RegExp _replyIn = RegExp(
  r"\b(?:reply|answer|respond|talk|write|speak)(?: to me)? in (roman urdu|urdu|english|hindi|arabic|french|spanish|german|turkish|punjabi|persian|farsi|chinese|japanese)\b",
  caseSensitive: false,
);

/// The preferences [message] states about replies.
List<Preference> preferencesIn(String message) {
  final List<Preference> out = <Preference>[];
  final String said = '"${clip(message.trim(), 60)}"';
  if (_shorter.hasMatch(message)) {
    out.add(
      Preference(
        'length:short',
        Lesson(
          kind: LessonKind.length,
          text: 'Keep replies short: a few sentences or a short list.',
          because: 'You said $said',
        ),
      ),
    );
  } else if (_longer.hasMatch(message)) {
    out.add(
      Preference(
        'length:long',
        Lesson(
          kind: LessonKind.length,
          text: 'Give detailed, thorough replies.',
          because: 'You said $said',
        ),
      ),
    );
  }
  if (_noEmoji.hasMatch(message)) {
    out.add(
      Preference(
        'emoji:none',
        Lesson(
          kind: LessonKind.emoji,
          text: "Don't use emojis.",
          because: 'You said $said',
        ),
        explicit: true,
      ),
    );
  }
  if (_bullets.hasMatch(message)) {
    out.add(
      Preference(
        'format:bullets',
        Lesson(
          kind: LessonKind.format,
          text: 'Use bullet points for steps, options and lists.',
          because: 'You said $said',
        ),
      ),
    );
  }
  final RegExpMatch? lang = _replyIn.firstMatch(message);
  if (lang != null) {
    final String name = _languageName(lang.group(1)!);
    out.add(
      Preference(
        'language:$name',
        Lesson(
          kind: LessonKind.language,
          text: languageRule(name),
          because: 'You said $said',
        ),
        explicit: true,
      ),
    );
  } else if (looksRomanUrdu(message)) {
    out.add(
      Preference(
        'language:Roman Urdu',
        Lesson(
          kind: LessonKind.language,
          text: languageRule('Roman Urdu'),
          because: 'You write in Roman Urdu',
        ),
      ),
    );
  }
  return out;
}

String _languageName(String raw) => raw
    .toLowerCase()
    .split(' ')
    .map((String w) => w[0].toUpperCase() + w.substring(1))
    .join(' ');

String languageRule(String language) => language == 'Roman Urdu'
    ? 'Reply in Roman Urdu (Urdu written in English letters), the way the '
          'user writes, unless they write in another language.'
    : 'Reply in $language unless the user writes in another language.';

/// Common Urdu words as people type them in English letters.
const Set<String> _romanUrdu = <String>{
  'hai',
  'hain',
  'kya',
  'kar',
  'karo',
  'kardo',
  'mujhe',
  'mera',
  'meri',
  'mere',
  'tum',
  'aap',
  'nahi',
  'nahin',
  'kaise',
  'kaisa',
  'yaar',
  'bhai',
  'acha',
  'achha',
  'theek',
  'thik',
  'kyun',
  'kyu',
  'bata',
  'batao',
  'chahiye',
  'raha',
  'rahi',
  'rahe',
  'gaya',
  'gayi',
  'hoga',
  'kuch',
  'bohat',
  'bahut',
  'sath',
  'saath',
  'abhi',
  'kab',
  'kahan',
  'woh',
  'yeh',
  'apna',
  'apni',
  'liye',
  'lekin',
  'magar',
  'aur',
  'bhi',
  'ka',
  'ki',
  'ko',
  'se',
  'mein',
};

/// Whether [text] reads as Urdu typed in English letters.
bool looksRomanUrdu(String text) {
  final List<String> words = text
      .toLowerCase()
      .split(RegExp(r"[^a-z']+"))
      .where((String w) => w.isNotEmpty)
      .toList();
  if (words.length < 3) return false;
  final int hits = words.where(_romanUrdu.contains).length;
  return hits >= 2 && hits * 4 >= words.length;
}

/// What a 👎 teaches, given its reason and the message it answered.
Lesson? lessonFromComplaint(Complaint c, String question) => switch (c) {
  Complaint.madeUp => Lesson(
    kind: LessonKind.accuracy,
    text:
        'Only state facts you are sure of. If you are not sure, say so '
        'instead of guessing.',
    because: 'You marked a reply as made up',
  ),
  Complaint.tooLong => Lesson(
    kind: LessonKind.length,
    text: 'Keep replies short: a few sentences or a short list.',
    because: 'You marked a reply as too long',
  ),
  Complaint.tooShort => Lesson(
    kind: LessonKind.length,
    text: 'Give detailed, thorough replies.',
    because: 'You marked a reply as too short',
  ),
  Complaint.wrongLanguage => Lesson(
    kind: LessonKind.language,
    text: looksRomanUrdu(question)
        ? languageRule('Roman Urdu')
        : 'Always reply in the same language the user writes in.',
    because: 'You marked a reply as the wrong language',
  ),
  Complaint.notHelpful => null,
};

/// The next effort up from the model tier that answered (0 = Quick).
Effort effortAbove(int tier) => Effort.values[math.min(tier + 1, 2)];

// ---- The daily review ----

/// Memories that say the same thing as a newer one, found without the
/// model. Returns the older of each pair.
List<Memory> nearDuplicates(List<Memory> memories) {
  final List<Memory> byAge = List<Memory>.of(memories)
    ..sort((Memory a, Memory b) => a.createdAt.compareTo(b.createdAt));
  final Set<Memory> older = <Memory>{};
  for (int i = 0; i < byAge.length; i++) {
    for (int j = i + 1; j < byAge.length; j++) {
      if (similarity(byAge[i].text, byAge[j].text) >= 0.6) older.add(byAge[i]);
    }
  }
  return older.toList();
}

const String memoryReviewInstruction =
    'You tidy a personal assistant\'s memory of its user. The memories are '
    'numbered from oldest to newest. Find (1) duplicates: two memories that '
    'say the same thing, and (2) outdated memories: an older one that a newer '
    'one changes or contradicts, like "lives in Lahore" then "moved to '
    'Karachi". Only list clear cases. Reply with JSON only.';

const Map<String, dynamic> memoryReviewFormat = <String, dynamic>{
  'type': 'json_schema',
  'json_schema': <String, dynamic>{
    'name': 'memory_review',
    'schema': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'duplicates': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'integer'},
            'minItems': 2,
            'maxItems': 2,
          },
          'maxItems': 10,
        },
        'outdated': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'integer'},
          'maxItems': 10,
        },
      },
      'required': <String>['duplicates', 'outdated'],
    },
  },
};

/// The numbered list the model reviews, oldest first.
String memoryReviewList(List<Memory> oldestFirst) => <String>[
  for (int i = 0; i < oldestFirst.length; i++)
    '${i + 1}. ${oldestFirst[i].text}',
].join('\n');

/// Words every memory shares, which say nothing about whether two agree.
final Set<String> _reviewNoise = contentWords('user users name');

/// The memories to remove from the model's [reply], keeping only what the
/// memories themselves support: a duplicate must share words with its
/// pair, and an outdated memory must share its subject with a newer one.
/// Never more than a third of them, so a confused model can't empty the
/// memory. [oldestFirst] is the list the model saw.
List<Memory> memoriesToDrop(String reply, List<Memory> oldestFirst) {
  final Map<String, dynamic>? j = _jsonIn(reply);
  if (j == null) return const <Memory>[];
  final int n = oldestFirst.length;
  Memory? at(dynamic i) =>
      i is int && i >= 1 && i <= n ? oldestFirst[i - 1] : null;
  final Set<Memory> drop = <Memory>{};
  for (final dynamic pair in j['duplicates'] as List<dynamic>? ?? <dynamic>[]) {
    if (pair is! List || pair.length != 2) continue;
    final Memory? a = at(pair[0]);
    final Memory? b = at(pair[1]);
    if (a == null || b == null || a == b) continue;
    if (similarity(a.text, b.text) < 0.25) continue;
    // Keep the newer wording.
    drop.add(oldestFirst.indexOf(a) < oldestFirst.indexOf(b) ? a : b);
  }
  for (final dynamic i in j['outdated'] as List<dynamic>? ?? <dynamic>[]) {
    final Memory? old = at(i);
    if (old == null) continue;
    final Set<String> subject = contentWords(old.text).difference(_reviewNoise);
    final bool replaced = oldestFirst
        .skip(oldestFirst.indexOf(old) + 1)
        .any(
          (Memory newer) =>
              contentWords(newer.text).intersection(subject).isNotEmpty &&
              similarity(old.text, newer.text) >= 0.15,
        );
    if (replaced) drop.add(old);
  }
  return drop.take((n / 3).ceil()).toList();
}

Map<String, dynamic>? _jsonIn(String reply) {
  final int start = reply.indexOf('{');
  final int end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    return jsonDecode(reply.substring(start, end + 1)) as Map<String, dynamic>;
  } on FormatException {
    return null;
  }
}

/// Whether the daily review is due: learning on, not reviewed in the last
/// 20 hours.
bool reviewDue(LearningStore s, {DateTime? now}) {
  final DateTime? last = s.lastReview;
  return last == null ||
      (now ?? DateTime.now()).difference(last) >= const Duration(hours: 20);
}
