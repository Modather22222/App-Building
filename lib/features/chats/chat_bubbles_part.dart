part of 'chat_screen.dart';

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.messages,
    required this.onStartBuild,
    required this.onRegenerate,
  });

  final List<ChatMessage> messages;
  final void Function(ChatMessage) onStartBuild;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.gutter,
        vertical: 16,
      ),
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final message = messages[messages.length - 1 - index];
        // Phase 8 — item keys: bubble state (selection, animations) tracks
        // the message, not its slot in the reversed list.
        return _MessageBubble(
          key: ValueKey('msg-${message.id}'),
          message: message,
          onStartBuild: () => onStartBuild(message),
          onRegenerate: onRegenerate,
        );
      },
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.onStartBuild,
    required this.onRegenerate,
  });

  final ChatMessage message;
  final VoidCallback onStartBuild;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.78;

    final isUser = message.role == ChatRole.user;
    final bubbleRadius = isUser
        ? const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(4),
          )
        : const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(4),
            bottomRight: Radius.circular(16),
          );

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      decoration: BoxDecoration(
        color: isUser ? colors.primary : colors.surfaceContainerHighest,
        borderRadius: bubbleRadius,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.text.isEmpty && message.isStreaming)
            const _TypingDots()
          else if (!isUser &&
              !message.isStreaming &&
              message.text.trim().isNotEmpty)
            MarkdownBody(
              data: message.text,
              selectable: true,
              onTapLink: (_, href, _) => _openLink(href),
              styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                  .copyWith(
                    p: text.bodyMedium?.copyWith(color: colors.onSurface),
                    strong: text.bodyMedium?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                    em: text.bodyMedium?.copyWith(color: colors.onSurface),
                    code: text.bodySmall?.copyWith(
                      color: colors.onSurface,
                      fontFamily: 'monospace',
                    ),
                    a: text.bodyMedium?.copyWith(color: colors.primary),
                  ),
            )
          else
            SelectableText(
              message.text,
              style: text.bodyMedium?.copyWith(
                color: isUser ? colors.onPrimary : colors.onSurface,
              ),
            ),
          if (!isUser &&
              !message.isStreaming &&
              message.text.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                _BubbleAction(
                  icon: Icons.copy_outlined,
                  label: 'Copy',
                  onPressed: () async {
                    HapticFeedback.selectionClick();
                    await Clipboard.setData(ClipboardData(text: message.text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)),
                      );
                    }
                  },
                ),
                _BubbleAction(
                  icon: Icons.refresh_rounded,
                  label: 'Try again',
                  onPressed: onRegenerate,
                ),
              ],
            ),
          ],
          if (!isUser && message.projectId != null) ...[
            const SizedBox(height: AppTokens.gapMd),
            OutlinedButton.icon(
              onPressed: () => context.push('/project/${message.projectId}'),
              icon: const Icon(Icons.open_in_new_rounded, size: 20),
              label: const Text('View your app'),
            ),
          ] else if (!isUser &&
              message.planName != null &&
              !message.actionUsed) ...[
            const SizedBox(height: AppTokens.gapMd),
            FilledButton.icon(
              onPressed: onStartBuild,
              icon: const Icon(Icons.build_circle_rounded, size: 20),
              label: const Text('Build this app'),
            ),
          ],
        ],
      ),
    );

    final row = isUser
        ? Align(alignment: Alignment.centerRight, child: bubble)
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.primaryContainer.withValues(alpha: 0.55),
                ),
                child: Icon(
                  Icons.smart_toy_outlined,
                  size: 16,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: AppTokens.gapSm),
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: bubble),
              ),
            ],
          );

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onLongPress: () {
          Clipboard.setData(ClipboardData(text: message.text));
          HapticFeedback.mediumImpact();
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Copied to clipboard')));
        },
        child: row,
      ),
    );
  }
}

