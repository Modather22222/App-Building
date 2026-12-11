import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/tokens.dart';
import '../../core/theme/ui.dart';
import '../../core/utils/formatters.dart';
import '../../data/models.dart';
import 'chats_providers.dart';

class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(chatsProvider);
    final chats = page.items;
    final showMoreCell = page.hasMore || page.loadingMore;

    return Scaffold(
      appBar: AppBar(title: const Text('Chats')),
      floatingActionButton: chats.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openNewChat(context, ref),
              icon: const Icon(Icons.add_comment_outlined),
              label: const Text('New chat'),
            ),
      body: chats.isEmpty
          ? AppStateView(
              icon: Icons.chat_bubble_outline_rounded,
              title: 'Start a conversation',
              body: 'Tell us what you have in mind. We will shape it with '
                  'you and make the app.',
              actionLabel: 'New chat',
              onAction: () => _openNewChat(context, ref),
              ghost: const _ChatGhost(),
            )
          : Builder(
              builder: (context) {
                final safeBottom = MediaQuery.paddingOf(context).bottom;
                return ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                    AppTokens.gutter,
                    8,
                    AppTokens.gutter,
                    110 + safeBottom,
                  ),
                  itemCount: chats.length + (showMoreCell ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    // Phase 8 — tail cell chains the next page (keyed by the
                    // loaded count, so every landed page re-arms it).
                    if (index == chats.length) {
                      return _LoadMoreCell(
                        key: ValueKey('chat-more-${chats.length}'),
                        loading: page.loadingMore,
                        onLoad: () =>
                            ref.read(chatsProvider.notifier).loadMore(),
                      );
                    }
                    final thread = chats[index];
                    return _ChatRow(
                      key: ValueKey('chat-${thread.id}'),
                      thread: thread,
                    );
                  },
                );
              },
            ),
    );
  }

  void _openNewChat(BuildContext context, WidgetRef ref) {
    HapticFeedback.lightImpact();
    final thread = ref.read(chatsProvider.notifier).create();
    context.push('/chat/${thread.id}');
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({super.key, required this.thread});

  final ChatThread thread;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        onTap: () => context.push('/chat/${thread.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colors.primaryContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.build_circle_outlined, color: colors.primary),
              ),
              const SizedBox(width: AppTokens.gapMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      thread.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Chat with the build agent',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppTokens.gapMd),
              Text(
                timeAgo(thread.updatedAt),
                style: text.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ghost preview of a populated chat list — teaches the shape without fake data.
class _ChatGhost extends StatelessWidget {
  const _ChatGhost();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        _GhostBar(
          height: 72,
          color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 48),
          child: _GhostBar(
            height: 56,
            color: colors.primaryContainer.withValues(alpha: 0.45),
          ),
        ),
      ],
    );
  }
}

class _GhostBar extends StatelessWidget {
  const _GhostBar({required this.height, required this.color});

  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
      ),
    );
  }
}

/// The list's tail cell: kicks the next page when it becomes visible, shows
/// a spinner while the page is in flight, and a tappable retry if the page
/// failed. `onLoad` returns false only on failure.
class _LoadMoreCell extends StatefulWidget {
  const _LoadMoreCell({
    super.key,
    required this.loading,
    required this.onLoad,
  });

  final bool loading;
  final Future<bool> Function() onLoad;

  @override
  State<_LoadMoreCell> createState() => _LoadMoreCellState();
}

class _LoadMoreCellState extends State<_LoadMoreCell> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    if (!mounted || _failed || widget.loading) return;
    final ok = await widget.onLoad();
    if (mounted && !ok) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
        ),
      );
    }
    if (_failed) {
      return Center(
        child: TextButton.icon(
          onPressed: () {
            setState(() => _failed = false);
            _load();
          },
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Load more'),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
