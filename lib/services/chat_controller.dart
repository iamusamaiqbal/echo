import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import 'agent.dart';
import 'assistant.dart';
import 'calculator.dart';
import 'chat_search.dart';
import 'catalog.dart';
import 'chat_store.dart';
import 'learning.dart';
import 'memory_store.dart';
import 'settings.dart';

/// Rough characters per token for budgeting. Real tokenization varies by
/// language (English ~4, code ~3, CJK ~1.5); erring low keeps us under the
/// context window.
const double charsPerToken = 3.0;

/// Builds the message list sent to the model: the system prompt, then as many
/// of the most recent [history] messages as fit in [tokenBudget]. The newest
/// message is always kept, even if it alone exceeds the budget.
List<LlamaChatMessage> buildPrompt({
  required String systemPrompt,
  required List<Message> history,
  required int tokenBudget,
}) {
  int remaining = (tokenBudget * charsPerToken).floor() - systemPrompt.length;
  final List<LlamaChatMessage> kept = <LlamaChatMessage>[];
  for (int i = history.length - 1; i >= 0; i--) {
    final Message m = history[i];
    if (m.text.isEmpty) continue;
    if (kept.isNotEmpty && m.text.length > remaining) break;
    remaining -= m.text.length;
    kept.add(
      LlamaChatMessage.fromText(
        role: m.role == Role.user
            ? LlamaChatRole.user
            : LlamaChatRole.assistant,
        text: m.text,
      ),
    );
  }
  // A transcript must not start with an assistant turn after the system
  // prompt; some chat templates reject it.
  while (kept.isNotEmpty && kept.last.roleEnum == LlamaChatRole.assistant) {
    kept.removeLast();
  }
  return <LlamaChatMessage>[
    LlamaChatMessage.fromText(role: LlamaChatRole.system, text: systemPrompt),
    ...kept.reversed,
  ];
}

/// [prompt] with [notes] added to the end of its last user message, the
/// place a small model reads most closely.
List<LlamaChatMessage> withNotes(List<LlamaChatMessage> prompt, String notes) {
  if (notes.isEmpty) return prompt;
  final int last = prompt.lastIndexWhere(
    (LlamaChatMessage m) => m.roleEnum == LlamaChatRole.user,
  );
  if (last < 0) return prompt;
  return <LlamaChatMessage>[
    ...prompt.take(last),
    LlamaChatMessage.fromText(
      role: LlamaChatRole.user,
      text: '${prompt[last].content}\n\n$notes',
    ),
    ...prompt.skip(last + 1),
  ];
}

/// How many characters the typewriter reveals on one tick, given how many
/// are waiting. One-by-one when the model is slow; faster when it is ahead,
/// so the display never lags far behind.
int typewriterStep(int backlog) =>
    backlog <= 0 ? 0 : math.max(1, (backlog / 12).ceil());

/// The open conversation, the agent that answers in it, and Echo's memory.
class ChatController extends ChangeNotifier {
  ChatController(
    this._store,
    this._assistant,
    this._settings,
    this._memory,
    this._search, {
    ModelShelf? models,
    LearningStore? learning,
  }) : _models = models, // ignore: prefer_initializing_formals
       _lessons = learning; // ignore: prefer_initializing_formals

  final ChatStore _store;
  final Assistant _assistant;
  final Settings _settings;
  final MemoryStore _memory;
  final ChatSearch _search;
  final ModelShelf? _models;
  final LearningStore? _lessons;

  /// The learning store when learning is on, for this chat.
  LearningStore? _learningFor(Conversation c) =>
      _settings.learningEnabled && !c.temporary ? _lessons : null;

  /// What the user's last message taught, shown under the reply.
  List<String> _justLearned = <String>[];

  /// Time between typewriter ticks. ~60 characters a second at one per tick.
  static const Duration tick = Duration(milliseconds: 33);

  /// The chat keeps at least this many latest messages word for word when
  /// older ones are summarized.
  static const int keepVerbatim = 4;

  Conversation? current;

  /// What Echo is doing before the first words of a reply, for the status
  /// line: reading the conversation, searching chats, summarizing.
  String status = 'Thinking…';

  bool _generating = false;
  bool _stopRequested = false;
  StreamSubscription<LlamaCompletionChunk>? _generation;
  Message? _reply;
  Conversation? _replyIn;
  String? _replyTo;
  String _pending = '';
  bool _thinkingChanged = false;
  bool _streamDone = false;
  Timer? _ticker;
  Future<void>? _learning;
  bool _disposed = false;

  bool get isGenerating => _generating;

