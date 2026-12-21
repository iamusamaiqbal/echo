import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoContextMenu, CupertinoContextMenuAction;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/icons.dart';

import '../app_scope.dart';
import '../services/assistant.dart';
import '../services/calculator.dart';
import '../services/catalog.dart';
import '../services/chat_store.dart';
import '../services/learning.dart';
import '../services/voice.dart';
import '../ui/markdown.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'chat_drawer.dart';
import 'models_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureModelLoaded();
  }

  void _ensureModelLoaded() {
    final AppScope app = AppScope.of(context);
    final String? path = app.models.pathFor(app.settings.activeModelId ?? '');
    if (path != null &&
        !app.assistant.isLoaded(path) &&
        app.assistant.status != EngineStatus.loading) {
      unawaited(app.assistant.load(path));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send([String? text]) {
    final AppScope app = AppScope.of(context);
    final String value = text ?? _input.text;
    if (value.trim().isEmpty || !app.assistant.isReady) return;
    HapticFeedback.lightImpact();
    app.chat.send(value);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        app.chat,
        app.assistant,
        app.settings,
      ]),
      builder: (BuildContext context, _) {
        final ModelInfo? model = modelById(app.settings.activeModelId);
        final EdgeInsets pad = MediaQuery.paddingOf(context);
        final EdgeInsets insets = EdgeInsets.only(
          top: pad.top + 72,
          bottom: pad.bottom + 88,
        );
        return Scaffold(
          drawer: const ChatDrawer(),
          drawerScrimColor: Colors.black.withValues(alpha: 0.3),
          // One shared backdrop for all the glass over the conversation,
          // so scrolling blurs the screen once per frame, not per surface.
          body: BackdropGroup(
            child: Ambient(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: app.chat.messages.isEmpty
                          ? _EmptyState(
                              key: ValueKey<String>(
                                'empty-${app.chat.isTemporary}',
                              ),
                              insets: insets,
                              onPick: _send,
                              temporary: app.chat.isTemporary,
                            )
                          : _MessageList(
                              key: ValueKey<String?>(app.chat.current?.id),
                              insets: insets,
                              messages: app.chat.messages,
                            ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Stack(
                      children: <Widget>[
                        EdgeFade(height: pad.top + 124, solid: pad.top + 64),
                        Padding(
                          padding: EdgeInsets.fromLTRB(16, pad.top + 8, 16, 0),
                          child: Column(
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Builder(
                                    builder: (BuildContext context) =>
                                        GlassIconButton(
                                          icon: AppIcons.sidebar,
                                          tooltip: 'Chats',
                                          onPressed: () =>
                                              Scaffold.of(context).openDrawer(),
                                        ),
                                  ),
                                  Expanded(
                                    child: Center(
                                      child: _ModelButton(
                                        label:
                                            app.settings.autoModel &&
                                                app
                                                        .models
                                                        .installedModels
                                                        .length >
                                                    1
                                            ? 'Auto'
                                            : model?.name ?? 'Echo',
                                      ),
                                    ),
                                  ),
                                  if (app.chat.messages.isEmpty)
                                    // Like ChatGPT: a fresh chat can be made
                                    // temporary before the first message.
                                    GlassIconButton(
                                      icon: app.chat.isTemporary
                                          ? AppIcons.ghostFill
                                          : AppIcons.ghost,
                                      tooltip: app.chat.isTemporary
                                          ? 'Turn off temporary chat'
                                          : 'Temporary chat',
                                      iconColor: app.chat.isTemporary
                                          ? context.palette.accent
                                          : null,
                                      onPressed: () {
                                        HapticFeedback.selectionClick();
                                        app.chat.newChat(
                                          temporary: !app.chat.isTemporary,
                                        );
                                      },
                                    )
                                  else
                                    GlassIconButton(
                                      icon: AppIcons.compose,
                                      tooltip: 'New chat',
                                      onPressed: app.chat.isGenerating
                                          ? null
                                          : app.chat.newChat,
                                    ),
                                ],
                              ),
                              _EngineStatusBar(onRetry: _ensureModelLoaded),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: <Widget>[
                        EdgeFade(height: pad.bottom + 110, top: false),
                        _Composer(
                          controller: _input,
                          focus: _focus,
                          onSend: _send,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The model's name in the app bar; opens the quick switcher.
class _ModelButton extends StatelessWidget {
  const _ModelButton({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return GlassPressable(
      onTap: () => showModelSwitcher(context),
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const AppMark(size: 28),
          const SizedBox(width: 8),
          Text(label, style: context.text.titleMedium),
          const SizedBox(width: 5),
          Icon(AppIcons.chevronDown, color: p.muted, size: 13),
        ],
      ),
    );
  }
}

/// Bottom sheet listing downloaded models, plus a way to get more.
Future<void> showModelSwitcher(BuildContext context) {
  final AppScope app = AppScope.of(context);
  return showGlassSheet<void>(
    context,
    builder: (BuildContext ctx) {
      final Palette p = ctx.palette;
      final TextTheme t = ctx.text;
      return SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                child: Text('Model', style: t.titleLarge),
              ),
              if (app.models.installedModels.length > 1)
                _SheetRow(
                  title: 'Auto',
                  subtitle: 'Picks the right model for each message',
                  icon: AppIcons.sparkle,
                  selected: app.settings.autoModel,
                  onTap: () {
                    Navigator.pop(ctx);
                    app.settings.autoModel = true;
                  },
                ),
              for (final ModelInfo m in app.models.installedModels)
                _SheetRow(
                  title: m.name,
                  subtitle: m.tagline,
                  selected:
                      m.id == app.settings.activeModelId &&
                      !(app.settings.autoModel &&
                          app.models.installedModels.length > 1),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (app.chat.isGenerating) return;
                    app.settings.autoModel = false;
                    if (m.id == app.settings.activeModelId) return;
                    app.settings.activeModelId = m.id;
                    unawaited(app.assistant.load(app.models.pathFor(m.id)!));
                  },
                ),
              const SizedBox(height: 8),
              _SheetRow(
                title: 'Get more models',
                subtitle: 'Download, delete and compare',
                icon: AppIcons.download,
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ModelsScreen(),
                    ),
                  );
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                child: Text(
                  'All models run on this phone. Nothing is sent online.',
                  style: t.bodySmall?.copyWith(color: p.faint),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.selected = false,
    this.icon,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool selected;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? p.text.withValues(alpha: 0.07) : Colors.transparent,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: <Widget>[
                if (icon != null)
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, size: 20, color: p.accent),
                  )
                else
                  const AppMark(size: 36),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title, style: context.text.titleSmall),
                      Text(
                        subtitle,
                        style: context.text.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (selected) Icon(AppIcons.check, color: p.accent, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EngineStatusBar extends StatelessWidget {
  const _EngineStatusBar({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final Assistant a = AppScope.of(context).assistant;
    final Palette p = context.palette;
    final TextTheme t = context.text;
    final Widget child = switch (a.status) {
      EngineStatus.loading => Padding(
        key: const ValueKey<String>('loading'),
        padding: const EdgeInsets.only(top: 10),
        child: Glass(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: ShimmerText(const <String>[
            'Waking up Echo…',
            'Stretching the neurons…',
            'Loading everything it knows…',
            'Almost ready…',
          ], style: t.labelLarge),
        ),
      ),
      EngineStatus.failed => Padding(
        key: const ValueKey<String>('failed'),
        padding: const EdgeInsets.only(top: 10),
        child: Glass(
          radius: 24,
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(
            children: <Widget>[
              Icon(AppIcons.warning, color: p.danger, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Couldn\'t load the model. Close other apps to free memory, '
                  'or pick a smaller model.',
                  style: t.bodySmall?.copyWith(color: p.text),
                ),
              ),
              TextButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ),
      _ => const SizedBox.shrink(key: ValueKey<String>('none')),
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: child,
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    super.key,
    required this.onPick,
    required this.insets,
    this.temporary = false,
  });

  final void Function(String) onPick;
  final EdgeInsets insets;
  final bool temporary;

  static const List<(IconData, String, String, String)> _ideas =
      <(IconData, String, String, String)>[
        (
          AppIcons.pencilLine,
          'Write',
          'a polite email',
          'Write a short, polite email asking my manager for Friday off.',
        ),
        (
          AppIcons.lightbulb,
          'Explain',
          'like I\'m five',
          'Explain how the internet works like I\'m five years old.',
        ),
        (
          AppIcons.cook,
          'Cook',
          'with what I have',
          'Suggest a quick dinner I can make with eggs, rice and onions.',
        ),
        (
          AppIcons.gift,
          'Brainstorm',
          'gift ideas',
          'Give me 5 thoughtful birthday gift ideas for a friend who loves '
              'books.',
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final bool ready = AppScope.of(context).assistant.isReady;
    final TextTheme t = context.text;
    final Palette p = context.palette;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) =>
          SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, insets.top, 20, insets.bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: c.maxHeight - insets.vertical,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const SizedBox(height: 12),
                  if (temporary)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Glass(
                        radius: 40,
                        padding: const EdgeInsets.all(22),
                        child: Icon(AppIcons.ghost, size: 36, color: p.accent),
                      ),
                    )
                  else
                    const GlowOrb(size: 132),
                  const SizedBox(height: 12),
                  Text(
                    temporary ? 'Temporary chat' : 'What\'s on your mind?',
                    style: t.displaySmall?.copyWith(fontSize: 30),
                  ),
                  if (temporary)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Not saved to your chats. Echo won\'t use or save '
                        'memories here.',
                        textAlign: TextAlign.center,
                        style: t.bodyMedium?.copyWith(color: p.muted),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(AppIcons.lock, size: 12, color: p.muted),
                      const SizedBox(width: 5),
                      Text(
                        'Private  ·  Offline  ·  On-device',
                        style: t.labelMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Runs on your phone. AI can make mistakes.',
                    style: t.labelMedium?.copyWith(color: p.faint),
                  ),
                  const SizedBox(height: 32),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.55,
                    children: <Widget>[
                      for (final (
                            IconData icon,
                            String title,
                            String sub,
                            String prompt,
                          )
                          in _ideas)
                        SurfaceCard(
                          padding: const EdgeInsets.all(14),
                          onTap: ready ? () => onPick(prompt) : null,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(icon, size: 22, color: p.accent),
                              const Spacer(),
                              Text(title, style: t.titleSmall),
                              Text(
                                sub,
                                style: t.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
    );
  }
}

class _MessageList extends StatefulWidget {
  const _MessageList({super.key, required this.messages, required this.insets});

  final List<Message> messages;
  final EdgeInsets insets;

  @override
  State<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<_MessageList> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _away = ValueNotifier<bool>(false);

  /// Messages already on screen when the chat opened, or already faded in.
  /// Only new ones animate, so scrolling back doesn't replay the fade.
  late final Map<Message, DateTime> _shown = Map<Message, DateTime>.identity()
    ..addEntries(
      widget.messages.map((Message m) => MapEntry<Message, DateTime>(m, _old)),
    );
  static final DateTime _old = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _away.value = _scroll.offset > 240);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _away.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final List<Message> messages = widget.messages;
    final EdgeInsets insets = widget.insets;
    return Stack(
      children: <Widget>[
        // Tapping the conversation puts the keyboard away, as on iOS.
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          // Reversed so the newest message sits at the bottom and the list
          // follows the streaming reply (and the keyboard) on its own.
          child: ListView.builder(
            controller: _scroll,
            reverse: true,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(20, insets.top, 20, insets.bottom),
            itemCount: messages.length,
            itemBuilder: (BuildContext context, int i) {
              final int index = messages.length - 1 - i;
              final Message m = messages[index];
              final bool isLast = index == messages.length - 1;
              // Fading for the first moment after it appears; afterwards
              // (and when scrolled back into view) drawn plainly.
              final DateTime first = _shown.putIfAbsent(m, DateTime.now);
              final bool fresh =
                  DateTime.now().difference(first) <
                  const Duration(milliseconds: 400);
              return _Appear(
                key: ObjectKey(m),
                animate: fresh,
                child: m.role == Role.user
                    ? _UserBubble(text: m.text)
                    : _AssistantMessage(
                        message: m,
                        streaming: isLast && app.chat.isGenerating,
                        canRegenerate: isLast && !app.chat.isGenerating,
                      ),
              );
            },
          ),
        ),
        // Jump back to the newest message, like Messages does.
        Positioned(
          left: 0,
          right: 0,
          bottom: insets.bottom + 4,
          child: ValueListenableBuilder<bool>(
            valueListenable: _away,
            builder: (BuildContext context, bool away, _) => AnimatedScale(
              scale: away ? 1 : 0,
              duration: const Duration(milliseconds: 260),
              curve: away ? Curves.easeOutBack : Curves.easeIn,
              child: Center(
                child: GlassIconButton(
                  icon: AppIcons.arrowDown,
                  tooltip: 'Jump to latest',
                  size: 40,
                  onPressed: () => _scroll.animateTo(
                    0,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Long-press menu for a message, as on iOS: the message lifts out over a
/// blurred screen with Copy (and Try again) under it. A long reply lifts as
/// a preview at most about half the screen tall, scrollable, so it always
/// fits on screen; before, a lifted reply taller than the screen left only
/// the grey blur showing.
Widget _withMenu(
  BuildContext context, {
  required String text,
  required Widget child,
  VoidCallback? onRegenerate,
}) {
  if (text.isEmpty) return child;
  final double maxLift = MediaQuery.sizeOf(context).height * 0.5;
  return CupertinoContextMenu.builder(
    enableHapticFeedback: true,
    actions: <Widget>[
      CupertinoContextMenuAction(
        trailingIcon: AppIcons.copy,
        onPressed: () {
          Clipboard.setData(ClipboardData(text: text));
          Navigator.pop(context);
        },
        child: const Text('Copy'),
      ),
      if (onRegenerate != null)
        CupertinoContextMenuAction(
          trailingIcon: AppIcons.retry,
          onPressed: () {
            Navigator.pop(context);
            onRegenerate();
          },
          child: const Text('Try again'),
        ),
    ],
    builder: (BuildContext context, Animation<double> a) {
      final bool open = a.value >= CupertinoContextMenu.animationOpensAt;
      return Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          // In the chat the message keeps its full height; lifted, it is
          // capped so it never runs off the screen.
          constraints: BoxConstraints(
            maxHeight: open ? maxLift : double.infinity,
          ),
          child: open
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.palette.bg,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: child,
                    ),
                  ),
                )
              : child,
        ),
      );
    },
  );
}

/// Fades and slides a new message in, once.
class _Appear extends StatelessWidget {
  const _Appear({super.key, required this.child, this.animate = true});

  final Widget child;
  final bool animate;

  @override
  Widget build(BuildContext context) => !animate
      ? child
      : TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          builder: (BuildContext context, double v, Widget? c) => Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(0, 12 * (1 - v)),
              child: c,
            ),
          ),
          child: child,
        );
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return _withMenu(context, text: text, child: _bubble(context, p));
  }

  Widget _bubble(BuildContext context, Palette p) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        margin: const EdgeInsets.only(top: 16, bottom: 6, left: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: ShapeDecoration(
          color: p.userBubble,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        child: Text(text, style: context.text.bodyLarge),
      ),
    );
  }
}

class _AssistantMessage extends StatelessWidget {
  const _AssistantMessage({
    required this.message,
    required this.streaming,
    required this.canRegenerate,
  });

  final Message message;
  final bool streaming;
  final bool canRegenerate;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    return _withMenu(
      context,
      text: streaming ? '' : message.text,
      onRegenerate: canRegenerate && app.assistant.isReady
          ? app.chat.regenerate
          : null,
      // While it's being written, only this reply rebuilds as words arrive.
      child: streaming
          ? RepaintBoundary(
              child: ValueListenableBuilder<int>(
                valueListenable: app.chat.typed,
                builder: (BuildContext context, _, _) => _body(context, app, p),
              ),
            )
          : _body(context, app, p),
    );
  }

  Widget _body(BuildContext context, AppScope app, Palette p) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (message.calculations.isNotEmpty)
                  _Thoughts.calculations(message.calculations),
                if (message.thinking.isNotEmpty)
                  _Thoughts(
                    text: message.thinking,
                    active: streaming && message.text.isEmpty,
                  ),
                if (message.text.isEmpty && streaming)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: ShimmerText(
                      <String>[app.chat.status],
                      key: ValueKey<String>(app.chat.status),
                      style: context.text.bodyLarge,
                    ),
                  )
                else if (message.text.isNotEmpty)
                  streaming
                      ? StreamingMarkdown(message.text)
                      : AppMarkdown(message.text),
                if (!streaming && message.text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      children: <Widget>[
                        _SmallAction(
                          icon: AppIcons.copy,
                          tooltip: 'Copy',
                          onTap: () {
                            Clipboard.setData(
                              ClipboardData(text: message.text),
                            );
                            HapticFeedback.selectionClick();
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Copied to clipboard'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          },
                        ),
                        if (canRegenerate)
                          _SmallAction(
                            icon: AppIcons.retry,
                            tooltip: 'Try again',
                            onTap: app.assistant.isReady
                                ? app.chat.regenerate
                                : null,
                          ),
                        if (!app.chat.isTemporary) ...<Widget>[
                          _SmallAction(
                            icon: message.rating > 0
                                ? AppIcons.thumbsUpFill
                                : AppIcons.thumbsUp,
                            tooltip: 'Good reply',
                            selected: message.rating > 0,
                            onTap: () => _rate(context, app, 1),
                          ),
                          _SmallAction(
                            icon: message.rating < 0
                                ? AppIcons.thumbsDownFill
                                : AppIcons.thumbsDown,
                            tooltip: 'Bad reply',
                            selected: message.rating < 0,
                            onTap: () => _rate(context, app, -1),
                          ),
                        ],
                        if (message.model.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              message.model,
                              style: context.text.bodySmall?.copyWith(
                                color: p.faint,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (message.sources.isNotEmpty &&
                    !streaming &&
                    message.text.isNotEmpty)
                  _SourcesPill(message.sources),
                if (message.note.isNotEmpty && !streaming)
                  _MemoryNote(message.note)
                else if (canRegenerate && app.chat.isLearning)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: ShimmerText(const <String>[
                      'Taking notes…',
                      'Filing that away…',
                    ], style: context.text.labelMedium),
                  ),
                if (streaming && message.text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        gradient: p.gradient,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallAction extends StatelessWidget {
  const _SmallAction({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onTap,
    visualDensity: VisualDensity.compact,
    iconSize: 17,
    color: selected ? context.palette.accent : context.palette.muted,
    icon: Icon(icon),
  );
}

extension on _AssistantMessage {
  /// 👍 or 👎 (tapping the chosen one again takes it back). 👎 asks what
  /// was wrong, so Echo knows what to learn.
  Future<void> _rate(BuildContext context, AppScope app, int rating) async {
    HapticFeedback.selectionClick();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (message.rating == rating) {
      await app.chat.rate(message, 0);
      return;
    }
    Complaint? why;
    if (rating < 0) {
      why = await showGlassSheet<Complaint>(
        context,
        builder: (BuildContext ctx) => Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text('What was wrong?', style: ctx.text.titleMedium),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Echo learns from this, on your phone.',
                    style: ctx.text.bodySmall,
                  ),
                ),
                for (final Complaint c in Complaint.values)
                  ListTile(
                    title: Text(c.label),
                    onTap: () => Navigator.pop(ctx, c),
                  ),
              ],
            ),
          ),
        ),
      );
      if (why == null) return;
    }
    final String? learned = await app.chat.rate(message, rating, why: why);
    if (learned == null) return;
    messenger.showSnackBar(
      SnackBar(content: Text(learned), duration: const Duration(seconds: 3)),
    );
  }
}

/// The model's reasoning, collapsed into a pill until tapped.
class _Thoughts extends StatefulWidget {
  const _Thoughts({required this.text, required this.active})
    : icon = AppIcons.lightbulb,
      label = null,
      body = null;

  /// The calculator's working, collapsed the same way.
  _Thoughts.calculations(List<Calculation> steps)
    : text = '',
      active = false,
      icon = AppIcons.calculator,
      label = steps.length == 1
          ? 'Calculated 1 step'
          : 'Calculated ${steps.length} steps',
      body = _CalculationList(steps);

  final String text;
  final bool active;
  final IconData icon;
  final String? label;
  final Widget? body;

  @override
  State<_Thoughts> createState() => _ThoughtsState();
}

class _ThoughtsState extends State<_Thoughts> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final TextTheme t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: () => setState(() => _open = !_open),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: ShapeDecoration(
                color: p.text.withValues(alpha: 0.06),
                shape: const StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(widget.icon, size: 14, color: p.muted),
                  const SizedBox(width: 6),
                  Text(
                    widget.label ??
                        (widget.active ? 'Thinking…' : 'Thought process'),
                    style: t.labelMedium,
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _open ? AppIcons.chevronUp : AppIcons.chevronDown,
                    size: 11,
                    color: p.muted,
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            crossFadeState: _open
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: p.border, width: 2)),
              ),
              child: widget.body ?? Text(widget.text, style: t.bodySmall),
            ),
          ),
        ],
      ),
    );
  }
}

/// Each calculator step: "new weight = solids ÷ 0.02 = 50", and what it
/// means.
class _CalculationList extends StatelessWidget {
  const _CalculationList(this.steps);

  final List<Calculation> steps;

  @override
  Widget build(BuildContext context) {
    final TextTheme t = context.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final Calculation c in steps)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  c.line,
                  style: t.bodyMedium?.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                if (c.meaning.isNotEmpty) Text(c.meaning, style: t.bodySmall),
              ],
            ),
          ),
      ],
    );
  }
}

