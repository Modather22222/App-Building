import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/tokens.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/friendly_copy.dart';
import '../../core/utils/links.dart';
import '../../data/models.dart';
import '../../data/supabase_config.dart';
import 'projects_providers.dart';

part 'status_hero_part.dart';
part 'shimmer_part.dart';

/// A calm, human status screen for one app being made.
///
/// Design: Crafted Utility · Stack & Card · Material 3 Expressive. Tokens come
/// from [AppTokens] (Field palette fork). One signature move: the determinate
/// progress ring eases forward as the app moves along, paired with a gentle
/// haptic on the primary action. No CI-style timeline, no run metadata, no
/// tool names — people see the state of THEIR app and what to do next.
class ProjectDetailScreen extends ConsumerWidget {
  const ProjectDetailScreen({super.key, required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep-alive family: pushing this route right after a build starts never
    // looks up against a stale list.
    final project = ref.watch(projectByIdProvider(projectId));
    if (project == null) return const _GettingReadyScreen();

    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(project.name)),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppTokens.gutter,
                  AppTokens.gapMd,
                  AppTokens.gutter,
                  AppTokens.sectionGap,
                ),
                children: [
                  _StatusHero(project: project),
                  const SizedBox(height: AppTokens.sectionGap),
                  if (project.failed)
                    _FallbackCard(message: friendlyError(project.error))
                  else if (project.stage == BuildStage.ready)
                    _ReadyCard(project: project)
                  else
                    const _AwayCard(),
                ],
              ),
            ),
            _ActionBar(project: project, colors: colors, ref: ref),
          ],
        ),
      ),
    );
  }
}

// --- Supporting cards -------------------------------------------------------

class _AwayCard extends StatelessWidget {
  const _AwayCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _InfoCard(
      icon: Icons.rocket_launch_outlined,
      tint: colors.primary,
      title: 'You can step away',
      body: 'We’ll keep working on your app. Find it in Apps whenever you '
          'want to check in.',
    );
  }
}

class _FallbackCard extends StatelessWidget {
  const _FallbackCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _InfoCard(
      icon: Icons.info_outline_rounded,
      tint: colors.primary,
      title: 'What happened',
      body: message,
      selectable: true,
    );
  }
}

class _ReadyCard extends StatelessWidget {
  const _ReadyCard({required this.project});

  final AppProject project;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final rows = <(String, String)>[
      ('Added', shortDate(project.createdAt)),
      ('Your app', 'Ready to install'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.gapLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_rounded,
                    color: AppTokens.stageColor(context, BuildStage.ready)),
                const SizedBox(width: AppTokens.gapSm),
                Text('All set', style: text.titleMedium),
              ],
            ),
            const SizedBox(height: AppTokens.gapMd),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 90,
                      child: Text(
                        row.$1,
                        style: text.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        row.$2,
                        textAlign: TextAlign.end,
                        style: text.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.tint,
    required this.title,
    required this.body,
    this.selectable = false,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String body;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.gapLg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: tint, size: 22),
            const SizedBox(width: AppTokens.gapMd),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall),
                  const SizedBox(height: 6),
                  if (selectable)
                    SelectableText(
                      body,
                      style: text.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    Text(
                      body,
                      style: text.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --- Thumb-zone action bar ---------------------------------------------------

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.project,
    required this.colors,
    required this.ref,
  });

  final AppProject project;
  final ColorScheme colors;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final ready = project.stage == BuildStage.ready && !project.failed;
    final hasLink = project.apkUrl != null;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutter,
        AppTokens.gapMd,
        AppTokens.gutter,
        AppTokens.gapMd,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: project.refused
                  ? FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.lock_outline_rounded),
                      label: const Text('Limit reached'),
                    )
                  : project.failed
                  ? FilledButton.icon(
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        ref.read(projectsProvider.notifier).retry(project.id);
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Try again'),
                    )
                  : ready
                  ? FilledButton.icon(
                      onPressed: hasLink
                          ? () => _getApp(context, project)
                          : null,
                      icon: const Icon(Icons.download_rounded),
                      label: Text(hasLink ? 'Get your app' : 'Almost ready'),
                    )
                  : OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        context.go('/apps');
                      },
                      icon: const Icon(Icons.apps_outlined),
                      label: const Text('All your apps'),
                    ),
            ),
            if (ready)
              TextButton.icon(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  final chat = project.chatId;
                  if (chat != null && chat.isNotEmpty) {
                    context.push('/chat/$chat?source=${project.id}');
                  } else {
                    context.go('/chats');
                  }
                },
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: const Text('Change this app'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
 }
}

// --- Install action ---------------------------------------------------------

Future<void> _getApp(BuildContext context, AppProject project) async {
  HapticFeedback.mediumImpact();
  final messenger = ScaffoldMessenger.of(context);
  final link = project.apkUrl;
  if (link == null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Your app is almost ready. Try again in a moment.'),
      ),
    );
    return;
  }
  // The link comes from a server row and is handed to the OS: only trusted
  // hosts are allowed, even though the user never sees the address.
  if (!isTrustedDownloadUrl(link)) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('This link is no longer valid. Try again in a moment.'),
      ),
    );
    return;
  }
  try {
    final launched = await launchUrl(
      Uri.parse(link),
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open your app. Try again.')),
      );
      return;
    }
    if (SupabaseConfig.enabled) {
      try {
        await SupabaseConfig.client
            .from('funnel_events')
            .insert({'kind': 'download', 'project_id': project.id});
      } catch (_) {
        // Silent degrade: telemetry never disturbs the action.
      }
    }
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not open your app. Try again.')),
    );
  }
}
