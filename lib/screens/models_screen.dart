import 'dart:async';

import 'package:llamadart/llamadart.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/icons.dart';

import '../app_scope.dart';
import '../services/catalog.dart';
import '../ui/model_card.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'onboarding_screen.dart';

/// Download, switch and delete models.
class ModelsScreen extends StatelessWidget {
  const ModelsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final ModelInfo recommended = recommendedModel(app.deviceRamGb);
    final double? ram = app.deviceRamGb;
    return GlassPage(
      title: 'Models',
      body: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[app.models, app.settings]),
        builder: (BuildContext context, _) {
          final TextTheme t = context.text;
          final Palette p = context.palette;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              20,
              GlassPage.topInset(context),
              20,
              32,
            ),
            children: <Widget>[
              const LargeTitle('Models'),
              Text(
                'Bigger models give better answers but reply more slowly and '
                'use more storage.'
                '${ram == null ? '' : ' Your phone has ${marketedRamGb(ram)} GB of memory.'}',
                style: t.bodyMedium?.copyWith(color: p.muted),
              ),
              if (app.settings.autoModel &&
                  app.models.installedModels.length > 1) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(AppIcons.sparkle, size: 16, color: p.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Auto is on: Echo picks one of your models for each '
                        'message. Tap "Use this model" to choose one yourself.',
                        style: t.bodySmall?.copyWith(color: p.muted),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              for (final ModelInfo m in modelCatalog)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _ManagedModel(
                    model: m,
                    recommended: m.id == recommended.id,
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Icon(AppIcons.lock, size: 14, color: p.faint),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Models are downloaded once from Hugging Face, then run '
                      'entirely on your phone.',
                      style: t.bodySmall?.copyWith(color: p.faint),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ManagedModel extends StatelessWidget {
  const _ManagedModel({required this.model, required this.recommended});

  final ModelInfo model;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final Palette p = context.palette;
    final bool installed = app.models.isInstalled(model.id);
    final int installedCount = app.models.installedModels.length;
    // With Auto on, Echo picks the model for each message, so no single
    // model is shown as the one in use.
    final bool auto = app.settings.autoModel && installedCount > 1;
    final bool active = !auto && app.settings.activeModelId == model.id;
    final bool downloading = app.models.downloadingId == model.id;
    final bool failed = app.models.failedId == model.id;
    final double? ram = app.deviceRamGb;

    final Widget footer;
    if (downloading) {
      footer = _InlineProgress(model: model);
    } else if (!installed) {
      footer = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (failed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                app.models.waitingForNetwork
                    ? 'Waiting for internet. ${app.models.failureMessage}'
                    : app.models.failureMessage ?? 'Download failed.',
                style: context.text.bodySmall?.copyWith(color: p.danger),
              ),
            ),
          GhostButton(
            label: failed ? 'Try again' : 'Download · ${model.sizeLabel}',
            icon: failed ? AppIcons.retry : AppIcons.download,
            onPressed: app.models.downloadingId == null
                ? () => _download(context)
                : null,
          ),
        ],
      );
    } else {
      footer = Row(
        children: <Widget>[
          if (active)
            Row(
              children: <Widget>[
                Icon(AppIcons.checkCircle, size: 18, color: p.success),
                const SizedBox(width: 8),
                Text(
                  'Answering your chats',
                  style: context.text.labelLarge?.copyWith(color: p.muted),
                ),
              ],
            ),
          if (!active)
            GhostButton(
              label: 'Use this model',
              icon: AppIcons.bolt,
              onPressed: app.chat.isGenerating ? null : () => _use(context),
            ),
          const Spacer(),
          // Echo needs one model to answer with, so the last one stays.
          if (installedCount > 1)
            IconButton(
              tooltip: 'Delete',
              onPressed: () => _delete(context),
              icon: Icon(AppIcons.trash, color: p.muted),
            ),
        ],
      );
    }

    return ModelCard(
      model: model,
      selected: active,
      active: active,
      recommended: recommended,
      installed: installed,
      onTap: null,
      trailing: const SizedBox.shrink(),
      // A model this phone can't run is greyed out, unless it was already
      // downloaded (then it can still be used or deleted).
      enabled: installed || canRun(model, ram),
      warning: canRun(model, ram) ? null : needsMemory(model, ram!),
      footer: footer,
    );
  }

  Future<void> _download(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    final bool ok = await app.models.download(model);
    if (ok && app.settings.activeModelId == null && context.mounted) {
      _use(context);
    }
  }

  void _use(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final String? path = app.models.pathFor(model.id);
    if (path == null || app.chat.isGenerating) return;
    // Choosing a model by hand turns Auto off.
    app.settings.autoModel = false;
    app.settings.activeModelId = model.id;
    unawaited(app.assistant.load(path));
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Switched to ${model.name}')));
  }

  Future<void> _delete(BuildContext context) async {
    final AppScope app = AppScope.of(context);
    final bool ok = await confirm(
      context,
      title: 'Delete ${model.name}?',
      message:
          'This frees ${model.sizeLabel}. Your chats are kept, and you can '
          'download it again any time.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    final bool wasActive = app.settings.activeModelId == model.id;
    if (wasActive) {
      if (app.chat.isGenerating) app.chat.stop();
      await app.assistant.unload();
    }
    await app.models.delete(model);
    if (!wasActive) return;
    // Fall back to another downloaded model, or start over.
    final List<ModelInfo> left = app.models.installedModels;
    if (left.isNotEmpty) {
      app.settings.activeModelId = left.first.id;
      unawaited(app.assistant.load(app.models.pathFor(left.first.id)!));
    } else {
      app.settings.activeModelId = null;
      if (context.mounted) {
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) =>
                const OnboardingScreen(initialStep: OnboardingStep.choose),
          ),
          (_) => false,
        );
      }
    }
  }
}

class _InlineProgress extends StatelessWidget {
  const _InlineProgress({required this.model});

  final ModelInfo model;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    final ModelDownloadTaskSnapshot s = app.models.snapshot;
    final ModelDownloadProgress? pr = s.progress;
    final Duration? left = app.models.timeLeft;
    final String detail = switch (s.stage) {
      _ when app.models.offline => 'Waiting for internet…',
      ModelDownloadTaskStage.downloading when pr != null =>
        '${formatBytes(pr.receivedBytes)}'
            '${pr.totalBytes == null ? '' : ' of ${formatBytes(pr.totalBytes!)}'}'
            '${left == null ? '' : '  ·  ${formatDuration(left)} left'}',
      ModelDownloadTaskStage.verifying => 'Almost done…',
      _ => 'Connecting…',
    };
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: s.fraction, minHeight: 6),
              ),
              const SizedBox(height: 8),
              Text(detail, style: context.text.labelMedium),
            ],
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: app.models.cancelDownload,
          child: Text('Cancel', style: TextStyle(color: context.palette.muted)),
        ),
      ],
    );
  }
}
