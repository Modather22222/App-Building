/// A fetched list page plus its paging ledger.
///
/// List providers carry this instead of a bare list so screens can render a
/// load-more affordance without extra plumbing and so "everything is loaded"
/// is explicit state (`hasMore` false), never guessed from an empty delta.
/// No custom `==`: list writes keep Riverpod's identity-based notify, which
/// is what today's in-place mutation flows rely on.
class PagedList<T> {
  const PagedList(
    this.items, {
    this.hasMore = false,
    this.loadingMore = false,
  });

  final List<T> items;

  /// Another page can exist on the server.
  final bool hasMore;

  /// A page is being fetched right now (drives the cell's spinner).
  final bool loadingMore;

  PagedList<T> copyWith({
    List<T>? items,
    bool? hasMore,
    bool? loadingMore,
  }) =>
      PagedList<T>(
        items ?? this.items,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
      );
}

/// Keyset cursor for server-side pagination: rows STRICTLY OLDER than the
/// (created_at, id) boundary pair.
///
/// Keyset, not offset: a row inserted (or deleted) while paging can neither
/// duplicate nor skip a page. The pair matches the query's
/// `order(created_at desc, id desc)` exactly, so ties are resolved the same
/// way on both sides (ids are ASCII, hence byte- and collation-comparable).
class PageCursor {
  const PageCursor({required this.atUtcIso, required this.lastId});

  final String atUtcIso; // created_at boundary, UTC ISO 8601
  final String lastId;   // id boundary for created_at ties
}

enum ChatRole { user, assistant }

class AuthSession {
  const AuthSession({
    required this.id,
    required this.name,
    required this.email,
    this.guest = false,
  });

  final String id;
  final String name;
  final String email;
  final bool guest;

  // Phase 7 — value equality on the user id: token refreshes produce fresh
  // session objects with the SAME user, and without this equality every
  // refresh looked like an auth change (router rebuilds, provider resets).
  @override
  bool operator ==(Object other) => other is AuthSession && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class ChatThread {
  ChatThread({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.at,
    this.isStreaming = false,
    this.planName,
    this.planSummary,
    this.projectId,
    this.actionUsed = false,
  });

  final String id;
  final ChatRole role;
  String text;
  final DateTime at;
  bool isStreaming;
  String? planName;
  String? planSummary;

  /// Build this plan/notification came from — bridges chat to the Apps screen
  /// (and lets the worker post a completion note back into this thread).
  String? projectId;
  bool actionUsed;
}

/// Pipeline of a generated app. Order matters — the UI derives progress
/// from the enum index.
enum BuildStage {
  generating('Putting your app together', 'Preparing', '~1 min'),
  pushing('Finishing your app', 'Finishing', '~30 s'),
  queued('Waiting to be made', 'Waiting', '~10–15 min'),
  building('Making your app', 'Making', '~3 min'),
  ready('Ready to install', 'Ready', '');

  const BuildStage(this.label, this.short, this.eta);

  final String label;
  final String short;
  final String eta;
}

class AppProject {
  AppProject({
    required this.id,
    required this.name,
    required this.summary,
    required this.createdAt,
    this.prompt = '',
    this.stage = BuildStage.generating,
    this.failed = false,
    this.repo,
    this.apkUrl,
    this.error,
    this.refused = false,
    Map<BuildStage, DateTime>? stageStarted,
    Map<BuildStage, DateTime>? stageFinished,
    this.buildInfo,
    this.parentProjectId,
    this.chatId,
  }) : stageStarted = stageStarted ?? {},
       stageFinished = stageFinished ?? {};

  final String id;
  final String name;
  final String summary;
  final String prompt;
  final DateTime createdAt;
  final String? repo; // owner/name of the generated repo (from the factory)
  final String? apkUrl; // release asset URL once the build lands
  final String? error; // failure detail from the factory
  bool refused; // quota refusal recorded by the trigger (not spent budget)
  final Map<String, dynamic>? buildInfo; // {run_id, run_number, size_bytes}
  final String? parentProjectId; // a changed/new version of an earlier app
  final String? chatId; // chat thread that started this build
  BuildStage stage;
  bool failed;
  final Map<BuildStage, DateTime> stageStarted;
  final Map<BuildStage, DateTime> stageFinished;

  int get stageIndex => BuildStage.values.indexOf(stage);

  bool get isActive => !failed && stage != BuildStage.ready;

  String get slug {
    final cleaned = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final trimmed = cleaned.replaceAll(RegExp(r'^-+|-+$'), '');
    if (trimmed.isEmpty) return 'flutter-app';
    return trimmed;
  }

  AppProject copyWith({
    BuildStage? stage,
    bool? failed,
    String? error,
    bool? refused,
    Map<String, dynamic>? buildInfo,
    Map<BuildStage, DateTime>? stageStarted,
    Map<BuildStage, DateTime>? stageFinished,
    String? parentProjectId,
    String? chatId,
  }) {
    return AppProject(
      id: id,
      name: name,
      summary: summary,
      prompt: prompt,
      createdAt: createdAt,
      repo: repo,
      apkUrl: apkUrl,
      stage: stage ?? this.stage,
      failed: failed ?? this.failed,
      error: error ?? this.error,
      refused: refused ?? this.refused,
      buildInfo: buildInfo ?? this.buildInfo,
      stageStarted: stageStarted ?? Map.of(this.stageStarted),
      stageFinished: stageFinished ?? Map.of(this.stageFinished),
      parentProjectId: parentProjectId,
      chatId: chatId,
    );
  }
}