/// "Used 2 memories · 1 earlier chat": what a reply drew on. Tap to see
/// them, and open an earlier chat from there, like citations in Claude and
/// "Sources" in Gemini.
class _SourcesPill extends StatelessWidget {
  const _SourcesPill(this.sources);

  final List<Source> sources;

  String get _label {
    final int mem = sources.where((Source s) => !s.isChat).length;
    final int chats = sources.length - mem;
    return <String>[
      if (mem > 0) '$mem ${mem == 1 ? 'memory' : 'memories'}',
      if (chats > 0) '$chats earlier ${chats == 1 ? 'chat' : 'chats'}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _show(context),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
          decoration: ShapeDecoration(
            color: p.raised.withValues(alpha: 0.7),
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(AppIcons.search, size: 13, color: p.muted),
              const SizedBox(width: 6),
              Text(
                'Used $_label',
                style: context.text.labelMedium?.copyWith(color: p.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _show(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final TextTheme t = context.text;
    showGlassSheet<void>(
      context,
      builder: (BuildContext sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('What Echo used', style: t.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Only these were added to the reply\'s context.',
              style: t.bodyMedium?.copyWith(color: p.muted),
            ),
            const SizedBox(height: 12),
            for (final Source s in sources)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: s.isChat
                    ? () {
                        final Conversation? c = app.store.conversations
                            .where((Conversation c) => c.id == s.chatId)
                            .firstOrNull;
                        Navigator.of(sheet).pop();
                        if (c != null) {
                          app.chat.open(c);
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('That chat was deleted.'),
                            ),
                          );
                        }
                      }
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        s.isChat ? AppIcons.chats : AppIcons.memory,
                        color: p.accent,
                        size: 22,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              s.isChat ? s.title ?? 'Earlier chat' : s.text,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: t.bodyLarge,
                            ),
                            Text(
                              s.isChat
                                  ? 'You said: "${s.text}"'
                                  : 'Saved memory',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: t.bodySmall?.copyWith(color: p.muted),
                            ),
                          ],
                        ),
                      ),
                      if (s.isChat)
                        Icon(AppIcons.chevronRight, size: 15, color: p.faint),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shows what Echo remembered from this exchange.
class _MemoryNote extends StatelessWidget {
  const _MemoryNote(this.note);

  final String note;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
        decoration: ShapeDecoration(
          color: p.accent.withValues(alpha: 0.12),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.sparkle, size: 14, color: p.accent),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                note,
                style: context.text.labelMedium?.copyWith(color: p.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The message box's round buttons, and the gap around them on every side.
const double _buttonSize = 40;
const double _composerGap = 6;

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.focus,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final void Function([String?]) onSend;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_changed);
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.focus.removeListener(_changed);
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  Future<void> _record() async {
    final AppScope app = AppScope.of(context);
    HapticFeedback.mediumImpact();
    widget.focus.unfocus();
    if (!await app.voice.start()) _showError(app);
  }

  /// Stops recording and sends the words straight away, after anything
  /// already typed in the box.
  Future<void> _sendRecording() async {
    final AppScope app = AppScope.of(context);
    HapticFeedback.lightImpact();
    final String? text = await app.voice.finish();
    if (!mounted) return;
    if (text == null) {
      _showError(app);
      return;
    }
    final String before = widget.controller.text.trim();
    final String value = before.isEmpty ? text : '$before $text';
    if (app.chat.isGenerating || !app.assistant.isReady) {
      // Can't send yet: leave the words in the box to send when ready.
      widget.controller.text = value;
      return;
    }
    widget.onSend(value);
  }

  /// Stops recording and puts the words in the message box, to check and
  /// edit before sending.
  Future<void> _finish() async {
    final AppScope app = AppScope.of(context);
    HapticFeedback.lightImpact();
    final String? text = await app.voice.finish();
    if (!mounted) return;
    if (text == null) {
      _showError(app);
      return;
    }
    final String before = widget.controller.text.trimRight();
    final String value = before.isEmpty ? text : '$before $text';
    widget.controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    widget.focus.requestFocus();
  }

  void _showError(AppScope app) {
    final String? error = app.voice.error;
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.voice,
      builder: (BuildContext context, _) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Glass(
            // The same gap on every side of the buttons: [_composerGap]
            // around them, and they are as tall as one line of text.
            radius: _buttonSize / 2 + _composerGap,
            padding: const EdgeInsets.all(_composerGap),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              child: app.voice.isActive
                  ? _VoiceBar(
                      key: const ValueKey<String>('voice'),
                      onCancel: app.voice.cancel,
                      onDone: _finish,
                      onSend: _sendRecording,
                    )
                  : _textRow(context, app),
            ),
          ),
        ),
      ),
    );
  }

  Widget _textRow(BuildContext context, AppScope app) {
    final Palette p = context.palette;
    final TextTheme t = context.text;
    final bool generating = app.chat.isGenerating;
    final bool ready = app.assistant.isReady;
    final bool hasText = widget.controller.text.trim().isNotEmpty;
    final bool canSend = ready && hasText;
    return Row(
      key: const ValueKey<String>('text'),
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        const SizedBox(width: 12),
        Expanded(
          child: TextField(
            controller: widget.controller,
            focusNode: widget.focus,
            minLines: 1,
            maxLines: 6,
            style: t.bodyLarge,
            textCapitalization: TextCapitalization.sentences,
            cursorColor: p.accent,
            keyboardAppearance: Theme.of(context).brightness,
            decoration: InputDecoration(
              isCollapsed: true,
              hintText: ready ? 'Ask anything' : 'Getting ready…',
              hintStyle: t.bodyLarge?.copyWith(color: p.muted),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        ),
        const SizedBox(width: 4),
        // Voice is always one tap away, next to send, as in the Claude and
        // ChatGPT apps.
        _PlainIconButton(
          icon: AppIcons.mic,
          tooltip: 'Record a voice message',
          color: p.muted,
          onPressed: _record,
        ),
        const SizedBox(width: 2),
        // Level with a single line of text, and stays by the last line as
        // the field grows, like Messages.
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (Widget c, Animation<double> a) =>
              ScaleTransition(scale: a, child: c),
          child: generating
              ? GlassIconButton(
                  key: const ValueKey<String>('stop'),
                  icon: AppIcons.stop,
                  tooltip: 'Stop',
                  size: _buttonSize,
                  tint: p.text,
                  iconColor: p.bg,
                  onPressed: app.chat.stop,
                )
              : GlassIconButton(
                  key: const ValueKey<String>('send'),
                  icon: AppIcons.send,
                  tooltip: 'Send',
                  size: _buttonSize,
                  tint: canSend ? p.accent : p.faint,
                  onPressed: canSend ? () => widget.onSend() : null,
                ),
        ),
      ],
    );
  }
}

