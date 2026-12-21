import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoSlider, CupertinoSwitch;
import 'package:llamadart/llamadart.dart' show ModelDownloadProgress;
import 'package:material_ui/material_ui.dart';

import '../ui/icons.dart';

import '../app_scope.dart';
import '../services/catalog.dart';
import '../services/chat_search.dart';
import '../services/settings.dart';
import 'learning_screen.dart';
import 'memories_screen.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Settings s = app.settings;
    return GlassPage(
      title: 'Settings',
      body: ListenableBuilder(
        listenable: s,
        builder: (BuildContext context, _) {
          final TextTheme t = context.text;
          final Palette p = context.palette;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              GlassPage.topInset(context),
              16,
              40,
            ),
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.only(left: 4),
                child: LargeTitle('Settings'),
              ),
              const SectionLabel('About you'),
              _Group(
                children: <Widget>[
                  _Row(
                    icon: AppIcons.personCircle,
                    title: 'Your name',
                    subtitle: s.userName.isEmpty ? 'Not set' : s.userName,
                    onTap: () => _editText(
                      context,
                      title: 'Your name',
                      hint: 'What should Echo call you?',
                      initial: s.userName,
                      lines: 1,
                      onSave: (String v) => s.userName = v,
                    ),
                  ),
                  _Row(
                    icon: AppIcons.sparkle,
                    title: "Assistant's name",
                    subtitle: s.assistantName,
                    onTap: () => _editText(
                      context,
                      title: "Assistant's name",
                      intro:
                          'What the assistant calls itself. You can also say '
                          '"your name is …" in a chat.',
                      hint: 'Echo',
                      initial: s.assistantName,
                      lines: 1,
                      onSave: (String v) => s.assistantName = v,
                    ),
                  ),
                  _Row(
                    icon: AppIcons.idCard,
                    title: 'About you',
                    subtitle: s.aboutUser.isEmpty
                        ? 'Work, interests, what you use Echo for'
                        : s.aboutUser,
                    onTap: () => _editText(
                      context,
                      title: 'About you',
                      intro:
                          'Echo reads this before every chat, so answers fit '
                          'you from the first message.',
                      hint:
                          'e.g. I\'m a nurse in Lahore. I like cooking and '
                          'I\'m learning Spanish.',
                      initial: s.aboutUser,
                      onSave: (String v) => s.aboutUser = v,
                    ),
                  ),
                ],
              ),
              const SectionLabel('Memory'),
              _Group(
                children: <Widget>[
                  _Row(
                    icon: AppIcons.sparkle,
                    title: 'Saved memories',
                    subtitle: 'Facts you share, kept for later',
                    trailing: CupertinoSwitch(
                      value: s.memoryEnabled,
                      onChanged: (bool v) => s.memoryEnabled = v,
                    ),
                  ),
                  ListenableBuilder(
                    listenable: app.memory,
                    builder: (BuildContext context, _) => _Row(
                      icon: AppIcons.memory,
                      title: 'Manage memories',
                      subtitle: app.memory.isEmpty
                          ? 'Nothing saved yet'
                          : '${app.memory.length} saved',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const MemoriesScreen(),
                        ),
                      ),
                    ),
                  ),
                  _Row(
                    icon: AppIcons.chats,
                    title: 'Reference past chats',
                    subtitle: 'Echo can look back at earlier chats',
                    trailing: CupertinoSwitch(
                      value: s.chatHistoryEnabled,
                      onChanged: (bool v) => s.chatHistoryEnabled = v,
                    ),
                  ),
                  if (s.chatHistoryEnabled) const _SearchModelRow(),
                  ListenableBuilder(
                    listenable: app.learning,
                    builder: (BuildContext context, _) => _Row(
                      icon: AppIcons.brain,
                      title: 'What Echo has learned',
                      subtitle: !s.learningEnabled
                          ? 'Off'
                          : app.learning.isEmpty
                          ? 'Learns how you like replies'
                          : '${app.learning.lessons.length + app.learning.modelChoices.length + app.learning.likedAnswers.length} notes',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LearningScreen(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SectionLabel('Voice input'),
              const _VoiceGroup(),
              const SectionLabel('Echo'),
              _Group(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Personality', style: t.bodyLarge),
                        const SizedBox(height: 12),
                        _Segmented<String>(
                          value: s.tone,
                          options: const <(String, String)>[
                            ('friendly', 'Friendly'),
                            ('direct', 'Direct'),
                            ('professional', 'Formal'),
                            ('playful', 'Playful'),
                          ],
                          onChanged: (String v) => s.tone = v,
                        ),
                      ],
                    ),
                  ),
                  _Row(
                    icon: AppIcons.sliders,
                    title: 'Custom instructions',
                    subtitle: s.customInstructions.isEmpty
                        ? 'None'
                        : s.customInstructions,
                    onTap: () => _editText(
                      context,
                      title: 'Custom instructions',
                      intro:
                          'Anything else Echo should always do. It reads '
                          'this before every reply.',
                      hint: 'e.g. Use metric units. Keep code in Python.',
                      initial: s.customInstructions,
                      onSave: (String v) => s.customInstructions = v,
                    ),
                  ),
                  _Row(
                    icon: AppIcons.lightbulb,
                    title: 'Think before answering',
                    subtitle:
                        'Echo decides: only hard questions, never on Quick',
                    trailing: CupertinoSwitch(
                      value: s.thinking,
                      onChanged: (bool v) => s.thinking = v,
                    ),
                  ),
                  if (Platform.isAndroid)
                    _Row(
                      icon: AppIcons.chip,
                      title: 'Use the GPU (experimental)',
                      subtitle: app.assistant.gpuFailed
                          ? "Your phone's GPU couldn't run the model, so "
                                'Echo uses the CPU'
                          : 'Can be faster on some phones. Turns itself off '
                                'if it crashes',
                      trailing: CupertinoSwitch(
                        value: s.useGpu,
                        onChanged: (bool v) {
                          s.useGpu = v;
                          app.assistant.gpuFailed = false;
                          unawaited(app.assistant.reload());
                        },
                      ),
                    ),
                ],
              ),
              const SectionLabel('Replies'),
              _Group(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Length', style: t.bodyLarge),
                        const SizedBox(height: 12),
                        _Segmented<int>(
                          value: _lengthBucket(s.maxTokens),
                          options: const <(int, String)>[
                            (384, 'Short'),
                            (1024, 'Medium'),
                            (2048, 'Long'),
                          ],
                          onChanged: (int v) => s.maxTokens = v,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Text('Creativity', style: t.bodyLarge),
                            const Spacer(),
                            Text(
                              _creativityLabel(s.temperature),
                              style: t.labelMedium,
                            ),
                          ],
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: CupertinoSlider(
                            value: s.temperature,
                            min: 0,
                            max: 1.5,
                            divisions: 15,
                            activeColor: p.accent,
                            onChanged: (double v) => s.temperature = v,
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text('Precise', style: t.labelSmall),
                            Text('Creative', style: t.labelSmall),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SectionLabel('Appearance'),
              _Group(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: _Segmented<String>(
                      value: s.appearance,
                      options: const <(String, String)>[
                        ('dark', 'Dark'),
                        ('light', 'Light'),
                        ('system', 'System'),
                      ],
                      onChanged: (String v) => s.appearance = v,
                    ),
                  ),
                ],
              ),
              const SectionLabel('Data'),
              _Group(
                children: <Widget>[
                  _Row(
                    icon: AppIcons.trash,
                    iconColor: p.danger,
                    title: 'Delete all chats',
                    titleColor: p.danger,
                    onTap: () => _deleteAll(context),
                  ),
                  _Row(
                    icon: AppIcons.erase,
                    iconColor: p.danger,
                    title: 'Erase all memories',
                    titleColor: p.danger,
                    onTap: () => eraseMemories(context),
                  ),
                ],
              ),
              const SectionLabel('Privacy'),
              _Group(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(AppIcons.shield, size: 22, color: p.success),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            'Echo runs entirely on this phone. Your messages '
                            'and memories are never sent anywhere: no '
                            'account, no server, no analytics. The internet '
                            'is only used to download models.',
                            style: t.bodySmall?.copyWith(color: p.text),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Center(
                child: Column(
                  children: <Widget>[
                    const AppMark(size: 28),
                    const SizedBox(height: 8),
                    Text('Echo 0.14.0', style: t.labelMedium),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static int _lengthBucket(int tokens) =>
      tokens <= 512 ? 384 : (tokens <= 1536 ? 1024 : 2048);

  static String _creativityLabel(double t) => t < 0.4
      ? 'Precise'
      : t < 0.9
      ? 'Balanced'
      : 'Creative';

  Future<void> _deleteAll(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    final bool ok = await confirm(
      context,
      title: 'Delete all chats?',
      message:
          'Every conversation on this phone will be removed. This '
          'can\'t be undone.',
      action: 'Delete all',
      destructive: true,
    );
    if (!ok || app.chat.isGenerating) return;
    app.chat.newChat();
    await app.store.deleteAll();
    await app.search.clear();
  }
}

/// Picks the speech engine and manages Echo's offline voice model.
class _VoiceGroup extends StatelessWidget {
  const _VoiceGroup();

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Settings s = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[s, app.models]),
      builder: (BuildContext context, _) {
        final bool installed =
            app.models.isInstalled(voiceModel.id) &&
            app.models.isInstalled(voiceProjector.id);
        final bool downloading =
            app.models.downloadingId == voiceModel.id ||
            app.models.downloadingId == voiceProjector.id;
        final ModelDownloadProgress? progress = app.models.snapshot.progress;
        final int total = voiceModel.approxBytes + voiceProjector.approxBytes;
        final String subtitle;
        if (downloading) {
          final int? size = progress?.totalBytes;
          final String part = app.models.downloadingId == voiceModel.id
              ? '1 of 2'
              : '2 of 2';
          subtitle = size == null || size == 0
              ? 'Downloading $part…'
              : 'Downloading $part… '
                    '${(progress!.receivedBytes * 100 / size).round()}%';
        } else if (installed) {
          subtitle = 'On phone · audio never leaves it';
        } else if (app.models.failedId == voiceModel.id ||
            app.models.failedId == voiceProjector.id) {
          subtitle = 'Download failed. Tap to try again';
        } else {
          subtitle = 'Download (${formatBytes(total)}) for fully offline voice';
        }
        return _Group(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Turn speech into text with',
                    style: context.text.bodyLarge,
                  ),
                  const SizedBox(height: 12),
                  _Segmented<String>(
                    value: installed ? s.voiceEngine : 'phone',
                    options: const <(String, String)>[
                      ('phone', 'Phone'),
                      ('echo', 'Echo offline'),
                    ],
                    onChanged: (String v) {
                      if (v == 'echo' && !installed) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Download the offline voice model below first.',
                            ),
                          ),
                        );
                        return;
                      }
                      s.voiceEngine = v;
                    },
                  ),
                  const SizedBox(height: 10),
                  Text(
                    installed && s.voiceEngine == 'echo'
                        ? 'Private and offline. Text appears a few seconds '
                              'after you stop recording.'
                        : 'Instant, using your phone\'s recognizer. Some '
                              'phones send the audio to their maker to '
                              'transcribe it.',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            _Row(
              icon: AppIcons.waveform,
              title: 'Offline voice model',
              subtitle: subtitle,
              trailing: downloading
                  ? GestureDetector(
                      onTap: app.models.cancelDownload,
                      child: Icon(
                        AppIcons.removeFill,
                        color: context.palette.muted,
                        size: 22,
                      ),
                    )
                  : installed
                  ? Icon(AppIcons.checkCircle, color: context.palette.success)
                  : null,
              onTap: downloading || app.models.downloadingId != null
                  ? null
                  : installed
                  ? () => _remove(context)
                  : () => _download(context),
            ),
          ],
        );
      },
    );
  }

  Future<void> _download(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    for (final ModelInfo m in <ModelInfo>[voiceModel, voiceProjector]) {
      if (app.models.isInstalled(m.id)) continue;
      if (!await app.models.download(m)) return;
    }
    app.settings.voiceEngine = 'echo';
  }

  Future<void> _remove(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    final bool ok = await confirm(
      context,
      title: 'Remove offline voice?',
      message:
          'Frees ${formatBytes(voiceModel.approxBytes + voiceProjector.approxBytes)}. '
          'Voice input will use your phone\'s recognizer.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok) return;
    app.settings.voiceEngine = 'phone';
    await app.models.delete(voiceModel);
    await app.models.delete(voiceProjector);
  }
}

