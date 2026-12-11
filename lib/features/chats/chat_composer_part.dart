part of 'chat_screen.dart';

class _SendButton extends StatefulWidget {
  const _SendButton({required this.enabled, required this.onSend});

  final bool enabled;
  final VoidCallback onSend;

  @override
  State<_SendButton> createState() => _SendButtonState();
}

class _SendButtonState extends State<_SendButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        setState(() => _pressed = true);
        if (widget.enabled) HapticFeedback.selectionClick();
      },
      onPointerUp: (_) => setState(() => _pressed = false),
      onPointerCancel: (_) => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed && widget.enabled ? 0.88 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: SizedBox(
          width: 48,
          height: 48,
          child: IconButton.filled(
            onPressed: widget.enabled ? widget.onSend : null,
            tooltip: 'Send message',
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
        ),
      ),
    );
  }
}

class _BubbleAction extends StatelessWidget {
  const _BubbleAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        minimumSize: const Size(56, 40),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
  }
}

/// Markdown links are never followed blindly: https only, no local hosts.
Future<void> _openLink(String? href) async {
  if (href == null) return;
  final uri = Uri.tryParse(href);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
  if (uri.host == 'localhost' ||
      RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(uri.host)) {
    return;
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // A dead link never breaks the chat.
  }
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _opacityFor(int i, double phase) {
    final t = (phase - i * 0.22) % 1.0;
    return 0.35 + 0.65 * (0.5 + 0.5 * _sin(t * 2 * _pi2));
  }

  static const double _pi2 = 3.1415926535897932 * 2;
  static double _sin(double x) => math.sin(x);

  @override
  Widget build(BuildContext context) {
    // Purely decorative streaming indicator — hidden from screen readers;
    // the streaming reply itself is the meaningful content.
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final phase = _controller.value;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (i) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                child: Opacity(
                  opacity: _opacityFor(i, phase),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

class _SuggestionPane extends StatelessWidget {
  const _SuggestionPane({required this.onPick});

  final void Function(String) onPick;

  static const _prompts = [
    'Habit tracker MVP',
    'Expense tracker app',
    'Workout log app',
    'Local notes app',
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          children: [
            AppIconTile(
              icon: Icons.smart_toy_outlined,
              size: 72,
              iconSize: 34,
            ),
            const SizedBox(height: AppTokens.gapLg),
            Text('Start with a prompt', style: text.titleMedium),
            const SizedBox(height: AppTokens.gapSm),
            Text(
              'Or write your own — a rough idea is enough.',
              style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: AppTokens.gapLg),
            Wrap(
              spacing: AppTokens.gapSm,
              runSpacing: AppTokens.gapSm,
              alignment: WrapAlignment.center,
              children: [
                for (final prompt in _prompts)
                  ActionChip(
                    label: Text(prompt),
                    onPressed: () => onPick(prompt),
                    side: BorderSide(color: colors.outlineVariant),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSend;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant _Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canSend = widget.controller.text.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTokens.gapMd,
            12,
            AppTokens.gapMd,
            12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  style: Theme.of(context).textTheme.bodyMedium,
                  decoration: const InputDecoration(
                    hintText: 'Describe the app to build\u2026',
                  ),
                ),
              ),
              const SizedBox(width: AppTokens.gapSm),
              _SendButton(enabled: canSend, onSend: widget.onSend),
            ],
          ),
        ),
      ),
    );
  }
}