/// Replaces the message box while recording: cancel, a live waveform, stop
/// (to edit the words first) and send. While the words are worked out it says so.
class _VoiceBar extends StatelessWidget {
  const _VoiceBar({
    super.key,
    required this.onCancel,
    required this.onDone,
    required this.onSend,
  });

  final VoidCallback onCancel;

  /// Stop recording and put the words in the box to edit.
  final VoidCallback onDone;

  /// Stop recording and send the words straight away.
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final bool transcribing = app.voice.state == VoiceState.transcribing;
    return SizedBox(
      height: _buttonSize,
      child: Row(
        children: <Widget>[
          GlassIconButton(
            icon: AppIcons.close,
            tooltip: 'Cancel recording',
            size: _buttonSize,
            onPressed: transcribing ? null : onCancel,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: transcribing
                ? ShimmerText(const <String>[
                    'Transcribing…',
                    'Writing down what you said…',
                  ], style: context.text.bodyLarge)
                : VoiceWave(voice: app.voice),
          ),
          const SizedBox(width: 6),
          const SizedBox(width: 4),
          _PlainIconButton(
            icon: AppIcons.stop,
            tooltip: 'Stop and edit',
            color: p.text,
            iconSize: 15,
            onPressed: transcribing ? null : onDone,
          ),
          const SizedBox(width: 4),
          GlassIconButton(
            icon: AppIcons.send,
            tooltip: 'Send',
            size: _buttonSize,
            tint: p.accent,
            onPressed: transcribing ? null : onSend,
          ),
        ],
      ),
    );
  }
}

