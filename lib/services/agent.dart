import 'dart:convert';
import 'dart:math' as math;

import 'chat_store.dart';
import 'memory_store.dart';

// How Echo builds the context for a reply. The approach follows what the big
// assistants document (sources in README "How Echo uses context"):
//  * no keyword routing: the model reads the whole conversation and works
//    out what the user wants, the way ChatGPT, Claude and Gemini do;
//  * two kinds of memory, saved facts and past chats, like ChatGPT's "saved
//    memories" and "reference chat history";
//  * only a few, short retrieved notes, at the start of the prompt, because
//    models use the middle of a long prompt worst ("Lost in the Middle").

/// At most this many saved memories go into one prompt.
const int maxMemoriesInPrompt = 8;

/// At most this many excerpts of earlier chats go into one prompt.
const int maxPastChatsInPrompt = 3;

/// One earlier exchange found for a reply: what the user said in another
/// chat and how Echo answered.
class PastChat {
  const PastChat({
    required this.chatId,
    required this.title,
    required this.when,
    required this.userText,
    required this.replyText,
    this.score = 0,
  });

  /// The exchange starting at message [index] of [c].
  factory PastChat.from(Conversation c, int index, {double score = 0}) {
    final Message m = c.messages[index];
    final Message? reply =
        index + 1 < c.messages.length &&
            c.messages[index + 1].role == Role.assistant
        ? c.messages[index + 1]
        : null;
    return PastChat(
      chatId: c.id,
      title: c.title,
      when: c.updatedAt,
      userText: m.text,
      replyText: reply?.text ?? '',
      score: score,
    );
  }

  final String chatId;
  final String title;
  final DateTime when;
  final String userText;
  final String replyText;
  final double score;

  /// How it reads in the prompt.
  String describe(DateTime now) {
    final String reply = replyText.isEmpty
        ? ''
        : ' You replied: "${clip(replyText, 320)}"';
    return '${whenLabel(when, now)}, in "$title", the user said: '
        '"${clip(userText, 200)}".$reply';
  }
}

/// [s] on one line, cut to [n] characters.
String clip(String s, int n) {
  final String one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length <= n ? one : '${one.substring(0, n).trim()}…';
}

/// "Today", "Yesterday" or "5 days ago".
String whenLabel(DateTime t, DateTime now) {
  final int days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(t.year, t.month, t.day)).inDays;
  return days <= 0
      ? 'Today'
      : days == 1
      ? 'Yesterday'
      : '$days days ago';
}

/// A message that is an instruction to the memory itself.
sealed class MemoryCommand {
  const MemoryCommand(this.subject);
  final String subject;
}

class RememberCommand extends MemoryCommand {
  const RememberCommand(super.subject);
}

class ForgetCommand extends MemoryCommand {
  const ForgetCommand(super.subject);
}

/// "Your name is Echo from now on": the user renames the assistant.
class RenameCommand extends MemoryCommand {
  const RenameCommand(super.subject);
}

const String _politeLead =
    r"^(?:please\s+|echo,?\s+|(?:can|could|would|will)\s+you\s+(?:please\s+)?|i\s+want\s+you\s+to\s+)*";