  /// Ticks each time the reply being written gets new words or thinking.
  /// Only the reply listens to it, so the rest of the chat isn't rebuilt
  /// 30 times a second while Echo writes. [notifyListeners] is kept for
  /// changes to the chat itself: a reply starting or ending, the status.
  final ValueNotifier<int> typed = ValueNotifier<int>(0);

  /// True while learning from the last message, in the background.
  bool get isLearning => _learning != null;
  List<Message> get messages => current?.messages ?? const <Message>[];

  /// Extra tokens a reply may spend thinking before it answers.
  static const int thinkingBudget = 1024;

  bool get isTemporary => current?.temporary ?? false;

  void open(Conversation c) {
    if (_generating) return;
    current = c;
    notifyListeners();
  }

  /// Starts a new chat. A [temporary] one is never saved, doesn't use
  /// memories or earlier chats, and teaches Echo nothing.
  void newChat({bool temporary = false}) {
    if (_generating) return;
    current = temporary ? _store.newConversation(temporary: true) : null;
    notifyListeners();
  }

  Future<void> send(String text) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty || _generating || !_assistant.isReady) return;
    final Conversation c = current ??= _store.newConversation();
    if (!c.temporary &&
        (c.messages.isEmpty || shouldRetitle(c.title, trimmed))) {
      c.title = _titleFrom(trimmed);
    }
    c.messages.add(Message(role: Role.user, text: trimmed));
    _justLearned = <String>[
      for (final Lesson l
          in await _learningFor(c)?.hear(trimmed) ?? const <Lesson>[])
        l.text,
    ];

    final MemoryCommand? cmd = _settings.memoryEnabled && !c.temporary
        ? parseMemoryCommand(trimmed)
        : null;
    if (cmd != null) {
      await _runCommand(c, cmd);
    } else {
      await _generate(c, trimmed);
    }
  }

  /// Replaces the last reply with a new one.
  Future<void> regenerate({bool learn = true}) async {
    final Conversation? c = current;
    if (c == null || _generating || !_assistant.isReady) return;
    Message? old;
    if (c.messages.isNotEmpty && c.messages.last.role == Role.assistant) {
      old = c.messages.removeLast();
    }
    final Message? lastUser = c.messages.lastWhereOrNull(
      (Message m) => m.role == Role.user,
    );
    if (lastUser == null) return;
    // Asking again means the answer wasn't good enough: messages like this
    // go to a stronger model from now on.
    final int tier = _tierOf(old);
    if (learn && old != null && tier >= 0) {
      await _learningFor(c)?.needsMore(
        lastUser.text,
        effortAbove(tier),
        because: 'You asked again after ${modelCatalog[tier].name} answered',
      );
    }
    _justLearned = <String>[];
    await _generate(c, lastUser.text);
  }

  /// The catalog tier of the model that wrote [reply] (0 = Quick), or -1.
  int _tierOf(Message? reply) {
    final String name = reply?.model ?? '';
    final int byName = modelCatalog.indexWhere((ModelInfo m) => m.name == name);
    if (byName >= 0) return byName;
    return modelCatalog.indexWhere(
      (ModelInfo m) => m.id == _settings.activeModelId,
    );
  }

  /// Records the user's 👍 (1), 👎 (-1) or neither (0) on [reply], with why
  /// for a 👎, and learns from it. Returns what Echo learned, for a short
  /// confirmation.
  Future<String?> rate(Message reply, int rating, {Complaint? why}) async {
    final Conversation? c = current;
    if (c == null) return null;
    final int at = c.messages.indexOf(reply);
    if (at <= 0) return null;
    final Message? question = c.messages
        .sublist(0, at)
        .lastWhereOrNull((Message m) => m.role == Role.user);
    reply.rating = rating;
    notifyListeners();
    unawaited(_store.save(c));
    final LearningStore? learning = _learningFor(c);
    if (learning == null || question == null) return null;
    if (rating > 0) {
      await learning.like(question.text, reply.text);
      return 'Echo will answer similar questions like this.';
    }
    await learning.unlike(question.text);
    if (rating == 0 || why == null) return null;
    String? learned;
    final Lesson? lesson = lessonFromComplaint(why, question.text);
    if (lesson != null && await learning.learn(lesson) != null) {
      learned = lesson.text;
    }
    final int tier = _tierOf(reply);
    if ((why == Complaint.madeUp || why == Complaint.notHelpful) && tier >= 0) {
      await learning.needsMore(
        question.text,
        effortAbove(tier),
        because: '${why.label}, from ${modelCatalog[tier].name}',
      );
      learned ??= 'Questions like this will go to a stronger model.';
    }
    return learned ?? 'Thanks, noted.';
  }

  /// The reply paused because Echo went to the background (iPhone: the GPU
  /// can't be used there), to be finished by [resumePaused].
  Message? pausedReply;
  String _lastSystemPrompt = '';
  double _lastTemperature = 0.7;
  int _lastMaxTokens = 1024;

  /// The chat the reply being written belongs to.
  Conversation? get replyingIn => _generating ? _replyIn : null;

  /// The reply being written, if any.
  Message? get replyInProgress => _generating ? _reply : null;

  /// Pauses the reply being written, keeping what's there.
  void pauseForBackground() {
    final Message? reply = _reply;
    if (!_generating || reply == null) return;
    pausedReply = reply;
    // Nothing to learn from half a reply.
    _replyTo = null;
    stop();
  }

  /// Finishes a reply paused by [pauseForBackground]: it carries on from
  /// where it stopped, or starts again if it had barely begun.
  Future<void> resumePaused() async {
    final Message? r = pausedReply;
    if (r == null || _generating) return;
    pausedReply = null;
    final Conversation? c = current;
    if (c == null ||
        c.messages.isEmpty ||
        !identical(c.messages.last, r) ||
        !_assistant.isReady) {
      return;
    }
    final String partial = r.text == pausedText ? '' : r.text;
    if (partial.trim().length < 40 || _lastSystemPrompt.isEmpty) {
      r.text = '';
      await regenerate(learn: false);
      return;
    }
    c.messages.removeLast();
    final List<Message> history = List<Message>.of(
      c.messages.sublist(c.summarizedCount.clamp(0, c.messages.length)),
    );
    _stopRequested = false;
    _setStatus('Finishing…');
    _begin(c, r, null);
    final List<LlamaChatMessage> prompt = buildPrompt(
      systemPrompt: '$_lastSystemPrompt\n\n${continueInstruction(partial)}',
      history: history,
      tokenBudget: Assistant.contextSize - _lastMaxTokens,
    );
    bool first = true;
    _generation = _assistant
        .reply(
          prompt,
          maxTokens: _lastMaxTokens,
          temperature: _lastTemperature,
          thinking: false,
        )
        .listen(
          (LlamaCompletionChunk chunk) {
            if (chunk.text.isEmpty) return;
            _pending += first
                ? joinContinuation(partial, chunk.text)
                : chunk.text;
            first = false;
          },
          onError: (Object e) {
            _streamDone = true;
            _generation = null;
          },
          onDone: () {
            _streamDone = true;
            _generation = null;
          },
          cancelOnError: true,
        );
    _startTicker();
  }

  /// Shown in a reply paused before it wrote anything.
  static const String pausedText =
      '_(Paused. It finishes when you come back.)_';

  /// Stops the reply: whatever the model has produced shows at once.
  void stop() {
    if (!_generating) return;
    _stopRequested = true;
    _assistant.stop();
    final Message? reply = _reply;
    if (reply != null && _pending.isNotEmpty) {
      reply.text += _pending;
      _pending = '';
      notifyListeners();
    }
  }

  Future<void> _runCommand(Conversation c, MemoryCommand cmd) async {
    final Message reply = Message(role: Role.assistant);
    _begin(c, reply, null);
    switch (cmd) {
      case RememberCommand(:final String subject):
        final Memory? m = await _memory.add(toUserFact(subject));
        _pending = m == null
            ? 'I already knew that. 🙂'
            : 'Got it. I\'ll remember that.';
        if (m != null) reply.note = 'Remembered: ${m.text}';
      case ForgetCommand(:final String subject):
        final int n = await _memory.forget(subject);
        _pending = n == 0
            ? 'I don\'t have anything saved about that.'
            : 'Done. I\'ve forgotten that.';
        if (n > 0) reply.note = 'Removed $n memor${n == 1 ? 'y' : 'ies'}';
      case RenameCommand(:final String subject):
        _settings.assistantName = subject;
        // An earlier version could save "User's name is Echo" from this.
        for (final Memory m in _memory.all) {
          if (RegExp(
            '\\b${RegExp.escape(subject)}\\b',
            caseSensitive: false,
          ).hasMatch(m.text)) {
            await _memory.remove(m);
          }
        }
        _pending = 'Got it. I\'m $subject from now on. 🙂';
        reply.note = 'Name changed to $subject';
    }
    _streamDone = true;
    _startTicker();
  }

  void _setStatus(String s) {
    status = s;
    if (!_disposed) notifyListeners();
  }

  Future<void> _generate(Conversation c, String userText) async {
    await _stopLearning();
    final Message reply = Message(role: Role.assistant);
    _stopRequested = false;
    _setStatus('Thinking…');
    _begin(c, reply, userText);
    // Numbers go to the calculator, and so does a follow-up on a reply
    // that used it ("continue", "it should be 50 kg"): small models redo
    // the sums in their heads otherwise, and repeat a wrong answer.
    final int n = c.messages.length;
    final bool calculate =
        needsCalculation(userText) ||
        (n >= 3 &&
            c.messages[n - 3].calculations.isNotEmpty &&
            continuesCalculation(userText));
    // The agent judges the message once: it decides which model answers
    // and whether that model thinks first.
    final Effort judged = calculate
        ? Effort.heavy
        : judgeEffort(userText, followUp: c.messages.length > 2);
    // What earlier messages like this one needed, learned from retries and
    // 👎, can only raise the effort.
    final Effort floor = _learningFor(c)?.effortFloor(userText) ?? Effort.light;
    final Effort effort = floor.index > judged.index ? floor : judged;
    await _route(reply, effort);
    final int replyBudget = _settings.profile.maxTokens.clamp(192, 3072);

    try {
      // 1. Keep long chats inside the context window by summarizing the
      //    oldest messages rather than dropping them.
      await _compactIfNeeded(c, Assistant.contextSize - replyBudget);

      // 2. Find what Echo knows that bears on this message.
      List<Memory> memories = const <Memory>[];
      List<PastChat> past = const <PastChat>[];
      if (!c.temporary && !_stopRequested) {
        final bool useMemory = _settings.memoryEnabled && !_memory.isEmpty;
        final bool usePast =
            _settings.chatHistoryEnabled &&
            _store.conversations.any((Conversation o) => o.id != c.id);
        if (useMemory || usePast) {
          // The user's own words always count, so a poor rewrite can't
          // lose what they asked about.
          final String rewritten = await _searchQuery(c, userText);
          final String query = rewritten == userText
              ? userText
              : '$userText $rewritten';
          if (useMemory) {
            final Set<String> byMeaning = await _search.relatedMemories(
              query,
              _memory.all,
            );
            memories = _memory.relevant(
              query,
              limit: maxMemoriesInPrompt,
              alsoIds: byMeaning,
            );
          }
          if (usePast && !_stopRequested) {
            _setStatus('Searching your chats…');
            past = await _search.find(query, exclude: c.id);
          }
        }
      }

      final AgentPlan p = planReply(
        profile: _settings.profile,
        memories: memories,
        pastChats: past,
        chatSummary: c.summary,
        temporary: c.temporary,
        now: DateTime.now(),
        creativity: _settings.temperature,
        lessons: <String>[
          for (final Lesson l in _learningFor(c)?.lessons ?? const <Lesson>[])
            l.text,
        ],
        likedExample: switch (_learningFor(c)?.exampleFor(userText)) {
          final LikedAnswer a => (a.question, a.answer),
          null => null,
        },
      );
      reply.sources = List<Source>.of(p.sources);
      if (_stopRequested) {
        _streamDone = true;
        _startTicker();
        return;
      }

      // 3. Numbers: the model writes the working, Echo computes it exactly.
      final String systemPrompt = p.systemPrompt;
      String notes = '';
      if (calculate) {
        _setStatus('Calculating…');
        final List<Calculation> steps = await _calculate(c);
        if (_stopRequested) {
          _streamDone = true;
          _startTicker();
          return;
        }
        if (steps.isNotEmpty) {
          reply.calculations = steps;
          notes = calculationNotes(steps);
          notifyListeners();
        }
      }
      _lastSystemPrompt = notes.isEmpty
          ? systemPrompt
          : '$systemPrompt\n\n$notes';
      _lastTemperature = p.temperature;
      _lastMaxTokens = p.maxTokens;
      _setStatus(p.sources.isEmpty ? 'Thinking…' : 'Putting it together…');
      // Thinking gets room of its own, so it can't use up the answer's, but
      // at least 1024 tokens stay for the conversation.
      final int thinkingRoom = math.max(
        p.maxTokens,
        math.min(p.maxTokens + thinkingBudget, Assistant.contextSize - 1024),
      );
      final bool think =
          _settings.thinking &&
          effort == Effort.heavy &&
          !noThinkingModels.contains(_settings.activeModelId);
      final int answerRoom = think ? thinkingRoom : p.maxTokens;
      final List<LlamaChatMessage> prompt = withNotes(
        buildPrompt(
          systemPrompt: systemPrompt,
          history: c.messages.sublist(
            c.summarizedCount.clamp(0, c.messages.length),
          ),
          tokenBudget: Assistant.contextSize - answerRoom - notes.length ~/ 3,
        ),
        notes,
      );

      // Answering again after thinking went nowhere: the working moves into
      // the reply, so a hard question still gets worked out.
      final List<LlamaChatMessage> showWork = <LlamaChatMessage>[
        LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text:
              '${prompt.first.content}\n\nThis needs care: work it out in '
              'a few short numbered steps, check the result, then give the '
              'answer on its own line.',
        ),
        ...prompt.skip(1),
      ];

      void run({required bool thinking, bool retry = false}) {
        _generation = _assistant
            .reply(
              retry ? showWork : prompt,
              maxTokens: thinking ? thinkingRoom : p.maxTokens,
              temperature: p.temperature,
              thinking: thinking,
            )
            .listen(
              (LlamaCompletionChunk chunk) {
                _pending += chunk.text;
                if (chunk.thinking.isNotEmpty) {
                  reply.thinking += chunk.thinking;
                  _thinkingChanged = true;
                  // Going in circles: stop, and answer without thinking.
                  if (thinking &&
                      reply.text.isEmpty &&
                      _pending.trim().isEmpty &&
                      thinkingRunaway(reply.thinking)) {
                    _assistant.stop();
                  }
                }
              },
              onError: (Object e) {
                final String msg = e is LlamaException ? e.message : '$e';
                _pending += '${reply.text.isEmpty ? '' : '\n\n'}⚠️ $msg';
                _streamDone = true;
                _generation = null;
              },
              onDone: () {
                _generation = null;
                // Small models can think until they run out of room and never
                // answer. Answer again without thinking rather than show
                // nothing.
                if (thinking &&
                    !_stopRequested &&
                    reply.text.trim().isEmpty &&
                    _pending.trim().isEmpty) {
                  _pending = '';
                  _setStatus('Answering…');
                  run(thinking: false, retry: effort == Effort.heavy);
                  return;
                }
                _streamDone = true;
              },
              cancelOnError: true,
            );
      }

      run(thinking: think);
    } on Exception catch (e) {
      final String msg = e is LlamaException ? e.message : '$e';
      _pending += '⚠️ $msg';
      _streamDone = true;
    }
    _startTicker();
  }

  /// Switches to the model best suited to [effort] when Echo picks models
  /// and more than one is downloaded. The conversation carries over: every
  /// reply's prompt is built from the chat itself, whichever model reads it.
  Future<void> _route(Message reply, Effort effort) async {
    final ModelShelf? shelf = _models;
    if (shelf == null || !_settings.autoModel) return;
    final List<ModelInfo> installed = shelf.installedModels;
    if (installed.length < 2) return;
    final String? id = chooseModel(
      installed: <String, int>{
        for (final ModelInfo m in installed) m.id: modelCatalog.indexOf(m),
      },
      loaded: _settings.activeModelId,
      effort: effort,
    );
    final ModelInfo? m = modelById(id);
    final String? path = id == null ? null : shelf.pathFor(id);
    if (m == null || path == null) return;
    reply.model = m.name;
    if (_assistant.isLoaded(path)) {
      _settings.activeModelId = id;
      return;
    }
    _setStatus('Handing over to ${m.name}…');
    final String? previous = _settings.activeModelId;
    await _assistant.load(path);
    if (_assistant.isReady) {
      _settings.activeModelId = id;
      return;
    }
    // The bigger model failed to load (e.g. not enough memory): go back.
    reply.model = modelById(previous)?.name ?? '';
    final String? back = previous == null ? null : shelf.pathFor(previous);
    if (back != null) await _assistant.load(back);
  }

  /// The search query for [userText]. A message that follows others is
  /// rewritten by the model to stand on its own, so "what about hotels?"
  /// searches for hotels on the trip being discussed.
  Future<String> _searchQuery(Conversation c, String userText) async {
    final List<Message> earlier = c.messages
        .where((Message m) => m.text.isNotEmpty)
        .toList();
    // The last one is the message being answered.
    if (earlier.length <= 1) return userText;
    _setStatus('Reading the conversation…');
    final List<Message> recent = earlier.sublist(
      math.max(0, earlier.length - 6),
    );
    try {
      final String out = await _assistant
          .reply(
            <LlamaChatMessage>[
              const LlamaChatMessage.fromText(
                role: LlamaChatRole.system,
                text: queryRewriteInstruction,
              ),
              LlamaChatMessage.fromText(
                role: LlamaChatRole.user,
                text:
                    'Conversation:\n${transcript(recent, each: 400)}\n\n'
                    'Search query for the last user message:',
              ),
            ],
            maxTokens: 48,
            temperature: 0,
            thinking: false,
          )
          .text();
      final String? q = cleanQuery(out);
      if (q != null) return q;
    } on Exception catch (e) {
      debugPrint('Query rewrite failed: $e');
    }
    return fallbackQuery(userText, <String>[
      for (final Message m in earlier.take(earlier.length - 1))
        if (m.role == Role.user) m.text,
    ]);
  }

  /// When the messages not yet summarized would fill most of [budgetTokens],
  /// folds all but the latest few into [Conversation.summary].
  Future<void> _compactIfNeeded(Conversation c, int budgetTokens) async {
    final List<Message> all = c.messages
        .where((Message m) => m.text.isNotEmpty)
        .toList();
    final int from = c.summarizedCount.clamp(0, c.messages.length);
    final int live = c.messages
        .skip(from)
        .fold(0, (int n, Message m) => n + m.text.length);
    // Leave room for the system prompt and its notes.
    if (live <= budgetTokens * charsPerToken * 0.6 ||
        all.length <= keepVerbatim) {
      return;
    }
    // Fold everything before the last [keepVerbatim] non-empty messages.
    final Message firstKept = all[all.length - keepVerbatim];
    final int foldEnd = c.messages.indexOf(firstKept);
    if (foldEnd <= from) return;
    _setStatus('Summarizing the earlier part of this chat…');
    String fold = transcript(c.messages.sublist(from, foldEnd));
    // The text to fold must itself fit in the context window.
    final int maxChars = ((Assistant.contextSize - 600) * charsPerToken)
        .floor();
    if (fold.length > maxChars) fold = fold.substring(fold.length - maxChars);
    try {
      final String out = await _assistant
          .reply(
            <LlamaChatMessage>[
              const LlamaChatMessage.fromText(
                role: LlamaChatRole.system,
                text: compactionInstruction,
              ),
              LlamaChatMessage.fromText(
                role: LlamaChatRole.user,
                text:
                    '${c.summary.isEmpty ? '' : 'Summary so far: ${c.summary}\n\n'}'
                    'Messages to add:\n$fold',
              ),
            ],
            maxTokens: 220,
            temperature: 0.2,
            thinking: false,
          )
          .text();
      if (_stopRequested || out.trim().isEmpty) return;
      c.summary = clip(out.trim(), 1200);
      c.summarizedCount = foldEnd;
      await _store.save(c);
    } on Exception catch (e) {
      // Without a summary the oldest messages are left out, as before.
      debugPrint('Summarizing the chat failed: $e');
    }
  }

  void _begin(Conversation c, Message reply, String? userText) {
    c.messages.add(reply);
    _reply = reply;
    _replyIn = c;
    _replyTo = userText;
    _pending = '';
    _streamDone = false;
    _generating = true;
    notifyListeners();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(tick, (_) => _onTick());
  }

  void _onTick() {
    final Message? reply = _reply;
    if (reply == null || _disposed) return;
    bool changed = _thinkingChanged;
    _thinkingChanged = false;
    int n = typewriterStep(_pending.length);
    if (n > 0) {
      // Never split an emoji (a UTF-16 surrogate pair) across two ticks.
      if (n < _pending.length &&
          _pending.codeUnitAt(n - 1) >= 0xD800 &&
          _pending.codeUnitAt(n - 1) <= 0xDBFF) {
        n++;
      }
      reply.text += _pending.substring(0, n);
      _pending = _pending.substring(n);
      changed = true;
    }
    if (_pending.isEmpty && _streamDone) {
      _ticker?.cancel();
      _ticker = null;
      _complete();
      return;
    }
    if (changed) typed.value++;
  }

  void _complete() {
    final Message reply = _reply!;
    final Conversation c = _replyIn!;
    final String? userText = _replyTo;
    if (identical(reply, pausedReply)) {
      // Paused for the background: finished later, not tidied now.
      if (reply.text.trim().isEmpty) reply.text = pausedText;
      _generating = false;
      _reply = null;
      status = 'Thinking…';
      unawaited(_store.save(c));
      if (!_disposed) notifyListeners();
      return;
    }
    reply.text = tidyReply(reply.text);
    // Never leave a reply blank, even when it only thought.
    if (reply.text.isEmpty) {
      reply.text = _stopRequested
          ? '_(Stopped)_'
          : '_No answer came back. Tap retry to try again._';
      if (reply.thinking.isEmpty) reply.sources = <Source>[];
    }
    if (_justLearned.isNotEmpty) {
      reply.note = 'Learned: ${_justLearned.join(' · ')}';
      _justLearned = <String>[];
    }
    _generating = false;
    _reply = null;
    status = 'Thinking…';
    unawaited(_store.save(c));
    if (!_disposed) notifyListeners();
    if (c.temporary) return;

    // In the background: learn from the message, then index the exchange
    // for past-chat search. The user's next message cancels the learning.
    final bool learn =
        userText != null &&
        _settings.memoryEnabled &&
        worthLearningFrom(userText);
    _learning =
        () async {
          if (learn) await _learn(c, reply, userText);
          if (_settings.chatHistoryEnabled) {
            try {
              await _search.indexChat(c);
            } on Exception catch (e) {
              debugPrint('Indexing the chat failed: $e');
            }
          }
        }().whenComplete(() {
          _learning = null;
          if (!_disposed) notifyListeners();
        });
    notifyListeners();
  }

  /// Asks the model, in the background, for facts worth remembering from
  /// [userText], and saves the new ones. The model decides what is worth
  /// keeping, as the big assistants do.
  Future<void> _learn(Conversation c, Message reply, String userText) async {
    final List<LlamaChatMessage> prompt = <LlamaChatMessage>[
      LlamaChatMessage.fromText(
        role: LlamaChatRole.system,
        text: memoryExtractionPrompt(_memory.all),
      ),
      LlamaChatMessage.fromText(role: LlamaChatRole.user, text: userText),
    ];
    String out;
    try {
      out = await _assistant
          .reply(
            prompt,
            maxTokens: 160,
            temperature: 0.1,
            thinking: false,
            responseFormat: memoryExtractionFormat,
          )
          .text();
    } on LlamaUnsupportedException {
      // A runtime without constrained JSON: ask nicely instead.
      out = await _assistant
          .reply(
            <LlamaChatMessage>[
              ...prompt,
              const LlamaChatMessage.fromText(
                role: LlamaChatRole.user,
                text: 'Reply only with JSON: {"facts": ["..."]}',
              ),
            ],
            maxTokens: 160,
            temperature: 0.1,
            thinking: false,
          )
          .text();
    } on Exception catch (e) {
      debugPrint('Memory extraction skipped: $e');
      return;
    }
    final List<String> saved = <String>[];
    for (final String fact in parseFacts(out)) {
      if (!groundedIn(fact, userText) || _aboutAssistant(fact, userText)) {
        debugPrint('Not remembering an unsupported fact: $fact');
        continue;
      }
      final Memory? m = await _memory.add(fact);
      if (m != null) saved.add(m.text);
    }
    if (saved.isEmpty) return;
    final String remembered = 'Remembered: ${saved.join(' · ')}';
    reply.note = reply.note.isEmpty ? remembered : '${reply.note}\n$remembered';
    await _store.save(c);
  }

  /// A "fact" that is really about the assistant, like "User's name is Echo"
  /// from "your name is Echo".
  bool _aboutAssistant(String fact, String userText) {
    final String name = _settings.assistantName.toLowerCase();
    final String f = fact.toLowerCase();
    return f.contains(name) ||
        f.contains('assistant') ||
        (RegExp(r'\byour name\b', caseSensitive: false).hasMatch(userText) &&
            f.contains('name'));
  }

  /// Asks the model to set up the arithmetic in the latest message as
  /// named steps, and works them out. Empty when there is nothing to
  /// calculate or the model's steps don't parse.
  Future<List<Calculation>> _calculate(Conversation c) async {
    // Only what the user said: an earlier reply may hold a wrong set-up,
    // and a small model copies it.
    final List<Message> asked = c.messages
        .where((Message m) => m.role == Role.user)
        .toList();
    final List<LlamaChatMessage> prompt = buildPrompt(
      systemPrompt: calculationInstruction,
      history: asked.sublist(math.max(0, asked.length - 4)),
      tokenBudget: Assistant.contextSize - 768,
    );
    Future<List<Calculation>> once(double temperature) async {
      String out;
      try {
        out = await _assistant
            .reply(
              prompt,
              maxTokens: 640,
              temperature: temperature,
              thinking: false,
              responseFormat: calculationFormat,
            )
            .text();
      } on LlamaUnsupportedException {
        out = await _assistant
            .reply(
              prompt,
              maxTokens: 640,
              temperature: temperature,
              thinking: false,
            )
            .text();
      }
      return runCalculation(out);
    }

    // A small model's set-up mistakes vary from try to try, so Echo sets the
    // problem up more than once and keeps the answer most tries agree on.
    // Two tries that agree are enough; otherwise a third breaks the tie.
    try {
      final List<List<Calculation>> tries = <List<Calculation>>[];
      for (int k = 0; k < calculationTries && !_stopRequested; k++) {
        tries.add(await once(k == 0 ? 0.1 : 0.7));
        if (tries.length == 2 && sameAnswer(tries[0], tries[1])) break;
      }
      return pickConsensus(tries);
    } on Exception catch (e) {
      debugPrint('Calculator skipped: $e');
      return const <Calculation>[];
    }
  }

  /// Cancels background learning so the user's next message goes first.
  Future<void> _stopLearning() async {
    final Future<void>? learning = _learning;
    if (learning == null) return;
    _assistant.stop();
    try {
      await learning;
    } on Exception {
      // Cancelled mid-way: nothing to save.
    }
  }

  /// The daily self-review: tidies the memory (duplicates, then whatever
  /// a newer memory has replaced, checked against the memories themselves)
  /// and forgets stale learned notes. Runs as background learning, so the
  /// user's next message cancels it. Returns what changed, or null when it
  /// did not run.
  Future<String?> reviewNow() async {
    final LearningStore? lessons = _lessons;
    if (lessons == null || !_settings.learningEnabled) return null;
    if (_generating || _learning != null || !_assistant.isReady) return null;
    final Completer<String?> done = Completer<String?>();
    _learning =
        () async {
              done.complete(await _review(lessons));
            }()
            .catchError((Object e) {
              debugPrint('The review stopped: $e');
              if (!done.isCompleted) done.complete(null);
            })
            .whenComplete(() {
              _learning = null;
              if (!_disposed) notifyListeners();
            });
    notifyListeners();
    return done.future;
  }

  Future<String> _review(LearningStore lessons) async {
    final List<String> changes = <String>[];
    int merged = 0;
    for (final Memory m in nearDuplicates(_memory.all)) {
      await _memory.remove(m);
      merged++;
    }
    final List<Memory> oldestFirst = List<Memory>.of(_memory.all)
      ..sort((Memory a, Memory b) => a.createdAt.compareTo(b.createdAt));
    int outdated = 0;
    if (oldestFirst.length >= 2) {
      final List<LlamaChatMessage> prompt = <LlamaChatMessage>[
        const LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: memoryReviewInstruction,
        ),
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: memoryReviewList(oldestFirst.take(60).toList()),
        ),
      ];
      String out = '';
      try {
        out = await _assistant
            .reply(
              prompt,
              maxTokens: 200,
              temperature: 0.1,
              thinking: false,
              responseFormat: memoryReviewFormat,
            )
            .text();
      } on LlamaUnsupportedException {
        out = await _assistant
            .reply(
              <LlamaChatMessage>[
                ...prompt,
                const LlamaChatMessage.fromText(
                  role: LlamaChatRole.user,
                  text:
                      'Reply only with JSON: '
                      '{"duplicates": [[1, 2]], "outdated": [3]}',
                ),
              ],
              maxTokens: 200,
              temperature: 0.1,
              thinking: false,
            )
            .text();
      }
      for (final Memory m in memoriesToDrop(
        out,
        oldestFirst.take(60).toList(),
      )) {
        await _memory.remove(m);
        outdated++;
      }
    }
    if (merged > 0) {
      changes.add(
        'Merged $merged repeated ${merged == 1 ? 'memory' : 'memories'}',
      );
    }
    if (outdated > 0) {
      changes.add(
        'Removed $outdated out-of-date ${outdated == 1 ? 'memory' : 'memories'}',
      );
    }
    changes.addAll(await lessons.prune());
    final String summary = changes.isEmpty
        ? 'Nothing needed tidying'
        : changes.join(' · ');
    await lessons.markReviewed(summary);
    return summary;
  }

  static String _titleFrom(String text) {
    final String line = text.split('\n').first.trim();
    return line.length <= 40 ? line : '${line.substring(0, 40).trim()}…';
  }

  /// For screenshots: show [c] waiting for the first words of a reply to
  /// [userText], without a model.
  @visibleForTesting
  void debugShowWaiting(Conversation c, String userText, {String? status}) {
    current = c;
    c.messages.add(Message(role: Role.user, text: userText));
    c.messages.add(Message(role: Role.assistant));
    this.status = status ?? 'Thinking…';
    _generating = true;
    notifyListeners();
  }

  @override
  void dispose() {
    typed.dispose();
    _disposed = true;
    _ticker?.cancel();
    unawaited(_generation?.cancel());
    super.dispose();
  }
}

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (int i = length - 1; i >= 0; i--) {
      if (test(this[i])) return this[i];
    }
    return null;
  }
}