/// A bare icon button, quieter than the glass ones beside it.
class _PlainIconButton extends StatelessWidget {
  const _PlainIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.iconSize = 21,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;
  final double iconSize;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox.square(
          dimension: _buttonSize,
          child: Icon(
            icon,
            size: iconSize,
            color: onPressed == null ? color.withValues(alpha: 0.35) : color,
          ),
        ),
      ),
    ),
  );
}

/// While recording: the logo's wave across the composer, swelling with
/// the voice. Loudness is eased frame by frame, so it moves smoothly.
class VoiceWave extends StatefulWidget {
  const VoiceWave({super.key, required this.voice});

  final VoiceInput voice;

  @override
  State<VoiceWave> createState() => _VoiceWaveState();
}

class _VoiceWaveState extends State<VoiceWave>
    with SingleTickerProviderStateMixin {
  // Started in initState: a lazy `late final` ticker is only created when
  // first read, which here was dispose(), so the wave never moved.
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  double _t = 0;
  double _level = 0;

  void _tick(Duration now) {
    final double dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    final List<double> l = widget.voice.levels;
    // The loudest of the last few bars, so speech holds the wave up
    // between syllables.
    double target = 0;
    for (int k = math.max(0, l.length - 3); k < l.length; k++) {
      target = math.max(target, l[k]);
    }
    // Rises quickly, falls slowly.
    final double rate = target > _level ? 8.0 : 2.5;
    _level += (target - _level) * math.min(1, rate * dt);
    // Flows faster while speaking.
    _t += dt * (1.6 + 2.4 * _level);
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.fromHeight(36),
      painter: VoiceRibbonPainter(t: _t, level: _level),
    ),
  );
}
