import 'package:material_ui/material_ui.dart';

import '../ui/icons.dart';

import '../app_scope.dart';
import '../services/catalog.dart';
import '../services/chat_store.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'models_screen.dart';
import 'settings_screen.dart';

/// The heading a chat last updated at [t] goes under, relative to [now].
String dayGroup(DateTime t, DateTime now) {
  final DateTime today = DateTime(now.year, now.month, now.day);
  final DateTime day = DateTime(t.year, t.month, t.day);
  final int days = today.difference(day).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return 'Previous 7 days';
  if (days < 30) return 'Previous 30 days';
  return 'Older';
}

class ChatDrawer extends StatelessWidget {
  const ChatDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final TextTheme t = context.text;
    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      width: 320,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
          child: Glass(
            radius: 34,
            thick: true,
            blur: 30,
            child: ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                app.store,
                app.chat,
                app.settings,
              ]),
              builder: (BuildContext context, _) {
                final List<Widget> rows = <Widget>[];
                String? group;
                final DateTime now = DateTime.now();
                for (final Conversation c in app.store.conversations) {
                  final String g = dayGroup(c.updatedAt, now);
                  if (g != group) {
                    rows.add(
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 18, 14, 6),
                        child: Text(
                          g,
                          style: t.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    );
                    group = g;
                  }
                  rows.add(
                    // Swipe left to delete, as in Messages and Mail.
                    Dismissible(
                      key: ValueKey<String>(c.id),
                      direction: app.chat.isGenerating
                          ? DismissDirection.none
                          : DismissDirection.endToStart,
                      confirmDismiss: (_) => confirm(
                        context,
                        title: 'Delete this chat?',
                        message: 'This can\'t be undone.',
                        action: 'Delete',
                        destructive: true,
                      ),
                      onDismissed: (_) {
                        if (identical(app.chat.current, c)) app.chat.newChat();
                        app.store.delete(c);
                      },
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        decoration: ShapeDecoration(
                          color: p.danger,
                          shape: RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: const Icon(
                          AppIcons.trashFill,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      child: _ChatRow(conversation: c),
                    ),
                  );
                }
                final ModelInfo? model = modelById(app.settings.activeModelId);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                      child: Row(
                        children: <Widget>[
                          const AppMark(size: 30),
                          const SizedBox(width: 12),
                          Text('Echo', style: t.titleLarge),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: SurfaceCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        onTap: app.chat.isGenerating
                            ? null
                            : () {
                                app.chat.newChat();
                                Navigator.pop(context);
                              },
                        child: Row(
                          children: <Widget>[
                            Icon(AppIcons.compose, size: 20, color: p.accent),
                            const SizedBox(width: 10),
                            Text('New chat', style: t.titleSmall),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: rows.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      AppIcons.chats,
                                      size: 36,
                                      color: p.faint,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Your chats will appear here',
                                      style: t.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              children: rows,
                            ),
                    ),
                    Divider(color: p.border, indent: 20, endIndent: 20),
                    _FooterRow(
                      icon: AppIcons.chip,
                      title: 'Models',
                      subtitle: model == null ? null : '${model.name} in use',
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ModelsScreen(),
                          ),
                        );
                      },
                    ),
                    _FooterRow(
                      icon: AppIcons.gear,
                      title: 'Settings',
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsScreen(),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({required this.conversation});

  final Conversation conversation;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final bool selected = identical(conversation, app.chat.current);
    final bool busy = app.chat.isGenerating;
    return Material(
      color: selected ? p.text.withValues(alpha: 0.08) : Colors.transparent,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy
            ? null
            : () {
                app.chat.open(conversation);
                Navigator.pop(context);
              },
        onLongPress: busy ? null : () => _actions(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Text(
            conversation.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodyMedium?.copyWith(
              color: selected ? p.text : p.text.withValues(alpha: 0.85),
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _actions(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final String? action = await showGlassSheet<String>(
      context,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  conversation.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ctx.text.titleMedium,
                ),
              ),
              ListTile(
                leading: const Icon(AppIcons.pencil),
                title: const Text('Rename'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: Icon(AppIcons.trash, color: p.danger),
                title: Text('Delete', style: TextStyle(color: p.danger)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'delete') {
      final bool ok = await confirm(
        context,
        title: 'Delete this chat?',
        message: 'This can\'t be undone.',
        action: 'Delete',
        destructive: true,
      );
      if (!ok) return;
      if (identical(app.chat.current, conversation)) app.chat.newChat();
      await app.store.delete(conversation);
      return;
    }
    if (!context.mounted) return;
    final TextEditingController name = TextEditingController(
      text: conversation.title,
    );
    final String? title = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Rename chat'),
        content: TextField(
          controller: name,
          autofocus: true,
          style: ctx.text.bodyLarge,
          decoration: InputDecoration(
            filled: true,
            fillColor: p.raised,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (String v) => Navigator.pop(ctx, v),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: p.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, name.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    name.dispose();
    if (title != null) await app.store.rename(conversation, title);
  }
}

class _FooterRow extends StatelessWidget {
  const _FooterRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        child: Row(
          children: <Widget>[
            Icon(icon, color: p.muted, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: context.text.titleSmall),
                  if (subtitle != null)
                    Text(subtitle!, style: context.text.bodySmall),
                ],
              ),
            ),
            Icon(AppIcons.chevronRight, color: p.faint, size: 14),
          ],
        ),
      ),
    );
  }
}
