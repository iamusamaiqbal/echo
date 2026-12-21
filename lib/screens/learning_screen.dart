import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../services/agent.dart';
import '../services/learning.dart';
import '../ui/icons.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Everything Echo has learned from how it's used: what it is, why, and a
/// way to delete each note. It all stays on the phone.
class LearningScreen extends StatefulWidget {
  const LearningScreen({super.key});

  @override
  State<LearningScreen> createState() => _LearningScreenState();
}

class _LearningScreenState extends State<LearningScreen> {
  bool _reviewing = false;

  Future<void> _review() async {
    final AppScope app = AppScope.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    setState(() => _reviewing = true);
    final String? summary = await app.chat.reviewNow();
    if (!mounted) return;
    setState(() => _reviewing = false);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          summary ??
              (app.assistant.isReady
                  ? 'Echo is busy. Try again in a moment.'
                  : 'Load a model first.'),
        ),
      ),
    );
  }

  Future<void> _erase() async {
    final LearningStore store = AppScope.of(context).learning;
    if (store.isEmpty) return;
    final bool ok = await confirm(
      context,
      title: 'Erase everything learned?',
      message:
          'Echo will forget how you like replies and which model suits '
          'which question. Your chats and memories stay.',
      action: 'Erase',
      destructive: true,
    );
    if (ok) await store.clear();
  }

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final TextTheme t = context.text;
    return GlassPage(
      title: 'Learned',
      body: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[app.learning, app.settings]),
        builder: (BuildContext context, _) {
          final LearningStore l = app.learning;
          final bool on = app.settings.learningEnabled;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              20,
              GlassPage.topInset(context),
              20,
              40,
            ),
            children: <Widget>[
              const LargeTitle('What Echo has learned'),
              Text(
                'Echo learns from how you use it: what you ask it to change, '
                'what you retry, and how you rate replies. It keeps short notes '
                'that shape every reply. Nothing leaves your phone.',
                style: t.bodyMedium?.copyWith(color: p.muted),
              ),
              const SizedBox(height: 16),
              _Card(
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text('Learn from my chats', style: t.bodyLarge),
                    ),
                    CupertinoSwitch(
                      value: on,
                      onChanged: (bool v) => app.settings.learningEnabled = v,
                    ),
                  ],
                ),
              ),
              if (l.lessons.isNotEmpty) ...<Widget>[
                const SectionLabel('How you like replies'),
                for (final Lesson x in l.lessons)
                  _Note(
                    icon: AppIcons.sparkle,
                    text: x.text,
                    because: x.because,
                    onDelete: () => l.removeLesson(x),
                  ),
              ],
              if (l.modelChoices.isNotEmpty) ...<Widget>[
                const SectionLabel('Questions that need a stronger model'),
                for (final ModelChoice x in l.modelChoices)
                  _Note(
                    icon: AppIcons.bolt,
                    text: '“${x.example}”',
                    because:
                        '${x.because}. Similar questions now go to '
                        '${x.effort == Effort.heavy ? 'your strongest model' : 'Balanced or better'}.',
                    onDelete: () => l.removeModelChoice(x),
                  ),
              ],
              if (l.likedAnswers.isNotEmpty) ...<Widget>[
                const SectionLabel('Replies you liked'),
                for (final LikedAnswer x in l.likedAnswers)
                  _Note(
                    icon: AppIcons.thumbsUp,
                    text: '“${x.question}”',
                    because: x.uses == 0
                        ? 'Used as an example for similar questions'
                        : 'Used as an example ${x.uses} '
                              '${x.uses == 1 ? 'time' : 'times'}',
                    onDelete: () => l.removeLikedAnswer(x),
                  ),
              ],
              if (l.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Column(
                    children: <Widget>[
                      const GlowOrb(size: 96),
                      const SizedBox(height: 16),
                      Text('Nothing learned yet', style: t.titleMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Try "keep replies short" or rate a reply.',
                        textAlign: TextAlign.center,
                        style: t.bodySmall,
                      ),
                    ],
                  ),
                ),
              const SectionLabel('Daily review'),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Once a day, while your phone charges and Echo is open, '
                      'it tidies its memory: merges repeats, removes what a '
                      'newer memory replaced, and drops stale notes.',
                      style: t.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l.lastReview == null
                          ? 'Not reviewed yet'
                          : 'Last review ${_ago(l.lastReview!)}: '
                                '${l.lastReviewSummary}',
                      style: t.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: on && !_reviewing ? _review : null,
                      child: Text(_reviewing ? 'Reviewing…' : 'Review now'),
                    ),
                  ],
                ),
              ),
              if (!l.isEmpty) ...<Widget>[
                const SizedBox(height: 20),
                Center(
                  child: TextButton.icon(
                    onPressed: _erase,
                    icon: Icon(AppIcons.trash, color: p.danger),
                    label: Text(
                      'Erase everything learned',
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

String _ago(DateTime t) {
  final Duration d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
    decoration: ShapeDecoration(
      color: context.palette.surface,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(22)),
    ),
    child: child,
  );
}

class _Note extends StatelessWidget {
  const _Note({
    required this.icon,
    required this.text,
    required this.because,
    required this.onDelete,
  });

  final IconData icon;
  final String text;
  final String because;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        decoration: ShapeDecoration(
          color: p.surface,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(22),
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: p.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(text, style: context.text.bodyMedium),
                    if (because.isNotEmpty)
                      Text(because, style: context.text.bodySmall),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Forget',
              icon: Icon(AppIcons.removeFill, color: p.faint, size: 20),
              onPressed: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}