/// "Remember that my sister's birthday is May 3", "Forget my address",
/// "remove the dog memory", "there's no dog named Max" or "your name is
/// Echo". Questions ("Do you remember…?") are not commands.
MemoryCommand? parseMemoryCommand(String text) {
  final String t = text.trim().replaceAll(RegExp(r'[.!]+$'), '');
  final RegExpMatch? rename = RegExp(
    r"^(?:ok(?:ay)?,?\s+|so\s+|and\s+|from now on,?\s+)?(?:(?:[\w\s,.'!]+[.,!]\s+)?)"
    r"(?:your name is|your name will be|you(?:'re| are) called|call yourself|i(?:'ll| will) call you|i want to call you|let me call you|you will be called)\s+"
    r"([A-Za-z][\w'-]{1,23})\b(?:\s+(?:from now on|now|instead|then))?\s*$",
    caseSensitive: false,
  ).firstMatch(t);
  if (rename != null && !_notNames.contains(rename.group(1)!.toLowerCase())) {
    return RenameCommand(_capitalized(rename.group(1)!));
  }

  // Asking to remove a memory, even as a question: "can you remove the dog
  // memory?", "delete this from your memory".
  final RegExpMatch? remove = RegExp(
    r"\b(?:remove|delete|forget|erase|clear)\s+(?:this\s+|that\s+|the\s+|my\s+|your\s+|about\s+)*(.{2,}?)\s+(?:memory|memories|from (?:your )?memory)\b",
    caseSensitive: false,
  ).firstMatch(t);
  if (remove != null) {
    final String subject = remove
        .group(1)!
        .replaceFirst(RegExp(r'\s*\bfrom(?:\s+(?:your|my))?$'), '')
        .trim();
    if (subject.length >= 2 && !_vague.hasMatch(subject)) {
      return ForgetCommand(subject);
    }
  }
  // A correction: "there's no dog named Max", "I don't have a dog".
  final RegExpMatch? denial = RegExp(
    r"^(?:no,?\s+)?(?:there(?:'s|s| is)(?:\s+is)?\s+no|i\s+(?:don't|dont|do not)\s+have\s+(?:a|an|any))\s+(.{2,})$",
    caseSensitive: false,
  ).firstMatch(t);
  if (denial != null) return ForgetCommand(denial.group(1)!.trim());

  if (t.endsWith('?')) return null;
  final RegExpMatch? remember = RegExp(
    _politeLead +
        r'(?:remember|note|keep in mind|save)(?:\s+that|\s*:)?\s+(.{3,})$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(t);
  if (remember != null) return RememberCommand(remember.group(1)!.trim());
  final RegExpMatch? forget = RegExp(
    _politeLead + r'forget(?:\s+that|\s+about|\s*:)?\s+(.{2,})$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(t);
  if (forget != null) return ForgetCommand(forget.group(1)!.trim());
  return null;
}

final RegExp _vague = RegExp(
  r'^(?:it|this|that|everything|all|them)$',
  caseSensitive: false,
);

/// "Your name is weird" is an opinion, not a new name.
const Set<String> _notNames = <String>{
  'weird',
  'nice',
  'cool',
  'good',
  'bad',
  'funny',
  'beautiful',
  'strange',
  'boring',
  'great',
  'awesome',
  'lovely',
  'perfect',
  'cute',
  'ugly',
  'fine',
  'okay',
  'ok',
  'wrong',
  'right',
  'what',
  'not',
  'too',
  'very',
  'so',
  'now',
};

String _capitalized(String w) => w[0].toUpperCase() + w.substring(1);

/// Turns first-person phrasing into a fact about the user:
/// "my dog is called Max" → "User's dog is called Max".
String toUserFact(String text) {
  String s = text.trim().replaceAll(RegExp(r'[.!]+$'), '');
  s = s
      .replaceAllMapped(
        RegExp(r"\bI'm\b|\bI am\b", caseSensitive: false),
        (_) => 'User is',
      )
      .replaceAllMapped(
        RegExp(r"\bI've\b", caseSensitive: false),
        (_) => 'User has',
      )
      .replaceAllMapped(RegExp(r'\bI have\b'), (_) => 'User has')
      .replaceAllMapped(
        RegExp(r'\bmy\b', caseSensitive: false),
        (_) => "user's",
      )
      .replaceAllMapped(
        RegExp(r'\bme\b', caseSensitive: false),
        (_) => 'the user',
      )
      // "I live" → "User lives": the common verbs people use about themselves.
      .replaceAllMapped(
        RegExp(
          r'\bI (live|work|like|love|hate|prefer|want|need|speak|play|own|drive|eat|enjoy|use)\b',
        ),
        (Match m) => 'User ${m[1]}s',
      )
      .replaceAllMapped(RegExp(r"\bI don't\b"), (_) => "User doesn't")
      .replaceAllMapped(RegExp(r'\bI\b'), (_) => 'User');
  if (s.isEmpty) return s;
  s = s[0].toUpperCase() + s.substring(1);
  return '$s.';
}

class UserProfile {
  const UserProfile({
    this.name = '',
    this.about = '',
    this.tone = 'friendly',
    this.maxTokens = 1024,
    this.customInstructions = '',
    this.assistantName = 'Echo',
  });

  final String name;
  final String about;

  /// friendly, professional, playful or direct.
  final String tone;
  final int maxTokens;
  final String customInstructions;

  /// What the assistant calls itself: Echo, unless the user renamed it.
  final String assistantName;
}

const List<String> _weekdays = <String>[
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const List<String> _months = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String describeNow(DateTime now) =>
    '${_weekdays[now.weekday - 1]}, ${now.day} ${_months[now.month - 1]} '
    '${now.year}, ${now.hour.toString().padLeft(2, '0')}:'
    '${now.minute.toString().padLeft(2, '0')}';

const Map<String, String> _toneGuidance = <String, String>{
  'friendly': 'Be warm and friendly.',
  'professional': 'Be polished and professional.',
  'playful': 'Be playful and upbeat, with a light touch of humor.',
  'direct': 'Be direct and to the point; skip pleasantries.',
};

/// Everything decided for one reply.
class AgentPlan {
  const AgentPlan({
    required this.systemPrompt,
    required this.temperature,
    required this.maxTokens,
    this.sources = const <Source>[],
  });

  final String systemPrompt;
  final double temperature;
  final int maxTokens;

  /// The memories and earlier chats put in the prompt, shown under the reply.
  final List<Source> sources;
}

/// Writes the system prompt for a reply. One prompt for every kind of
/// request: the model reads the conversation itself to see what is wanted,
/// so a follow-up like "make it 5 days" stays part of the trip plan.
AgentPlan planReply({
  required UserProfile profile,
  required List<Memory> memories,
  List<PastChat> pastChats = const <PastChat>[],
  String chatSummary = '',
  bool temporary = false,
  required DateTime now,
  required double creativity,
  List<String> lessons = const <String>[],
  (String question, String answer)? likedExample,
}) {
  final List<Memory> mem = memories.take(maxMemoriesInPrompt).toList();
  final List<PastChat> past = pastChats.take(maxPastChatsInPrompt).toList();

  final StringBuffer p = StringBuffer()
    ..writeln(
      'You are ${profile.assistantName}, a private AI assistant that runs '
      "entirely on the user's phone. You are helpful, honest and concise.",
    )
    ..writeln('Now: ${describeNow(now)}.');

  // Notes first: models use the start and end of a prompt best.
  if (profile.name.isNotEmpty || profile.about.isNotEmpty) {
    p.writeln();
    p.writeln('About the user:');
    if (profile.name.isNotEmpty) p.writeln('- Name: ${profile.name}');
    if (profile.about.isNotEmpty) p.writeln('- ${profile.about}');
  }
  if (mem.isNotEmpty) {
    p.writeln();
    p.writeln('Saved memories about the user:');
    for (final Memory m in mem) {
      p.writeln('- ${m.text}');
    }
  }
  if (past.isNotEmpty) {
    p.writeln();
    p.writeln('From earlier chats with the user:');
    for (final PastChat c in past) {
      p.writeln('- ${c.describe(now)}');
    }
  }
  if (chatSummary.isNotEmpty) {
    p.writeln();
    p.writeln('Earlier in this chat (summary): $chatSummary');
  }
  if (lessons.isNotEmpty) {
    p.writeln();
    p.writeln('How this user likes replies (learned from them; follow it):');
    for (final String l in lessons) {
      p.writeln('- $l');
    }
  }
  if (likedExample != null) {
    p.writeln();
    p.writeln(
      'A reply this user liked, to a similar question. Match its style and '
      'length, not its facts:',
    );
    p.writeln('Q: ${clip(likedExample.$1, 300)}');
    p.writeln('A: ${clip(likedExample.$2, 900)}');
  }

  p.writeln();
  final String length = profile.maxTokens <= 512
      ? 'Keep replies short.'
      : profile.maxTokens >= 2048
      ? 'Detailed replies are welcome.'
      : 'Keep replies reasonably brief.';
  p.writeln(
    '${_toneGuidance[profile.tone] ?? _toneGuidance['friendly']} $length '
    'Work out what the user wants from the whole conversation: a short '
    'follow-up continues the current topic. Reply in the language the user '
    'writes in. Use Markdown for lists and code. Write maths as plain '
    'text, like "1 kg ÷ 0.02 = 50 kg", never LaTeX or \$ signs. For maths '
    'and puzzles, work it out step by step and check the result before '
    'giving it. Use at most one emoji, and only in casual chat. Answer only the latest '
    'message; never repeat an earlier reply. If it is unclear what the user '
    'wants, ask one short question instead of guessing.',
  );
  if (temporary) {
    p.writeln(
      'This is a temporary chat: you have no access to memories or earlier '
      'chats in it, and nothing from it will be remembered.',
    );
  } else {
    final bool notes =
        profile.name.isNotEmpty ||
        profile.about.isNotEmpty ||
        mem.isNotEmpty ||
        past.isNotEmpty ||
        chatSummary.isNotEmpty;
    p.writeln(
      '${notes ? 'The notes above are background. Mention one only when the '
                'user asks about it or it changes the answer; never list them '
                'back. ' : ''}'
      'Only when the user asks what you remember, about them or an earlier '
      "chat, and it is not in ${notes ? 'the notes or ' : ''}this chat, say "
      "you don't remember it. A question, puzzle or story the user writes "
      'now is not about a memory, even when it mentions the past: answer it.',
    );
  }
  p.writeln(
    'Never invent facts, places or memories. If you are not sure, say so.',
  );
  if (profile.customInstructions.isNotEmpty) {
    p.writeln();
    p.writeln("The user's instructions: ${profile.customInstructions}");
  }

  return AgentPlan(
    systemPrompt: p.toString().trim(),
    temperature: creativity.clamp(0.0, 1.5),
    maxTokens: profile.maxTokens.clamp(192, 3072),
    sources: <Source>[
      for (final Memory m in mem) Source.memory(m.text),
      for (final PastChat c in past)
        Source.chat(chatId: c.chatId, title: c.title, text: c.userText),
    ],
  );
}

/// Whether a reply to [text] is worth thinking about first. Greetings,
/// chit-chat and simple asks are answered at once; maths, code, plans,
/// comparisons and long questions get thought. Thinking on "hello" only
/// wastes time, and small models can think in circles.
bool needsThinking(String text) {
  final String t = text.trim();
  final int words = t.split(RegExp(r'\s+')).length;
  final bool hard = RegExp(
    r'\d\s*[-+*/^=%x×÷]\s*\d|```|[{};]\s*$|'
    r'\b(why|explain|compare|calculate|solve|prove|derive|debug|code|'
    r'function|algorithm|analy[sz]e|step by step|pros and cons|difference|'
    r'trade-?offs?|plan|itinerary|strategy|riddle|puzzle|logic)\b',
    caseSensitive: false,
  ).hasMatch(t);
  return hard ? words >= 3 : words >= 25;
}

/// How much work a message needs, which decides the model that answers
/// it and whether that model thinks first.
enum Effort {
  /// Greetings, thanks, small talk: the fastest model, no thinking.
  light,

  /// Everyday questions and follow-ups: a mid-sized model.
  normal,

  /// Maths, code, plans, comparisons, long questions: the strongest model,
  /// thinking first.
  heavy,
}

/// "hi", "thanks!", "how are you", "what's your name".
bool isSmallTalk(String text) => RegExp(
  r"^(hi+|hey+|hello+s?|yo|hiya|howdy|sup|salam|assalam\w*|good (morning|afternoon|evening|night)|"
  r"how are you( doing)?|what'?s up|thanks?( you)?( so much)?|thank you|thx|ok(ay)?|cool|great|nice|"
  r"bye|good ?bye|see you|who are you|what'?s your name|what is your name)\b"
  r"[\s!.?,]*(there|echo|buddy|friend)?[\s!.?,:)😊🙂👍]*$",
  caseSensitive: false,
).hasMatch(text.trim());

/// Judges [text]. A short follow-up in a running chat ("make it 5 days")
/// carries on the work before it, so it is never treated as light unless
/// it is small talk.
Effort judgeEffort(String text, {bool followUp = false}) {
  if (needsThinking(text)) return Effort.heavy;
  if (isSmallTalk(text)) return Effort.light;
  final int words = text.trim().split(RegExp(r'\s+')).length;
  if (words <= 4 && !followUp) return Effort.light;
  return Effort.normal;
}

/// Picks the model that answers: the smallest installed one strong enough
/// for [effort]. [installed] maps each installed model to its tier in the
/// catalog (0 = Quick, 1 = Balanced, 2 = Smart). The [loaded] model is kept
/// when it is strong enough and at most one tier above what is needed, so
/// a chat doesn't swap models on every message (loading one takes a few
/// seconds).
String? chooseModel({
  required Map<String, int> installed,
  required String? loaded,
  required Effort effort,
}) {
  if (installed.isEmpty) return null;
  // Hard questions go to the strongest model there is; everything else to
  // the smallest one that is strong enough.
  final int want = effort == Effort.heavy
      ? math.max(Effort.heavy.index, installed.values.reduce(math.max))
      : effort.index;
  final int? loadedTier = installed[loaded];
  if (loadedTier != null && loadedTier >= want && loadedTier - want <= 1) {
    return loaded;
  }
  final List<MapEntry<String, int>> byTier = installed.entries.toList()
    ..sort((a, b) => a.value.compareTo(b.value));
  for (final MapEntry<String, int> m in byTier) {
    if (m.value >= want) return m.key;
  }
  return byTier.last.key;
}

/// Thinking that runs past this many characters (about 800 tokens), or says
/// "wait" this many times, is going in circles: it is cut off and the reply
/// is answered without it.
const int maxThinkingChars = 3200;
const int maxThinkingWaits = 6;

bool thinkingRunaway(String thoughts) =>
    thoughts.length > maxThinkingChars ||
    RegExp(r'\bwait\b', caseSensitive: false).allMatches(thoughts).length >=
        maxThinkingWaits;

const Map<String, String> _latexSymbols = <String, String>{
  'times': '×',
  'div': '÷',
  'cdot': '·',
  'approx': '≈',
  'neq': '≠',
  'ne': '≠',
  'leq': '≤',
  'le': '≤',
  'geq': '≥',
  'ge': '≥',
  'pm': '±',
  'to': '→',
  'rightarrow': '→',
  'Rightarrow': '⇒',
  'infty': '∞',
  'pi': 'π',
  'degree': '°',
  'circ': '°',
  'quad': ' ',
  'qquad': ' ',
  'implies': '⇒',
};

/// LaTeX that small models write even when asked not to ("\$1 \text{ kg}\$",
/// "\$\$ \frac{1}{0.02} \$\$"), turned into plain text that reads well:
/// "1 kg", "1/0.02". Text without LaTeX, prices like "\$5" included, is left
/// alone.
String plainMath(String text) {
  if (!RegExp(r'\\[a-zA-Z]+|\$\$').hasMatch(text)) return text;
  // Code is left exactly as written.
  final List<String> parts = text.split('```');
  for (int i = 0; i < parts.length; i += 2) {
    parts[i] = _plainMathIn(parts[i]);
  }
  return parts.join('```').trim();
}

String _plainMathIn(String text) {
  String t = text;
  const String brace = r'\{((?:[^{}]|\{[^{}]*\})*)\}';
  // \frac{a}{b} → a/b, with brackets around anything longer than a number.
  String part(String x) {
    final String v = x.trim();
    return RegExp(r'^[\w.,%°]+$').hasMatch(v) ? v : '($v)';
  }

  for (int i = 0; i < 4; i++) {
    final String before = t;
    t = t
        .replaceAllMapped(
          RegExp('\\\\(?:d|t)?frac\\s*$brace\\s*$brace'),
          (Match m) => '${part(m[1]!)}/${part(m[2]!)}',
        )
        .replaceAllMapped(
          RegExp(
            '\\\\(?:text|mathrm|mathbf|textbf|operatorname|mbox)\\s*$brace',
          ),
          (Match m) => m[1]!,
        )
        .replaceAllMapped(
          RegExp('\\\\sqrt\\s*$brace'),
          (Match m) => '√${part(m[1]!)}',
        );
    if (t == before) break;
  }
  t = t
      .replaceAllMapped(
        RegExp(r'\\([a-zA-Z]+)'),
        (Match m) =>
            _latexSymbols[m[1]!] ??
            (m[1] == 'left' || m[1] == 'right' ? '' : m[0]!),
      )
      .replaceAll(r'\%', '%')
      .replaceAll(RegExp(r'\\[,;:! ]'), ' ')
      .replaceAllMapped(RegExp(r'\^\{([^{}]*)\}'), (Match m) => '^${m[1]}')
      .replaceAllMapped(RegExp(r'_\{([^{}]*)\}'), (Match m) => '_${m[1]}')
      // Display maths on its own line, inline maths in place.
      .replaceAllMapped(
        RegExp(r'\$\$\s*([\s\S]+?)\s*\$\$'),
        (Match m) => '\n\n${m[1]!.trim()}\n\n',
      )
      .replaceAllMapped(
        RegExp(r'\\\[\s*([\s\S]+?)\s*\\\]'),
        (Match m) => '\n\n${m[1]!.trim()}\n\n',
      )
      .replaceAllMapped(RegExp(r'\\\(\s*(.+?)\s*\\\)'), (Match m) => m[1]!)
      .replaceAllMapped(
        RegExp(r'\$([^\$\n]{1,80}?)\$'),
        (Match m) => m[1]!.trim(),
      )
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return t;
}

/// Cleans up the end of a reply: a model that stops early can leave an
/// empty bullet ("Here are 5 ideas:\n\n*"), which shows as a lone dot.
String tidyReply(String text) {
  String t = plainMath(text).trim();
  final RegExp dangling = RegExp(r'(?:^|\n)[ \t]*(?:[-*+•]|\d+[.)])[ \t]*$');
  while (dangling.hasMatch(t)) {
    t = t.replaceFirst(dangling, '').trimRight();
  }
  if (t.endsWith(':') && t.isNotEmpty) {
    t += '\n\n_I stopped before finishing. Tap retry to try again._';
  }
  return t;
}

/// Whether [text] is worth a background pass to look for facts to remember:
/// it says something about the user ("I", "my", "we") in at least four
/// words. Requests ("plan a trip to Dubai"), corrections ("leave the trip")
/// and chit-chat are skipped, which small models otherwise turn into
/// made-up facts.
bool worthLearningFrom(String text) {
  final String t = text.trim();
  if (t.split(RegExp(r'\s+')).length < 4) return false;
  if (t.endsWith('?')) return false;
  return RegExp(
    r"\b(?:i'm|im|i am|i've|i have|i live|i work|i study|i like|i love|i hate|"
    r"i prefer|i enjoy|i speak|i own|i was born|i'll be|i will be|i'm going|"
    r"i plan|i'm planning|my|mine|we're|we are|we have|our)\b",
    caseSensitive: false,
  ).hasMatch(t);
}

/// The prompt that asks the model to pull durable facts out of a message.
String memoryExtractionPrompt(List<Memory> known) {
  // No sample facts here: small models copy examples into the memory as if
  // the user had said them.
  final StringBuffer p = StringBuffer()
    ..writeln(
      "You maintain a personal assistant's long-term memory about its user. "
      "Read the user's message and list facts about the user that it states "
      'and that are worth remembering in future conversations: name, '
      'location, job, family, pets, health, preferences, goals, plans, '
      'important dates and ongoing projects. Asking for help with a plan '
      'counts as a plan.',
    )
    ..writeln(
      'Use only what the message says. Never add names, dates, places or '
      'details that are not in it. Ignore general questions and general '
      'knowledge. Write each fact as one short sentence that starts with '
      '"User". Return an empty list when there is nothing new.',
    );
  if (known.isNotEmpty) {
    p.writeln('Already known (do not repeat):');
    for (final Memory m in known.take(20)) {
      p.writeln('- ${m.text}');
    }
  }
  return p.toString().trim();
}

/// Whether [fact] only says what [message] said. Small models sometimes add
/// details (a date, a pet's name) the user never mentioned; such facts are
/// dropped rather than remembered.
bool groundedIn(String fact, String message) {
  final Set<String> said = contentWords(message);
  final Set<String> claimed = contentWords(fact).difference(_factFiller);
  // Names, places, dates and numbers must all come from the message.
  final Iterable<String> specifics = RegExp(r"\b(?:[A-Z][\w'-]*|\d[\w./-]*)")
      .allMatches(fact.replaceFirst(RegExp(r'^User\b'), ''))
      .map((Match m) => m[0]!)
      .expand((String w) => contentWords(w));
  if (!specifics.every(said.contains)) return false;
  // Numbers too, which are too short to count as words.
  final RegExp digits = RegExp(r'\d+');
  final Set<String> saidNumbers = <String>{
    for (final Match m in digits.allMatches(message)) m[0]!,
  };
  if (!digits.allMatches(fact).every((Match m) => saidNumbers.contains(m[0]))) {
    return false;
  }
  // And most of the rest. A fact that is all filler must at least carry a
  // number from the message ("User is 34 years old").
  if (claimed.isEmpty) return saidNumbers.isNotEmpty && digits.hasMatch(fact);
  return claimed.where(said.contains).length * 2 >= claimed.length;
}

/// Words any fact about the user may add without the user saying them.
final Set<String> _factFiller = contentWords(
  'user users plans planning planned wants wanting likes enjoys loves '
  'prefers interested going currently called named lives works has have '
  'years old age',
);

/// Facts an earlier version of the memory prompt used as examples. The
/// smallest model sometimes saved them as if the user had said them.
/// Facts an earlier version's extraction prompt leaked from its own
/// examples, in any wording: "User's dog is called Max", "User has a dog
/// named Max", "User plans to travel to Japan in May".
bool isLeakedExampleFact(String fact) => RegExp(
  r"\bdog\b.*\b(?:called|named|is)\s+Max\b|\bMax\b.*\bdog\b|\bJapan\b.*\bMay\b",
  caseSensitive: false,
).hasMatch(fact);

/// JSON schema the extraction reply must follow.
const Map<String, dynamic> memoryExtractionFormat = <String, dynamic>{
  'type': 'json_schema',
  'json_schema': <String, dynamic>{
    'name': 'memories',
    'schema': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'facts': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string', 'maxLength': 160},
          'maxItems': 3,
        },
      },
      'required': <String>['facts'],
    },
  },
};

