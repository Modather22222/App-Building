import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/friendly_copy.dart';
import '../../data/models.dart';
import '../../data/project_repository.dart';
import '../../data/providers.dart';
import '../../data/supabase_config.dart';

final projectRepositoryProvider = Provider<ProjectRepository?>((ref) {
  if (!SupabaseConfig.enabled) return null;
  return const ProjectRepository();
});

/// Derived lookup: the detail screen subscribes to exactly its row instead
/// of scanning the whole list on every build. Keep-alive (not autoDispose)
/// so a screen pushed immediately after a create never re-creates the
/// lookup against a stale list during navigation.
final projectByIdProvider =
    Provider.family<AppProject?, String>((ref, id) {
  for (final p in ref.watch(projectsProvider).items) {
    if (p.id == id) return p;
  }
  return null;
});

/// Authoritative in-cycle usage for the profile meter — counted on the
/// server, never derived from the (paginated) list on screen: a `scale`-plan
/// user can hold 100 builds in one month, more than a page shows. On store
/// failure it degrades to the count of whatever pages are already loaded
/// (the DB quota trigger remains the real enforcement either way).
final cycleUsageProvider = FutureProvider.autoDispose<int>((ref) async {
  final session = ref.watch(authProvider);
  if (session == null) return 0;
  final now = DateTime.now();
  final periodStart = DateTime(now.year, now.month);
  final repo = ref.watch(projectRepositoryProvider);
  if (repo == null) {
    // Simulation mode: the local list is the whole truth (nothing paginates).
    return ref
        .watch(projectsProvider)
        .items
        .where(
          (p) => !p.refused && p.createdAt.isAfter(periodStart),
        )
        .length;
  }
  try {
    return await repo
        .countProjectsThisCycle(periodStart)
        .timeout(const Duration(seconds: 4));
  } catch (_) {
    return ref
        .watch(projectsProvider)
        .items
        .where(
          (p) => !p.refused && p.createdAt.isAfter(periodStart),
        )
        .length;
  }
});

/// Real pipeline when the backend is configured: project rows live in
/// Supabase, the factory worker drives their status, and a 12 s poll merges
/// the server state in. Retries re-dispatch the worker via the request-build
/// edge function.
///
/// Backend-less mode keeps the Phase-1 timer simulation so the unlock flow
/// still demos end-to-end without any server.
class ProjectsState extends Notifier<PagedList<AppProject>> {
  final Map<String, int> _runs = <String, int>{};
  int _seq = 0;
  String? _bootstrappedFor;
  bool _disposed = false;
  Timer? _poll;
  AppLifecycleListener? _lifecycle;

  // Phase 8 — pagination ledger. The visible list is always derived from
  // [_server] (+ optimistic local rows), so page refreshes merge instead of
  // clobbering earlier pages.
  final Map<String, AppProject> _server = <String, AppProject>{};

  /// A retry resets stages locally while the server catches up. Keeping the
  /// id here stops the 12 s poll from re-absorbing the old server copy (with
  /// its stale "done" markers) and flashing completed steps before the real
  /// reset lands. Cleared when the server reports generating again.
  final Set<String> _pendingRetryIds = <String>{};
  bool _loadingMore = false;
  bool _allLoaded = false;

  // Phase 7 — delete tombstones: a failed server delete used to let the 12 s
  // poll resurrect the row mid-session. Tombstoned ids stay hidden for the
  // whole session (ids are timestamp-based, so a collision is impossible).
  final Set<String> _tombstones = <String>{};

  static const List<Duration> _stageDurations = [
    Duration(seconds: 6), // generating
    Duration(seconds: 4), // pushing
    Duration(seconds: 5), // queued
    Duration(seconds: 7), // building -> ready
  ];

  static const Duration _pollInterval = Duration(seconds: 12);

  /// Rows per server page. Comfortably above the free plan's monthly cap;
  /// longer feeds grow through the load-more cell instead of memory.
  static const int pageSize = 40;