/// Downloads or removes the small search model that lets Echo find earlier
/// chats by meaning. Without it, past-chat search matches words.
class _SearchModelRow extends StatelessWidget {
  const _SearchModelRow();

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.models, app.search]),
      builder: (BuildContext context, _) {
        final bool installed = app.models.isInstalled(searchModel.id);
        final bool downloading = app.models.downloadingId == searchModel.id;
        final bool busy = app.models.downloadingId != null && !downloading;
        final ModelDownloadProgress? progress = app.models.snapshot.progress;
        final String subtitle;
        if (downloading) {
          final int? total = progress?.totalBytes;
          subtitle = total == null || total == 0
              ? 'Downloading…'
              : 'Downloading… ${(progress!.receivedBytes * 100 / total).round()}%';
        } else if (installed) {
          subtitle = app.search.isIndexing
              ? 'Reading your chats…'
              : 'On phone · searches by meaning';
        } else if (app.models.failedId == searchModel.id) {
          subtitle = 'Download failed. Tap to try again';
        } else {
          subtitle = 'Download (${searchModel.sizeLabel}) to search by meaning';
        }
        return _Row(
          icon: AppIcons.search,
          title: 'Smarter chat search',
          subtitle: subtitle,
          trailing: downloading
              ? GestureDetector(
                  onTap: app.models.cancelDownload,
                  child: Icon(
                    AppIcons.removeFill,
                    color: context.palette.muted,
                    size: 22,
                  ),
                )
              : installed
              ? Icon(AppIcons.checkCircle, color: context.palette.success)
              : null,
          onTap: downloading || busy
              ? null
              : installed
              ? () => _remove(context)
              : () => _download(context),
        );
      },
    );
  }

  Future<void> _download(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    if (await app.models.download(searchModel)) {
      final String? path = app.models.pathFor(searchModel.id);
      if (path != null) app.search.embedder = LlamaEmbedder(path);
    }
  }

  Future<void> _remove(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    final bool ok = await confirm(
      context,
      title: 'Remove smarter search?',
      message:
          'Frees ${searchModel.sizeLabel}. Echo will search earlier chats by '
          'matching words instead.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok) return;
    app.search.embedder = null;
    await app.search.clear();
    await app.models.delete(searchModel);
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Container(
      decoration: ShapeDecoration(
        color: p.surface,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(26),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0)
              Divider(indent: 58, color: p.border, height: 0.5, thickness: 0.5),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor,
    this.titleColor,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? iconColor;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 28,
              child: Icon(icon, color: iconColor ?? p.accent, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: context.text.bodyLarge?.copyWith(color: titleColor),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall,
                    ),
                ],
              ),
            ),
            if (trailing != null)
              trailing!
            else if (onTap != null && titleColor == null)
              Icon(AppIcons.chevronRight, color: p.faint, size: 15),
          ],
        ),
      ),
    );
  }
}

