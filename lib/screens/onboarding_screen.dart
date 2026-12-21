import 'dart:async';

import 'package:llamadart/llamadart.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/icons.dart';

import '../app_scope.dart';
import '../services/catalog.dart';
import '../ui/model_card.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'chat_screen.dart';

enum OnboardingStep { welcome, choose, download }

/// First run: welcome → choose a model → download it → chat.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    this.initialStep = OnboardingStep.welcome,
  });

  final OnboardingStep initialStep;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late OnboardingStep _step = widget.initialStep;
  ModelInfo? _choice;

  ModelInfo _chosen(AppScope app) =>
      _choice ?? recommendedModel(app.deviceRamGb);

  Future<void> _startDownload() async {
    final AppScope app = AppScope.of(context);
    final ModelInfo model = _chosen(app);
    if (app.models.isInstalled(model.id)) return _finish(model);
    setState(() => _step = OnboardingStep.download);
    bool ok = await app.models.download(model);
    // No internet: Echo waits for it and continues by itself.
    if (!ok && app.models.waitingForNetwork) {
      ok = await app.models.settled(model);
    }
    if (!mounted) return;
    if (ok) {
      await _finish(model);
    } else if (app.models.failedId == null) {
      // Cancelled: back to the choice.
      setState(() => _step = OnboardingStep.choose);
    }
  }

  bool _finishing = false;

  Future<void> _finish(ModelInfo model) async {
    if (_finishing) return;
    _finishing = true;
    final AppScope app = AppScope.of(context);
    app.settings.activeModelId = model.id;
    unawaited(app.assistant.load(app.models.pathFor(model.id)!));
    await Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (_, _, _) => const ChatScreen(),
        transitionsBuilder: (_, Animation<double> a, _, Widget child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Ambient(
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            switchInCurve: Curves.easeOutCubic,
            transitionBuilder: (Widget child, Animation<double> a) =>
                FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.06, 0),
                      end: Offset.zero,
                    ).animate(a),
                    child: child,
                  ),
                ),
            child: switch (_step) {
              OnboardingStep.welcome => _Welcome(
                key: const ValueKey<String>('welcome'),
                onNext: () => setState(() => _step = OnboardingStep.choose),
              ),
              OnboardingStep.choose => _Choose(
                key: const ValueKey<String>('choose'),
                chosen: _chosen(AppScope.of(context)),
                onChoose: (ModelInfo m) => setState(() => _choice = m),
                onBack: () => setState(() => _step = OnboardingStep.welcome),
                onNext: _startDownload,
              ),
              OnboardingStep.download => _Downloading(
                key: const ValueKey<String>('download'),
                model:
                    modelById(AppScope.of(context).models.downloadingId) ??
                    _chosen(AppScope.of(context)),
                onRetry: _startDownload,
                onBack: () => setState(() => _step = OnboardingStep.choose),
              ),
            },
          ),
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({super.key, required this.onNext});

  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final TextTheme t = context.text;
    final Palette p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Spacer(flex: 2),
          const Center(child: GlowOrb(size: 200)),
          const Spacer(),
          Text('Your AI.\nOn your phone.', style: t.displaySmall),
          const SizedBox(height: 14),
          Text(
            'A smart assistant that runs entirely on this device. '
            'Ask anything, write anything, with no account and no cloud.',
            style: t.bodyLarge?.copyWith(color: p.muted),
          ),
          const SizedBox(height: 28),
          const _Feature(
            icon: AppIcons.lock,
            title: 'Private by design',
            text: 'Your chats never leave your phone.',
          ),
          const _Feature(
            icon: AppIcons.airplane,
            title: 'Works offline',
            text: 'Even in airplane mode, once set up.',
          ),
          const _Feature(
            icon: AppIcons.infinity,
            title: 'Free & unlimited',
            text: 'No subscription, no message limits.',
          ),
          const Spacer(flex: 2),
          GradientButton(
            label: 'Get started',
            icon: AppIcons.arrowRight,
            onPressed: onNext,
          ),
        ],
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: <Widget>[
          Glass(
            child: SizedBox.square(
              dimension: 44,
              child: Icon(icon, size: 22, color: p.accent),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: context.text.titleSmall),
                Text(text, style: context.text.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Choose extends StatelessWidget {
  const _Choose({
    super.key,
    required this.chosen,
    required this.onChoose,
    required this.onBack,
    required this.onNext,
  });

  final ModelInfo chosen;
  final ValueChanged<ModelInfo> onChoose;
  final VoidCallback onBack;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final TextTheme t = context.text;
    final Palette p = context.palette;
    final ModelInfo recommended = recommendedModel(app.deviceRamGb);
    final double? ram = app.deviceRamGb;
    return Column(
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 0, 8),
            child: GlassIconButton(
              icon: AppIcons.back,
              tooltip: 'Back',
              onPressed: onBack,
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            children: <Widget>[
              Text('Choose your AI', style: t.headlineMedium),
              const SizedBox(height: 8),
              Text(
                ram == null
                    ? 'Bigger models are smarter but slower. You can switch '
                          'any time.'
                    : 'Your phone has ${marketedRamGb(ram)} GB of memory. We picked '
                          'the best fit; you can switch any time.',
                style: t.bodyMedium?.copyWith(color: p.muted),
              ),
              const SizedBox(height: 22),
              for (final ModelInfo m in modelCatalog)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ModelCard(
                    model: m,
                    selected: m.id == chosen.id,
                    recommended: m.id == recommended.id,
                    installed: app.models.isInstalled(m.id),
                    enabled: canRun(m, ram),
                    warning: canRun(m, ram) ? null : needsMemory(m, ram!),
                    onTap: () => onChoose(m),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            children: <Widget>[
              GradientButton(
                label: app.models.isInstalled(chosen.id)
                    ? 'Start chatting'
                    : 'Download ${chosen.name} · ${chosen.sizeLabel}',
                icon: app.models.isInstalled(chosen.id)
                    ? AppIcons.arrowRight
                    : AppIcons.download,
                onPressed: onNext,
              ),
              const SizedBox(height: 10),
              Text(
                'One-time download. Wi-Fi recommended.',
                style: t.labelMedium,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Downloading extends StatelessWidget {
  const _Downloading({
    super.key,
    required this.model,
    required this.onRetry,
    required this.onBack,
  });

  final ModelInfo model;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.models,
      builder: (BuildContext context, _) {
        final TextTheme t = context.text;
        final Palette p = context.palette;
        final ModelDownloadTaskSnapshot s = app.models.snapshot;
        final bool failed = app.models.failedId == model.id;
        final ModelDownloadProgress? progress = s.progress;
        final double? fraction = s.fraction;
        final Duration? left = app.models.timeLeft;
        final double? speed = app.models.bytesPerSecond;

        final String status = failed
            ? (app.models.waitingForNetwork
                  ? 'Waiting for internet…'
                  : 'Download failed')
            : app.models.offline
            ? 'Waiting for internet…'
            : switch (s.stage) {
                ModelDownloadTaskStage.verifying => 'Almost done…',
                ModelDownloadTaskStage.ready => 'Ready!',
                ModelDownloadTaskStage.downloading =>
                  'Downloading ${model.name}',
                _ => 'Connecting…',
              };

        return Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: Column(
            children: <Widget>[
              const Spacer(),
              GradientRing(
                value: failed ? 0 : fraction,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (failed)
                      Icon(AppIcons.offline, size: 40, color: p.danger)
                    else
                      Text(
                        fraction == null ? '…' : '${(fraction * 100).floor()}%',
                        style: t.displaySmall,
                      ),
                    if (!failed && progress?.totalBytes != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${formatBytes(progress!.receivedBytes)} of '
                          '${formatBytes(progress.totalBytes!)}',
                          style: t.labelMedium,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 36),
              Text(status, style: t.headlineSmall),
              const SizedBox(height: 8),
              Text(
                failed
                    ? app.models.failureMessage!
                    : app.models.offline
                    ? 'No internet right now. The download continues by '
                          'itself when you are back online, even with Echo '
                          'closed.'
                    : left != null && speed != null
                    ? '${formatBytes(speed.round())}/s  ·  about '
                          '${formatDuration(left)} left'
                          '${app.models.continuesInBackground ? '\nYou can close Echo; it keeps downloading.' : ''}'
                    : app.models.continuesInBackground
                    ? 'You can close Echo. The download continues in the '
                          'background.'
                    : 'Keep the app open until it finishes.',
                textAlign: TextAlign.center,
                style: t.bodyMedium?.copyWith(color: p.muted),
              ),
              const Spacer(),
              SurfaceCard(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: <Widget>[
                    GradientMask(child: const Icon(AppIcons.lightbulb)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'This happens once. After that, Echo works '
                        'without internet.',
                        style: t.bodySmall?.copyWith(color: p.text),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (failed) ...<Widget>[
                GradientButton(
                  label: 'Try again',
                  icon: AppIcons.retry,
                  onPressed: onRetry,
                ),
                TextButton(
                  onPressed: onBack,
                  child: const Text('Choose another'),
                ),
              ] else
                TextButton(
                  onPressed: app.models.cancelDownload,
                  child: Text('Cancel', style: TextStyle(color: p.muted)),
                ),
            ],
          ),
        );
      },
    );
  }
}