  @override
  PagedList<AppProject> build() {
    // Phase 7 — re-key on auth changes: sign-out clears the list, sign-in
    // loads the new account's projects. AuthSession compares by user id, so
    // token refreshes do NOT rebuild (no churn, no cross-account leakage).
    // (Riverpod recreates the notifier instance on every rebuild, so all
    // instance fields — caches, timers, flags — start clean per session.)
    final session = ref.watch(authProvider);
    final userId = session?.id;
    ref.onDispose(() {
      _disposed = true;
      _poll?.cancel();
      _poll = null;
      _disposeLifecycleListener();
    });
    if (_bootstrappedFor != userId) {
      _bootstrappedFor = userId;
      _tombstones.clear();
      _server.clear();
      _pendingRetryIds.clear();
      _allLoaded = false;
      _loadingMore = false;
      _poll?.cancel();
      _poll = null;
      _disposeLifecycleListener();
      if (userId != null) {
        unawaited(_loadPage1());
        _startPolling();
      }
    }
    return const PagedList<AppProject>([]);
  }

  // --- real pipeline -----------------------------------------------------

  bool get _isReal => ref.read(projectRepositoryProvider) != null;

  /// Phase 8 — lifecycle-aware polling: the 12 s timer only acts while the
  /// app is foregrounded, and returning to the foreground refreshes on the
  /// spot instead of waiting for the next tick. Background ticks are skipped
  /// (not canceled) so an in-flight window recovers with zero re-arming.
  void _startPolling() {
    if (!_isReal) return;
    _poll?.cancel();
    _poll = Timer.periodic(_pollInterval, (_) => _pollTick());
    _disposeLifecycleListener();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_disposed || _loadingMore) return;
        unawaited(_loadPage1());
      },
    );
  }

  void _disposeLifecycleListener() {
    final listener = _lifecycle;
    _lifecycle = null;
    if (listener != null) {
      try {
        listener.dispose();
      } catch (_) {
        // Already torn down (e.g. rebuild ordering) — nothing to do.
      }
    }
  }

  void _pollTick() {
    if (_disposed || _loadingMore) return;
    if (!_pollAllowedNow) return;
    unawaited(_loadPage1());
  }

  /// Test seam: one poll tick on demand (the real cadence is the 12 s timer).
  void debugPollTick() => _pollTick();

  /// Null lifecycle state means no window (tests, console): treat as
  /// foreground so providers stay testable and desktop keeps polling.
  static bool get _pollAllowedNow {
    try {
      final state = WidgetsBinding.instance.lifecycleState;
      return state == null || state == AppLifecycleState.resumed;
    } catch (_) {
      return true;
    }
  }

  Future<void> _loadPage1() async {
    final repo = ref.read(projectRepositoryProvider);
    final uid = ref.read(authProvider)?.id;
    if (repo == null || uid == null) return;
    try {
      final rows = await repo
          .listProjects(uid, limit: pageSize)
          .timeout(const Duration(seconds: 6));
      if (_disposed || _bootstrappedFor != uid) return;
      _absorbRows(rows);
      // A full page hints at more; once a later page came back short, that
      // verdict stays (new rows arrive above the oldest loaded row, never
      // below it, so the tail verdict cannot go stale).
      _refreshList(hasMore: _allLoaded ? false : rows.length == pageSize);
    } catch (_) {
      // Offline or store unavailable — keep the current in-memory list.
    }
  }

  /// Fetches the next page when the list is long enough to paginate.
  /// Returns `true` when no retry would help (page landed, or there was
  /// simply nothing to do) and `false` on failure — the load-more cell uses
  /// that to flip into a tappable retry.
  Future<bool> loadMore() async {
    if (state.loadingMore || !state.hasMore) return true;
    final repo = ref.read(projectRepositoryProvider);
    final uid = ref.read(authProvider)?.id;
    if (repo == null || uid == null) return true;
    final oldest = _oldestServerRow();
    if (oldest == null) return true;

    _loadingMore = true;
    state = state.copyWith(loadingMore: true);
    try {
      final rows = await repo
          .listProjects(
            uid,
            limit: pageSize,
            olderThan: PageCursor(
              atUtcIso: oldest.createdAt.toUtc().toIso8601String(),
              lastId: oldest.id,
            ),
          )
          .timeout(const Duration(seconds: 6));
      if (_disposed || _bootstrappedFor != uid) {
        _loadingMore = false;
        return true;
      }
      _absorbRows(rows);
      _allLoaded = rows.length < pageSize;
      _refreshList(hasMore: !_allLoaded);
    } catch (_) {
      _loadingMore = false;
      if (!_disposed) state = state.copyWith(loadingMore: false);
      return false;
    }
    _loadingMore = false;
    if (!_disposed) state = state.copyWith(loadingMore: false);
    return true;
  }

  void _absorbRows(List<ProjectRow> rows) {
    for (final row in rows) {
      if (_pendingRetryIds.contains(row.id) && row.status != 'generating') {
        // Stale pre-reset snapshot — keep our locally reset copy instead of
        // briefly showing old completed steps again.
        continue;
      }
      _pendingRetryIds.remove(row.id);
      _server[row.id] = _fromRow(row);
    }
  }

  /// Rebuilds the visible list from the server cache plus optimistic rows.
  /// Extras (created locally, not yet echoed by the server) ride on top of
  /// the newest-first ordering they already have by construction.
  void _refreshList({bool? hasMore}) {
    final visible = <AppProject>[
      for (final p in state.items)
        if (!_server.containsKey(p.id) && !_tombstones.contains(p.id)) p,
      for (final p in _server.values)
        if (!_tombstones.contains(p.id)) p,
    ]..sort((a, b) {
        final byDate = b.createdAt.compareTo(a.createdAt);
        if (byDate != 0) return byDate;
        return b.id.compareTo(a.id); // same tie-break as the server query
      });
    state = PagedList<AppProject>(
      visible,
      hasMore: hasMore ?? state.hasMore,
      loadingMore: state.loadingMore,
    );
  }

  /// The last row of everything loaded so far — the keyset page boundary.
  /// Mirrors the server's `order(created_at desc, id desc)`.
  AppProject? _oldestServerRow() {
    AppProject? oldest;
    for (final p in _server.values) {
      if (oldest == null) {
        oldest = p;
        continue;
      }
      final byDate = p.createdAt.compareTo(oldest.createdAt);
      if (byDate < 0 || (byDate == 0 && p.id.compareTo(oldest.id) < 0)) {
        oldest = p;
      }
    }
    return oldest;
  }

  AppProject _fromRow(ProjectRow row) {
    final started = <BuildStage, DateTime>{};
    final finished = <BuildStage, DateTime>{};
    var lastStarted = 0;
    for (final s in BuildStage.values) {
      final startTs = row.stageTimes[s.name];
      if (startTs is String) {
        started[s] = DateTime.parse(startTs);
        lastStarted = s.index;
      }
      final doneTs = row.stageTimes['${s.name}_done'];
      if (doneTs is String) {
        finished[s] = DateTime.parse(doneTs);
        started[s] ??= finished[s]!;
      }
    }

    final stage = switch (row.status) {
      'ready' => BuildStage.ready,
      'failed' => BuildStage.values[lastStarted],
      'queued' => BuildStage.queued,
      'dispatched' => BuildStage.queued, // dispatch-wait: job queued on the factory
      'building' => BuildStage.building,
      'pushing' => BuildStage.pushing,
      _ => BuildStage.generating,
    };

    return AppProject(
      id: row.id,
      name: row.name,
      summary: row.summary,
      prompt: row.prompt,
      repo: row.repo,
      apkUrl: row.apkUrl,
      error: row.error,
      createdAt: row.createdAt,
      stage: stage,
      failed: row.status == 'failed',
      refused: row.refused ?? false,
      stageStarted: started,
      stageFinished: finished,
      buildInfo: row.buildInfo,
      parentProjectId: row.parentProjectId,
      chatId: row.chatId,
    );
  }

  /// Asks the request-build edge function to dispatch the factory worker.
  /// Failures surface as the project's error text; the user can retry.
  Future<void> _requestBuild(String id) async {
    if (!SupabaseConfig.enabled) return;
    if (ref.read(projectRepositoryProvider) == null) return;
    try {
      final res = await SupabaseConfig.client.functions.invoke(
        'request-build',
        body: {'project_id': id},
      );
      final status = res.status;
      if (status >= 400) {
        final data = res.data;
        final message =
            (data is Map && data['error'] is String)
                ? data['error'] as String
                : 'We could not start your app just now.';
        _applyError(id, friendlyError(message));
      }
    } catch (_) {
      _applyError(id, 'We could not start your app right now — try again shortly.');
    }
  }

  void _syncServer(List<AppProject> changed) {
    for (final p in changed) {
      if (_server.containsKey(p.id)) _server[p.id] = p;
    }
  }

  void _applyError(String id, String message) {
    if (!_isReal) return;
    final updated = [
      for (final p in state.items)
        p.id == id ? p.copyWith(error: message) : p,
    ];
    _syncServer(updated);
    state = state.copyWith(items: updated);
  }

  // --- shared entry points -------------------------------------------------

  String create({
    required String name,
    required String summary,
    String prompt = '',
    String? chatId,
    String? parentProjectId,
  }) {
    final id = 'proj-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        '-${(_seq++).toRadixString(36)}';
    final now = DateTime.now();
    final project = AppProject(
      id: id,
      name: name,
      summary: summary,
      prompt: prompt,
      createdAt: now,
    )..stageStarted[BuildStage.generating] = now;
    // Optimistic row: rides as an "extra" until the first server echo
    // absorbs it (and dedupes this copy away).
    state = state.copyWith(
      items: [project, ...state.items],
      loadingMore: false,
    );

    final repo = ref.read(projectRepositoryProvider);
    final uid = ref.read(authProvider)?.id;
    if (repo != null && uid != null) {
      unawaited(_persistAndDispatch(project, repo, uid, chatId, parentProjectId));
    } else {
      _scheduleNext(id, 0);
    }
    return id;
  }

  /// Insert first, dispatch only on success. The DB quota trigger can refuse
  /// the insert — that message becomes the project's failure card, no dispatch.
  Future<void> _persistAndDispatch(
    AppProject project,
    ProjectRepository repo,
    String uid,
    String? chatId,
    String? parentProjectId,
  ) async {
    try {
      await repo.insertProject(
        id: project.id,
        userId: uid,
        name: project.name,
        prompt: project.prompt,
        summary: project.summary,
        createdAt: project.createdAt,
        chatId: chatId,
        parentProjectId: parentProjectId,
      );
    } on ProjectLimitReached catch (e) {
      _applyError(project.id, friendlyError(e.message));
      _markFailed(project.id);
      return;
    } on ProjectStoreOffline catch (e) {
      // The server's own reason (constraint, RLS, connectivity detail) —
      // shown verbatim so failures are diagnosable from the screen.
      _applyError(
        project.id,
        friendlyError(
          e.message ?? 'We could not start your app — try again below.',
        ),
      );
      _markFailed(project.id);
      return;
    } catch (_) {
      _applyError(project.id, 'We could not start your app — try again below.');
      _markFailed(project.id);
      return;
    }
    await _requestBuild(project.id);
  }

  void _markFailed(String id) {
    final updated = [
      for (final p in state.items) p.id == id ? p.copyWith(failed: true) : p,
    ];
    _syncServer(updated);
    state = state.copyWith(items: updated);
  }

  void retry(String id) {
    final current = _byId(id);
    if (current == null || !current.failed) return;
    if (current.refused) {
      _applyError(
        id,
        "You've reached this month's app limit. Try again next month.",
      );
      return;
    }
    final now = DateTime.now();
    final reset = current.copyWith(
      stage: BuildStage.generating,
      failed: false,
      stageStarted: {BuildStage.generating: now},
      stageFinished: {},
    );
    // Hold the local reset across server polls until the row really says
    // generating (see [_pendingRetryIds]) — no stale completed steps flash.
    _pendingRetryIds.add(id);
    if (_server.containsKey(id)) _server[id] = reset;
    state = state.copyWith(
      items: [
        for (final p in state.items) p.id == id ? reset : p,
      ],
    );
    final repo = ref.read(projectRepositoryProvider);
    final uid = ref.read(authProvider)?.id;
    if (repo != null && uid != null) {
      unawaited(_retryDispatch(id, repo, uid));
    } else {
      _scheduleNext(id, 0);
    }
  }

  /// Retry: make sure a row exists (the original insert may have degraded),
  /// tolerate the duplicate-key case, reset worker-owned columns, dispatch.
  Future<void> _retryDispatch(
    String id,
    ProjectRepository repo,
    String uid,
  ) async {
    final current = _byId(id);
    if (current == null) return;
    try {
      await repo.insertProject(
        id: id,
        userId: uid,
        name: current.name,
        prompt: current.prompt,
        summary: current.summary,
        createdAt: current.createdAt,
      );
    } on PostgrestException catch (e) {
      if (e.code != '23505') {
        // Not a duplicate-key case: surface the real reason and stop.
        _applyError(id, e.message);
        _markFailed(id);
        return;
      }
      // Row already exists server-side — expected on retries; continue.
    } on ProjectLimitReached catch (e) {
      _applyError(id, e.message);
      _markFailed(id);
      return;
    } catch (_) {
      // Degrade: try dispatch anyway — the edge fn validates existence.
    }
    try {
      await repo.resetForRetry(id: id, at: DateTime.now());
    } catch (_) {
      // Row-level reset failed (row may not exist) — dispatch regardless.
    }
    await _requestBuild(id);
  }

  void fail(String id) {
    _runs[id] = (_runs[id] ?? 0) + 1; // cancel pending timers
    final current = _byId(id);
    if (current == null || !current.isActive) return;
    final updated =
        current.copyWith(failed: true)
          ..stageFinished[current.stage] = DateTime.now();
    final items = [
      for (final p in state.items) p.id == id ? updated : p,
    ];
    _syncServer(items);
    state = state.copyWith(items: items);
    HapticFeedback.mediumImpact();
  }

  void remove(String id) {
    _runs[id] = (_runs[id] ?? 0) + 1; // cancel pending timers
    // Phase 7 — tombstone BEFORE the server delete: if the delete fails, the
    // 12 s poll must not resurrect the row mid-session.
    _tombstones.add(id);
    _server.remove(id); // Phase 8 — also excised from the server cache
    _pendingRetryIds.remove(id);
    state = state.copyWith(
      items: [...state.items]..removeWhere((p) => p.id == id),
    );
    final repo = ref.read(projectRepositoryProvider);
    if (repo != null) {
      unawaited(
        (() async {
          try {
            await repo.delete(id);
          } catch (_) {
            // Degrade: deleted locally only; the tombstone keeps it hidden
            // until restart, where the server row (if the delete never
            // landed) shows again honestly.
          }
        })(),
      );
    }
  }

  AppProject? _byId(String id) {
    for (final p in state.items) {
      if (p.id == id) return p;
    }
    return null;
  }

  // --- backend-less simulation (Phase 1 behavior) -------------------------

  void _scheduleNext(String id, int index) {
    final token = (_runs[id] ?? 0) + 1;
    _runs[id] = token;

    unawaited(
      Future<void>.delayed(_stageDurations[index], () {
        if (_runs[id] != token) return;
        final current = _byId(id);
        if (current == null || !current.isActive) return;

        final nextStage = BuildStage.values[current.stageIndex + 1];
        final now = DateTime.now();
        current
          ..stageFinished[current.stage] = now
          ..stage = nextStage;
        if (nextStage != BuildStage.ready) {
          current.stageStarted[nextStage] = now;
        }
        state = state.copyWith(
          items: [for (final p in state.items) p.id == id ? current : p],
        );

        if (nextStage != BuildStage.ready) {
          _scheduleNext(id, index + 1);
        } else {
          HapticFeedback.mediumImpact();
        }
      }),
    );
  }
}

final projectsProvider =
    NotifierProvider<ProjectsState, PagedList<AppProject>>(
  ProjectsState.new,
);
