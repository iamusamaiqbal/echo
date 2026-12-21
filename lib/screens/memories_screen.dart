import 'package:material_ui/material_ui.dart';

import '../ui/icons.dart';

import '../app_scope.dart';
import '../services/memory_store.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Everything Echo remembers about the user: read, edit, add, forget.
class MemoriesScreen extends StatelessWidget {
  const MemoriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final MemoryStore memory = AppScope.of(context).memory;
    final Palette p = context.palette;
    final TextTheme t = context.text;
    return GlassPage(
      title: 'Memories',
      actions: <Widget>[
        GlassIconButton(
          tooltip: 'Add a memory',
          icon: AppIcons.plus,
          onPressed: () => _edit(context, null),
        ),
      ],
      body: ListenableBuilder(
        listenable: memory,
        builder: (BuildContext context, _) {
          final List<Memory> all = memory.all;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              20,
              GlassPage.topInset(context),
              20,
              40,
            ),
            children: <Widget>[
              const LargeTitle('Memories'),
              Text(
                'Echo picks up important things you mention, like your '
                'name, work, plans and preferences, and uses them in every '
                'chat. You can also say "remember that…" or "forget…".',
                style: t.bodyMedium?.copyWith(color: p.muted),
              ),
              const SizedBox(height: 20),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 48),
                  child: Column(
                    children: <Widget>[
                      const GlowOrb(size: 96),
                      const SizedBox(height: 16),
                      Text('Nothing remembered yet', style: t.titleMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Tell Echo about yourself and it will remember.',
                        textAlign: TextAlign.center,
                        style: t.bodySmall,
                      ),
                    ],
                  ),
                )
              else ...<Widget>[
                for (final Memory m in all)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _MemoryTile(memory: m),
                  ),
                const SizedBox(height: 12),
                Center(
                  child: TextButton.icon(
                    onPressed: () => eraseMemories(context),
                    icon: Icon(AppIcons.trash, color: p.danger),
                    label: Text(
                      'Erase all memories',
                      style: TextStyle(color: p.danger),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _MemoryTile extends StatelessWidget {
  const _MemoryTile({required this.memory});

  final Memory memory;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Material(
      color: p.surface,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(22)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _edit(context, memory),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
          child: Row(
            children: <Widget>[
              Icon(AppIcons.sparkle, size: 18, color: p.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(memory.text, style: context.text.bodyMedium),
                ),
              ),
              IconButton(
                tooltip: 'Forget',
                icon: Icon(AppIcons.removeFill, color: p.faint, size: 20),
                onPressed: () => AppScope.of(context).memory.remove(memory),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _edit(BuildContext context, Memory? m) async {
  final MemoryStore store = AppScope.of(context).memory;
  final TextEditingController c = TextEditingController(text: m?.text ?? '');
  final String? text = await showDialog<String>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text(m == null ? 'Add a memory' : 'Edit memory'),
      content: TextField(
        controller: c,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        decoration: fieldDecoration(ctx, 'e.g. User is vegetarian.'),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, c.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  c.dispose();
  if (text == null) return;
  if (m == null) {
    await store.add(text);
  } else {
    await store.update(m, text);
  }
}

/// Asks, then erases everything Echo remembers.
Future<void> eraseMemories(BuildContext context) async {
  final MemoryStore store = AppScope.of(context).memory;
  if (store.isEmpty) return;
  final bool ok = await confirm(
    context,
    title: 'Erase all memories?',
    message:
        'Echo will forget everything it has learned about you. Your chats '
        'stay.',
    action: 'Erase',
    destructive: true,
  );
  if (ok) await store.clear();
}