/// An iOS segmented control: a capsule track with a glass thumb that
/// slides to the selected option.
class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final int index = options.indexWhere(((T, String) o) => o.$1 == value);
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: p.text.withValues(alpha: dark ? 0.1 : 0.06),
        shape: const StadiumBorder(),
      ),
      child: Stack(
        children: <Widget>[
          AnimatedAlign(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutBack,
            alignment: Alignment(
              options.length == 1
                  ? 0
                  : -1 +
                        2 *
                            index.clamp(0, options.length - 1) /
                            (options.length - 1),
              0,
            ),
            child: FractionallySizedBox(
              widthFactor: 1 / options.length,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: dark ? const Color(0xFF636366) : Colors.white,
                  shape: const StadiumBorder(),
                  shadows: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: <Widget>[
              for (final (T v, String label) in options)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(v),
                    child: Center(
                      child: Text(
                        label,
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: v == value
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: p.text,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens a full-screen editor for one text setting.
void _editText(
  BuildContext context, {
  required String title,
  required String hint,
  required String initial,
  required ValueChanged<String> onSave,
  String? intro,
  int lines = 8,
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _TextEditScreen(
        title: title,
        intro: intro,
        hint: hint,
        initial: initial,
        lines: lines,
        onSave: onSave,
      ),
    ),
  );
}

class _TextEditScreen extends StatefulWidget {
  const _TextEditScreen({
    required this.title,
    required this.hint,
    required this.initial,
    required this.onSave,
    required this.lines,
    this.intro,
  });

  final String title;
  final String? intro;
  final String hint;
  final String initial;
  final int lines;
  final ValueChanged<String> onSave;

  @override
  State<_TextEditScreen> createState() => _TextEditScreenState();
}

class _TextEditScreenState extends State<_TextEditScreen> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _save() {
    widget.onSave(_c.text.trim());
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final TextTheme t = context.text;
    final bool single = widget.lines == 1;
    return GlassPage(
      title: widget.title,
      actions: <Widget>[
        GlassIconButton(
          icon: AppIcons.check,
          tooltip: 'Save',
          tint: p.accent,
          onPressed: _save,
        ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(20, GlassPage.topInset(context), 20, 20),
        children: <Widget>[
          if (widget.intro != null) ...<Widget>[
            Text(widget.intro!, style: t.bodyMedium?.copyWith(color: p.muted)),
            const SizedBox(height: 16),
          ],
          TextField(
            controller: _c,
            autofocus: true,
            minLines: widget.lines,
            maxLines: single ? 1 : 16,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: single ? TextInputAction.done : null,
            onSubmitted: single ? (_) => _save() : null,
            style: t.bodyLarge,
            decoration: fieldDecoration(context, widget.hint),
          ),
          const SizedBox(height: 8),
          if (_c.text.isNotEmpty || widget.initial.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(_c.clear),
                icon: Icon(AppIcons.backspace, color: p.muted, size: 18),
                label: Text('Clear', style: TextStyle(color: p.muted)),
              ),
            ),
        ],
      ),
    );
  }
}
