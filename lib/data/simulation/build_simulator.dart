import 'dart:async';

import '../models.dart';

/// Backend-less ("simulation") build progression, behind a small interface
/// so [ProjectsState] does not own timers or stage-duration details.
///
/// One token per project makes cancel/retry safe: a pending tick whose token
/// was bumped is ignored, so a failed/deleted app cannot advance.
class BuildSimulator {
  BuildSimulator({required this.onStage});

  /// Called on each simulated stage transition. [finished] marks ready.
  final void Function(String id, BuildStage stage, bool finished) onStage;

  static const List<Duration> stageDurations = [
    Duration(seconds: 6), // generating
    Duration(seconds: 4), // pushing
    Duration(seconds: 5), // queued
    Duration(seconds: 7), // building -> ready
  ];

  final Map<String, int> _tokens = <String, int>{};

  void start(String id, {int index = 0}) {
    final token = (_tokens[id] ?? 0) + 1;
    _tokens[id] = token;
    unawaited(
      Future<void>.delayed(stageDurations[index], () {
        if (_tokens[id] != token) return;
        final next = BuildStage.values[index + 1];
        onStage(id, next, next == BuildStage.ready);
        if (next != BuildStage.ready) start(id, index: index + 1);
      }),
    );
  }

  void cancel(String id) => _tokens[id] = (_tokens[id] ?? 0) + 1;

  void dispose() => _tokens.clear();
}
