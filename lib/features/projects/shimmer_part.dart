part of 'project_detail_screen.dart';

// --- Getting-ready state ----------------------------------------------------

class _GettingReadyScreen extends StatefulWidget {
  const _GettingReadyScreen();

  @override
  State<_GettingReadyScreen> createState() => _GettingReadyScreenState();
}

class _GettingReadyScreenState extends State<_GettingReadyScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Your app')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTokens.gutter + 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ShimmerHero(shimmer: _shimmer),
              const SizedBox(height: AppTokens.sectionGap),
              Text(
                'Getting your app ready',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: AppTokens.gapSm),
              Text(
                'It usually shows up here in a moment.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: AppTokens.gapLg),
              FilledButton.icon(
                onPressed: () => context.go('/apps'),
                icon: const Icon(Icons.apps_outlined),
                label: const Text('See all your apps'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton of the status hero: one gentle sweep, disabled when the user
/// prefers reduced motion. No spinner, no bouncing decoration.
class _ShimmerHero extends StatelessWidget {
  const _ShimmerHero({required this.shimmer});

  final Animation<double> shimmer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final base = colors.surfaceContainerHighest.withValues(alpha: 0.6);
    final highlight = colors.surfaceContainerHighest.withValues(alpha: 0.15);
    final reduce = MediaQuery.disableAnimationsOf(context);

    Widget block(double width, double height, {double radius = 10}) =>
        AnimatedBuilder(
          animation: shimmer,
          builder: (context, _) => Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: reduce
                  ? LinearGradient(colors: [base, base])
                  : LinearGradient(
                      begin: Alignment(-1 + shimmer.value * 2, 0),
                      end: Alignment(-0.4 + shimmer.value * 2, 0),
                      colors: [base, highlight, base],
                    ),
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(AppTokens.gapLg + 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusSheet),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              block(56, 56, radius: 18),
              const SizedBox(width: AppTokens.gapMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    block(72, 10),
                    const SizedBox(height: 10),
                    block(112, 22, radius: AppTokens.radiusPill),
                  ],
                ),
              ),
              const SizedBox(width: AppTokens.gapSm),
              block(56, 56, radius: 28),
            ],
          ),
          const SizedBox(height: AppTokens.gapLg + 4),
          block(190, 24),
          const SizedBox(height: AppTokens.gapSm),
          block(260, 14),
        ],
      ),
    );
  }
}

