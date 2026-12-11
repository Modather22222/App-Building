import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'supabase_config.dart';

/// Thin, best-effort Supabase-backed projects store.
///
/// Mirrors [ChatRepository]: every call degrades via [ProjectStoreOffline]
/// and providers keep working from memory (`never brick the app`).
/// The store call failed for a non-quota reason. Carries the server's own
/// error text when PostgREST supplied one — surfaced verbatim so failure
/// reasons are diagnosable from the screen the user is looking at.
class ProjectStoreOffline implements Exception {
  const ProjectStoreOffline([this.message]);
  final String? message;
}

/// The DB quota trigger (private.enforce_project_quota) refused the insert —
/// the message text travels through PostgREST and is shown verbatim in UI.
class ProjectLimitReached implements Exception {
  const ProjectLimitReached(this.message);

  final String message;
}

/// Provider-facing seam — swappable in tests without a live client.
abstract interface class ProjectStore {
  Future<void> insertProject({
    required String id,
    required String userId,
    required String name,
    required String prompt,
    required String summary,
    DateTime? createdAt,
    String? chatId,
    String? parentProjectId,
  });

  Future<List<ProjectRow>> listProjects(
    String userId, {
    int limit,
    PageCursor? olderThan,
  });

  Future<int> countProjectsThisCycle(DateTime periodStart);

  Future<void> resetForRetry({required String id, DateTime? at});

  Future<void> delete(String id);
}

class ProjectRepository implements ProjectStore {
  const ProjectRepository({this.client});
  final SupabaseClient? client;

  SupabaseClient get _db => client ?? SupabaseConfig.client;

  @override
  @override
  Future<void> insertProject({
    required String id,
    required String userId,
    required String name,
    required String prompt,
    required String summary,
    DateTime? createdAt,
    String? chatId,
    String? parentProjectId,
  }) async {
    final at = (createdAt ?? DateTime.now()).toUtc().toIso8601String();
    try {
      await _db.from('projects').insert({
        'id': id,
        'user_id': userId,
        'name': name,
        'prompt': prompt,
        'summary': summary,
        'status': 'generating',
        'stage_times': {'generating': at},
        'created_at': at,
        'updated_at': at,
        'chat_id': ?chatId,
        'parent_project_id': ?parentProjectId,
      });
    } on PostgrestException catch (e) {
      if (e.message.contains('Monthly limit reached')) {
        throw ProjectLimitReached(e.message);
      }
      throw ProjectStoreOffline(e.message);
    } catch (_) {
      throw ProjectStoreOffline();
    }
  }

  /// Projects newest-first, as the list screen renders them, one page at a
  /// time (Phase 8: the list screen must not load an unbounded feed).
  ///
  /// Keyset pagination on (created_at, id) — NOT offset — so a row inserted
  /// or deleted while paging can neither duplicate nor skip a page. The
  /// [olderThan] cursor continues strictly after a previous page's last row.
  @override
  Future<List<ProjectRow>> listProjects(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async {
    try {
      final query = _db.from('projects').select();
      if (olderThan != null) {
        // Strictly older than the boundary pair, ties resolved by id — the
        // exact mirror of the sort below.
        query.or(
          'created_at.lt.${olderThan.atUtcIso},'
          'and(created_at.eq.${olderThan.atUtcIso},id.lt.${olderThan.lastId})',
        );
      }
      final rows = await query
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(0, limit - 1);
      return [
        for (final r in rows as List)
          ProjectRow(
            id: r['id'] as String,
            name: r['name'] as String,
            prompt: (r['prompt'] as String?) ?? '',
            summary: (r['summary'] as String?) ?? '',
            status: r['status'] as String,
            repo: r['repo'] as String?,
            apkUrl: r['apk_url'] as String?,
            error: r['error'] as String?,
            stageTimes:
                (r['stage_times'] as Map?)?.cast<String, dynamic>() ??
                const {},
            buildInfo:
                (r['build_info'] as Map?)?.cast<String, dynamic>(),
            refused: (r['refused'] as bool?) ?? false,
            parentProjectId: r['parent_project_id'] as String?,
            chatId: r['chat_id'] as String?,
            createdAt: DateTime.parse(r['created_at'] as String),
            updatedAt: DateTime.parse(r['updated_at'] as String),
          ),
      ];
    } catch (_) {
      throw ProjectStoreOffline();
    }
  }

  /// Authoritative in-cycle usage for the profile meter. The server is the
  /// truth here because list screens are paginated: a `scale`-plan user can
  /// hold 100 builds in one month — more than a single page holds — so a
  /// count derived from whatever page is on screen would silently lie.
  @override
  Future<int> countProjectsThisCycle(DateTime periodStart) async {
    try {
      final rows = await _db
          .from('projects')
          .select('refused')
          .gte('created_at', periodStart.toUtc().toIso8601String());
      // Same semantics the meter always had: a refusal is a recorded
      // failure, not spent budget.
      return [
        for (final r in rows as List) if (!(r['refused'] as bool? ?? false)) r,
      ].length;
    } catch (_) {
      throw ProjectStoreOffline();
    }
  }

  /// Retry path: worker-owned columns fall back to a fresh generating state.
  @override
  @override
  Future<void> resetForRetry({required String id, DateTime? at}) async {
    final atUtc = (at ?? DateTime.now()).toUtc().toIso8601String();
    try {
      await _db.from('projects').update({
        'status': 'generating',
        'error': null,
        'refused': false,
        'dispatched_at': null,
        'stage_times': {'generating': atUtc},
        'updated_at': atUtc,
      }).eq('id', id);
    } catch (_) {
      throw ProjectStoreOffline();
    }
  }

  @override
  @override
  Future<void> delete(String id) async {
    try {
      await _db.from('projects').delete().eq('id', id);
    } catch (_) {
      throw ProjectStoreOffline();
    }
  }
}

class ProjectRow {
  const ProjectRow({
    required this.id,
    required this.name,
    required this.prompt,
    required this.summary,
    required this.status,
    required this.stageTimes,
    required this.createdAt,
    required this.updatedAt,
    this.repo,
    this.apkUrl,
    this.error,
    this.refused,
    this.buildInfo,
    this.parentProjectId,
    this.chatId,
  });

  final String id;
  final String name;
  final String prompt;
  final String summary;
  final String status;
  final String? repo;
  final String? apkUrl;
  final String? error;
  final bool? refused;
  final Map<String, dynamic> stageTimes; // {stage: iso, stage_done: iso}
  final Map<String, dynamic>? buildInfo; // {run_id, run_number, size_bytes}
  final String? parentProjectId;
  final String? chatId;
  final DateTime createdAt;
  final DateTime updatedAt;
}
