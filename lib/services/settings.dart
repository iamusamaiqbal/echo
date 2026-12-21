import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agent.dart';

/// What v0.1 stored as the system prompt. Echo's persona now lives in the
/// agent, so this exact text is treated as "no custom instructions".
const String _legacyDefaultPrompt =
    'You are a helpful, friendly assistant running privately on the user\'s '
    'phone. Answer clearly and concisely. Use Markdown for lists, tables and '
    'code. If you are not sure about a fact, say so.';

/// User preferences, persisted with SharedPreferences.
class Settings extends ChangeNotifier {
  Settings(this._prefs);

  final SharedPreferences _prefs;

  static const String _kSystemPrompt = 'systemPrompt';
  static const String _kTemperature = 'temperature';
  static const String _kMaxTokens = 'maxTokens';
  static const String _kThinking = 'thinking';
  static const String _kActiveModel = 'activeModel';
  static const String _kAppearance = 'appearance';
  static const String _kUserName = 'userName';
  static const String _kAssistantName = 'assistantName';
  static const String _kAutoModel = 'autoModel';
  static const String _kLearning = 'learningEnabled';
  static const String _kAboutUser = 'aboutUser';
  static const String _kTone = 'tone';
  static const String _kMemory = 'memoryEnabled';
  static const String _kChatHistory = 'chatHistoryEnabled';
  static const String _kVoiceEngine = 'voiceEngine';
  static const String _kGpu = 'useGpu';
  static const String _kGpuTrying = 'gpuTrying';

  /// Extra instructions the user wrote for Echo. Empty by default.
  String get customInstructions {
    final String? v = _prefs.getString(_kSystemPrompt);
    return v == null || v == _legacyDefaultPrompt ? '' : v;
  }

  set customInstructions(String value) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      _prefs.remove(_kSystemPrompt);
    } else {
      _prefs.setString(_kSystemPrompt, trimmed);
    }
    notifyListeners();
  }

  double get temperature => _prefs.getDouble(_kTemperature) ?? 0.7;
  set temperature(double value) {
    _prefs.setDouble(_kTemperature, value);
    notifyListeners();
  }

  /// Longest reply, in tokens. Long replies on a phone are slow and hot.
  int get maxTokens => _prefs.getInt(_kMaxTokens) ?? 1024;
  set maxTokens(int value) {
    _prefs.setInt(_kMaxTokens, value);
    notifyListeners();
  }

  /// Let reasoning models "think" before answering: better answers on hard
  /// questions, but several times slower on a phone. Off by default.
  /// Whether Echo may think before answering hard questions. Echo decides
  /// per message: never on small talk, never on the Quick model.
  bool get thinking => _prefs.getBool(_kThinking) ?? true;
  set thinking(bool value) {
    _prefs.setBool(_kThinking, value);
    notifyListeners();
  }

  /// 'dark' (default), 'light' or 'system'.
  String get appearance => _prefs.getString(_kAppearance) ?? 'light';
  set appearance(String value) {
    _prefs.setString(_kAppearance, value);
    notifyListeners();
  }

  /// The brightness to use, or null to follow the system.
  Brightness? get brightness => switch (appearance) {
    'light' => Brightness.light,
    'system' => null,
    _ => Brightness.dark,
  };

  String get userName => _prefs.getString(_kUserName) ?? '';
  set userName(String value) {
    _prefs.setString(_kUserName, value.trim());
    notifyListeners();
  }

  /// Whether Echo learns from how it's used: preferences, 👍/👎, retries,
  /// and the daily review.
  bool get learningEnabled => _prefs.getBool(_kLearning) ?? true;
  set learningEnabled(bool value) {
    _prefs.setBool(_kLearning, value);
    notifyListeners();
  }

  /// Whether Echo picks the model for each message from the downloaded ones.
  bool get autoModel => _prefs.getBool(_kAutoModel) ?? true;
  set autoModel(bool value) {
    _prefs.setBool(_kAutoModel, value);
    notifyListeners();
  }

  /// What the assistant calls itself. The user can rename it in a chat
  /// ("your name is Echo") or in Settings.
  String get assistantName {
    final String n = _prefs.getString(_kAssistantName) ?? '';
    return n.isEmpty ? 'Echo' : n;
  }

  set assistantName(String value) {
    _prefs.setString(_kAssistantName, value.trim());
    notifyListeners();
  }

  /// Free text: "I'm a nurse in Lahore, learning Spanish."
  String get aboutUser => _prefs.getString(_kAboutUser) ?? '';
  set aboutUser(String value) {
    _prefs.setString(_kAboutUser, value.trim());
    notifyListeners();
  }

  /// friendly, professional, playful or direct.
  String get tone => _prefs.getString(_kTone) ?? 'friendly';
  set tone(String value) {
    _prefs.setString(_kTone, value);
    notifyListeners();
  }

  /// Whether Echo saves facts about the user and uses them ("saved
  /// memories").
  bool get memoryEnabled => _prefs.getBool(_kMemory) ?? true;
  set memoryEnabled(bool value) {
    _prefs.setBool(_kMemory, value);
    notifyListeners();
  }

  /// Whether Echo may search earlier chats for context ("reference chat
  /// history"), separate from saved memories.
  bool get chatHistoryEnabled => _prefs.getBool(_kChatHistory) ?? true;
  set chatHistoryEnabled(bool value) {
    _prefs.setBool(_kChatHistory, value);
    notifyListeners();
  }

  /// 'phone' (the phone's recognizer, default) or 'echo' (offline model).
  String get voiceEngine => _prefs.getString(_kVoiceEngine) ?? 'phone';
  set voiceEngine(String value) {
    _prefs.setString(_kVoiceEngine, value);
    notifyListeners();
  }

  UserProfile get profile => UserProfile(
    name: userName,
    about: aboutUser,
    tone: tone,
    maxTokens: maxTokens,
    customInstructions: customInstructions,
    assistantName: assistantName,
  );

  String? get activeModelId => _prefs.getString(_kActiveModel);
  set activeModelId(String? id) {
    if (id == null) {
      _prefs.remove(_kActiveModel);
    } else {
      _prefs.setString(_kActiveModel, id);
    }
    notifyListeners();
  }

  /// Run models on the phone's GPU (Android). Off by default: on many phone
  /// GPUs it starts slowly or crashes in the driver, and the GPU also draws
  /// the screen.
  bool get useGpu => _prefs.getBool(_kGpu) ?? false;
  set useGpu(bool value) {
    _prefs.setBool(_kGpu, value);
    notifyListeners();
  }

  /// True while a GPU load runs. Still true at launch means the last one
  /// took the app down.
  bool get gpuTrying => _prefs.getBool(_kGpuTrying) ?? false;
  set gpuTrying(bool value) => _prefs.setBool(_kGpuTrying, value);
}