/// Reads facts from the model's extraction reply, tolerating stray text
/// around the JSON.
List<String> parseFacts(String reply) {
  final int start = reply.indexOf('{');
  final int end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return const <String>[];
  try {
    final Object? json = jsonDecode(reply.substring(start, end + 1));
    if (json is! Map || json['facts'] is! List) return const <String>[];
    return (json['facts'] as List<dynamic>)
        .whereType<String>()
        .map((String f) => f.trim())
        .where((String f) => f.length >= 6 && f.length <= 200)
        .toList();
  } on FormatException {
    return const <String>[];
  }
}

/// The prompt that turns the user's latest message into a search query that
/// stands on its own ("what about hotels?" → "hotels for UAE trip"), the
/// standard step before searching in a conversation (CONQRR, ChatQA).
List<(bool user, String text)> queryRewriteTurns(List<Message> recent) =>
    <(bool, String)>[
      for (final Message m in recent)
        if (m.text.isNotEmpty) (m.role == Role.user, clip(m.text, 400)),
    ];

const String queryRewriteInstruction =
    'Rewrite the last user message as one short search query that makes '
    'sense on its own, naming the topic it refers to from the conversation. '
    'Reply with the query only.';

/// Instruction for folding older messages into a running summary when a chat
/// outgrows the context window ("compaction"), instead of dropping them.
const String compactionInstruction =
    'Update the running summary of this conversation for your own memory. '
    "Keep names, places, numbers, dates, decisions, the user's goals and "
    'preferences, open questions and what you last offered to do. Plain '
    'notes, at most 150 words. Reply with the summary only.';

