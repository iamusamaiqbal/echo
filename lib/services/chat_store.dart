import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'calculator.dart';

enum Role { user, assistant }

/// Something Echo used for a reply: a saved memory or an earlier chat.
/// Shown under the reply, so the user can check where an answer came from.
class Source {
  const Source.memory(this.text) : chatId = null, title = null;
  const Source.chat({
    required this.chatId,
    required this.title,
    required this.text,
  });

  factory Source.fromJson(Map<String, dynamic> j) => j['chatId'] == null
      ? Source.memory(j['text'] as String? ?? '')
      : Source.chat(
          chatId: j['chatId'] as String,
          title: j['title'] as String? ?? '',
          text: j['text'] as String? ?? '',
        );

  /// The memory, or what the user said in the earlier chat.
  final String text;
  final String? chatId;
  final String? title;

  bool get isChat => chatId != null;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'text': text,
    if (chatId != null) 'chatId': chatId,
    if (title != null) 'title': title,
  };
}

class Message {
  Message({
    required this.role,
    this.text = '',
    this.thinking = '',
    this.note = '',
    this.model = '',
    this.rating = 0,
    List<Source>? sources,
    List<Calculation>? calculations,
  }) : sources = sources ?? <Source>[],
       calculations = calculations ?? <Calculation>[];

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    role: json['role'] == 'user' ? Role.user : Role.assistant,
    text: json['text'] as String? ?? '',
    thinking: json['thinking'] as String? ?? '',
    note: json['note'] as String? ?? '',
    model: json['model'] as String? ?? '',
    rating: json['rating'] as int? ?? 0,
    sources: (json['sources'] as List<dynamic>? ?? <dynamic>[])
        .map((dynamic s) => Source.fromJson(s as Map<String, dynamic>))
        .toList(),
    calculations: (json['calculations'] as List<dynamic>? ?? <dynamic>[])
        .map((dynamic c) => Calculation.fromJson(c as Map<String, dynamic>))
        .toList(),
  );

  final Role role;
  String text;
  String thinking;

  /// A small line under a reply, e.g. what Echo remembered from it.
  String note;

  /// The model that wrote a reply, when Echo picked it.
  String model;

  /// The user's verdict on a reply: 1 for 👍, -1 for 👎, 0 for none.
  int rating;

  /// What the reply drew on. Empty for most replies.
  List<Source> sources;

  /// The calculator's working for a reply with numbers.
  List<Calculation> calculations;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'role': role.name,
    'text': text,
    if (thinking.isNotEmpty) 'thinking': thinking,
    if (note.isNotEmpty) 'note': note,
    if (model.isNotEmpty) 'model': model,
    if (rating != 0) 'rating': rating,
    if (sources.isNotEmpty)
      'sources': sources.map((Source s) => s.toJson()).toList(),
    if (calculations.isNotEmpty)
      'calculations': calculations.map((Calculation c) => c.toJson()).toList(),
  };
}

class Conversation {
  Conversation({
    required this.id,
    required this.title,
    required this.updatedAt,
    List<Message>? messages,
    this.summary = '',
    this.summarizedCount = 0,
    this.temporary = false,
  }) : messages = messages ?? <Message>[];

  factory Conversation.fromJson(Map<String, dynamic> json) => Conversation(
    id: json['id'] as String,
    title: json['title'] as String? ?? 'New chat',
    updatedAt: DateTime.parse(json['updatedAt'] as String),
    messages: (json['messages'] as List<dynamic>? ?? <dynamic>[])
        .map((dynamic m) => Message.fromJson(m as Map<String, dynamic>))
        .toList(),
    summary: json['summary'] as String? ?? '',
    summarizedCount: json['summarizedCount'] as int? ?? 0,
  );

  final String id;
  String title;
  DateTime updatedAt;
  final List<Message> messages;

  /// A summary of the first [summarizedCount] messages, written when the
  /// chat grew too long for the model's context, so they aren't forgotten.
  String summary;
  int summarizedCount;

  /// A temporary chat is never saved, doesn't use memories or earlier
  /// chats, and teaches Echo nothing.
  final bool temporary;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'updatedAt': updatedAt.toIso8601String(),
    'messages': messages.map((Message m) => m.toJson()).toList(),
    if (summary.isNotEmpty) 'summary': summary,
    if (summarizedCount > 0) 'summarizedCount': summarizedCount,
  };
}

/// Conversations as one JSON file each in the app support directory. Simple,
/// private to the app, and fast enough for hundreds of chats. Move to SQLite
/// (drift) if search across chats is ever needed.
class ChatStore extends ChangeNotifier {
  ChatStore._(this._dir);

  static Future<ChatStore> create() async {
    final Directory support = await getApplicationSupportDirectory();
    return inDirectory(
      Directory('${support.path}${Platform.pathSeparator}chats'),
    );
  }

  static Future<ChatStore> inDirectory(Directory dir) async {
    await dir.create(recursive: true);
    final ChatStore store = ChatStore._(dir);
    await store._loadAll();
    return store;
  }

  final Directory _dir;
  final List<Conversation> _conversations = <Conversation>[];

  /// Most recently updated first.
  List<Conversation> get conversations {
    _sort();
    return List.unmodifiable(_conversations);
  }

  File _file(String id) =>
      File('${_dir.path}${Platform.pathSeparator}$id.json');

  Future<void> _loadAll() async {
    await for (final FileSystemEntity f in _dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        _conversations.add(
          Conversation.fromJson(
            jsonDecode(await f.readAsString()) as Map<String, dynamic>,
          ),
        );
      } on Exception catch (e) {
        debugPrint('Skipping unreadable chat ${f.path}: $e');
      }
    }
    _sort();
  }

  void _sort() =>
      _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Conversation newConversation({bool temporary = false}) => Conversation(
    id: DateTime.now().microsecondsSinceEpoch.toString(),
    title: temporary ? 'Temporary chat' : 'New chat',
    updatedAt: DateTime.now(),
    temporary: temporary,
  );

  Future<void> save(Conversation c) async {
    c.updatedAt = DateTime.now();
    if (c.temporary) return; // Kept in memory only, gone when closed.
    if (!_conversations.contains(c)) _conversations.add(c);
    _sort();
    notifyListeners();
    // One write per chat at a time, newest content last.
    final Future<void> write = (_writes[c.id] ?? Future<void>.value()).then(
      (_) => _write(c),
      // A failed earlier write must not block this one.
      onError: (Object _) => _write(c),
    );
    _writes[c.id] = write;
    await write;
  }

  final Map<String, Future<void>> _writes = <String, Future<void>>{};

  /// Completes when every pending write has reached the disk.
  Future<void> get idle => Future.wait<void>(_writes.values);

  Future<void> _write(Conversation c) async {
    // Write to a temp file and rename, so a crash mid-write can't corrupt it.
    final File tmp = File('${_file(c.id).path}.tmp');
    await tmp.writeAsString(jsonEncode(c.toJson()), flush: true);
    await tmp.rename(_file(c.id).path);
  }

  Future<void> rename(Conversation c, String title) async {
    c.title = title.trim().isEmpty ? c.title : title.trim();
    await save(c);
  }

  Future<void> delete(Conversation c) async {
    _conversations.remove(c);
    notifyListeners();
    await _writes.remove(c.id);
    final File f = _file(c.id);
    if (await f.exists()) await f.delete();
  }

  Future<void> deleteAll() async {
    for (final Conversation c in List<Conversation>.of(_conversations)) {
      await delete(c);
    }
  }
}