/// The conversation as plain text for a helper prompt.
String transcript(Iterable<Message> messages, {int each = 600}) => messages
    .where((Message m) => m.text.isNotEmpty)
    .map(
      (Message m) =>
          '${m.role == Role.user ? 'User' : 'Echo'}: ${clip(m.text, each)}',
    )
    .join('\n');

/// Cleans the model's rewritten query; null when it is unusable.
String? cleanQuery(String out) {
  final String line = out
      .trim()
      .split('\n')
      .first
      .replaceAll(
        RegExp(r'^(search query|query)\s*:\s*', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp('^["\'\u201C\u201D]+|["\'\u201C\u201D]+\$'), '')
      .trim();
  if (line.length < 2 || line.length > 200) return null;
  return line;
}

/// Without the model (or when it fails): the message plus the user's
/// previous one, which a follow-up usually refers to.
String fallbackQuery(String text, List<String> earlierUserMessages) =>
    earlierUserMessages.isEmpty ? text : '$text ${earlierUserMessages.last}';

/// Words too general to tie a question to an earlier chat.
const Set<String> _recallNoise = <String>{
  'remember',
  'recall',
  'remind',
  'forgot',
  'forget',
  'talk',
  'talked',
  'said',
  'say',
  'told',
  'tell',
  'chat',
  'conversation',
  'earlier',
  'before',
  'last',
  'time',
  'know',
  'mention',
  'ask',
  'asked',
  'discuss',
  'previou',
  'again',
  'yesterday',
  'today',
  'week',
  'help',
  'want',
  'need',
  'make',
};

/// Keyword search over earlier [chats]: the fallback when the on-device
/// search model isn't downloaded. Best match first, one per chat.
List<PastChat> recallFromChats({
  required String query,
  required List<Conversation> chats,
  int limit = maxPastChatsInPrompt,
}) {
  final Set<String> q = contentWords(query).difference(_recallNoise);
  if (q.isEmpty) return const <PastChat>[];
  final List<(Conversation, Message, int)> hits =
      <(Conversation, Message, int)>[];
  for (final Conversation c in chats) {
    Message? best;
    int bestScore = 0;
    for (final Message m in c.messages) {
      if (m.role != Role.user) continue;
      final int score = contentWords('${c.title} ${m.text}')
          .intersection(q)
          .length;
      if (score > bestScore) {
        best = m;
        bestScore = score;
      }
    }
    // A short query needs one shared word; a longer one needs two.
    if (best != null && bestScore >= (q.length <= 3 ? 1 : 2)) {
      hits.add((c, best, bestScore));
    }
  }
  hits.sort((a, b) => b.$3.compareTo(a.$3));
  return <PastChat>[
    for (final (Conversation c, Message m, int score) in hits.take(limit))
      PastChat.from(c, c.messages.indexOf(m), score: score.toDouble()),
  ];
}

/// Whether a chat titled [title] should be renamed after [next], the user's
/// next message: a chat that opened with "hi" is better named after the
/// first real request.
bool shouldRetitle(String title, String next) =>
    isSmallTalk(title) && next.trim().split(RegExp(r'\s+')).length >= 3;

/// Asks the model to finish a reply that was cut off at [partial].
String continueInstruction(String partial) =>
    'You were interrupted while writing your reply to the latest message. '
    'Here is what you had written so far:\n"""\n$partial\n"""\n'
    'Continue it from exactly where it stops. Do not repeat any of it, do '
    'not start over, and do not add an introduction.';

/// Joins the first piece of a continued reply to what was already written:
/// drops words the model repeated, and adds the space a new word needs.
String joinContinuation(String partial, String next) {
  String n = next;
  // The model sometimes restates the last few words before carrying on.
  for (int k = math.min(60, math.min(partial.length, n.length)); k >= 8; k--) {
    if (partial.endsWith(n.substring(0, k))) {
      n = n.substring(k);
      break;
    }
  }
  if (partial.isEmpty || n.isEmpty) return n;
  final bool endsWord = RegExp(r'[\w.,;:!?)]$').hasMatch(partial);
  final bool startsWord = RegExp(r'^[\w(]').hasMatch(n);
  return endsWord && startsWord ? ' $n' : n;
}
