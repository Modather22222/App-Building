import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/ids.dart';
import '../../data/chat_repository.dart';
import '../../data/mock/mock_chat_service.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/supabase_config.dart';

final chatRepositoryProvider = Provider<ChatStore?>((ref) {
  if (!SupabaseConfig.enabled) return null;
  return const ChatRepository();
});

class ChatsState extends Notifier<PagedList<ChatThread>> {
  String? _bootstrappedFor;
  bool _disposed = false;

  /// Rows per server page (same page as projects).
  static const int pageSize = 40;

  @override
  PagedList<ChatThread> build() {
    // Phase 7 — re-key on auth changes (AuthSession == by user id, so token
    // refreshes don't rebuild): sign-out clears the list, sign-in loads the
    // new account's threads. No cross-account leakage.
    final userId = ref.watch(authProvider)?.id;
    ref.onDispose(() => _disposed = true);
    if (_bootstrappedFor != userId) {
      _bootstrappedFor = userId;
      if (userId != null) unawaited(_loadFromStore(userId));
    }
    return const PagedList<ChatThread>([]);
  }

  Future<void> _loadFromStore(String userId) async {
    final repo = ref.read(chatRepositoryProvider);
    if (repo == null) return;
    try {
      final rows = await repo
          .listChats(userId, limit: pageSize)
          .timeout(const Duration(seconds: 5));
      if (_disposed) return; // Phase 7 — disposed mid-fetch
      _applyPage(
        [
          for (final row in rows)
            ChatThread(
              id: row.id,
              title: row.title,
              createdAt: row.createdAt,
              updatedAt: row.updatedAt,
            ),
        ],
        more: false,
      );
    } catch (_) {
      // Offline or store unavailable — in-memory list continues to work.
    }
  }

  /// Fetches the next page when the list is long enough to paginate.
  /// Returns `true` when no retry would help, `false` on failure — the
  /// load-more cell flips into a tappable retry on `false`.
  Future<bool> loadMore() async {
    if (state.loadingMore || !state.hasMore) return true;
    final repo = ref.read(chatRepositoryProvider);
    final userId = ref.read(authProvider)?.id;
    if (repo == null || userId == null) return true;
    final oldest = _oldest(state.items);
    if (oldest == null) return true;

    state = state.copyWith(loadingMore: true);
    try {
      final rows = await repo
          .listChats(
            userId,
            limit: pageSize,
            olderThan: PageCursor(
              atUtcIso: oldest.createdAt.toUtc().toIso8601String(),
              lastId: oldest.id,
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (_disposed) return true;
      _applyPage(
        [
          for (final row in rows)
            ChatThread(
              id: row.id,
              title: row.title,
              createdAt: row.createdAt,
              updatedAt: row.updatedAt,
            ),
        ],
        more: true,
      );
    } catch (_) {
      if (!_disposed) state = state.copyWith(loadingMore: false);
      return false;
    }
    if (!_disposed) state = state.copyWith(loadingMore: false);
    return true;
  }

  /// Merges a server page into the list. The initial page keeps locally
  /// created rows (optimistic threads the server has not echoed yet);
  /// deeper pages append below the loaded ones, deduped by id.
  void _applyPage(List<ChatThread> threads, {required bool more}) {
    final full = threads.length >= pageSize;
    if (more) {
      final known = {for (final t in state.items) t.id};
      state = state.copyWith(
        items: [
          ...state.items,
          ...[for (final t in threads) if (!known.contains(t.id)) t],
        ],
        hasMore: full,
        loadingMore: false,
      );
      return;
    }
    final known = {for (final t in threads) t.id};
    final extras = [
      for (final t in state.items)
        if (!known.contains(t.id)) t,
    ];
    state = PagedList<ChatThread>(
      [...extras, ...threads]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      hasMore: full,
    );
  }

  /// The last row of everything loaded so far — the keyset page boundary.
  ChatThread? _oldest(List<ChatThread> items) {
    ChatThread? oldest;
    for (final t in items) {
      if (oldest == null) {
        oldest = t;
        continue;
      }
      final byDate = t.createdAt.compareTo(oldest.createdAt);
      if (byDate < 0 ||
          (byDate == 0 && t.id.compareTo(oldest.id) < 0)) {
        oldest = t;
      }
    }
    return oldest;
  }

  ChatThread create() {
    final now = DateTime.now();
    final thread = ChatThread(
      id: newId('chat'),
      title: 'New chat',
      createdAt: now,
      updatedAt: now,
    );
    state = state.copyWith(items: [thread, ...state.items]);

    final repo = ref.read(chatRepositoryProvider);
    final userId = ref.read(authProvider)?.id;
    if (repo != null && userId != null) {
      unawaited(
        _safe(
          () => repo.insertChat(
            id: thread.id,
            userId: userId,
            title: thread.title,
          ),
        ),
      );
    }
    return thread;
  }

  void renameFromFirstMessage(String id, String message) {
    final title = _titleFrom(message);
    state = state.copyWith(
      items: [
        for (final t in state.items)
          if (t.id == id)
            t
              ..title = title
              ..updatedAt = DateTime.now()
          else
            t,
      ],
    );
    _push(
      id,
      update: ChatUpdate(
        title: title,
        updatedAt: DateTime.now(),
      ),
    );
  }

  void touch(String id) {
    final now = DateTime.now();
    state = state.copyWith(
      items: [
        for (final t in state.items)
          if (t.id == id) t..updatedAt = now else t,
      ],
    );
    _push(id, update: ChatUpdate(updatedAt: now));
  }

  void _push(String id, {ChatUpdate? update}) {
    if (update == null) return;
    final repo = ref.read(chatRepositoryProvider);
    if (repo == null) return;
    unawaited(
      _safe(
        () => repo.renameChat(
          id: id,
          title: update.title,
          updatedAt: update.updatedAt,
        ),
      ),
    );
  }

  Future<void> _safe(Future Function() op) async {
    try {
      await op();
    } catch (_) {
      // Belongs to the graceful-degrade contract; the UI keeps working locally.
    }
  }
}

class ChatUpdate {
  const ChatUpdate({this.title, this.updatedAt});
  final String? title;
  final DateTime? updatedAt;
}

final chatsProvider =
    NotifierProvider<ChatsState, PagedList<ChatThread>>(
  ChatsState.new,
);

/// Phase 7 — a message row waiting in the persistence outbox.
typedef _PendingInsert = ({
  String id,
  String role,
  String content,
  String? planName,
  String? planSummary,
  String? projectId,
});

class MessagesState extends Notifier<List<ChatMessage>> {
  MessagesState(this.arg);
  final String arg;

  bool _bootstrapped = false;
  String? _bootstrappedForSession;
  Future<void>? _bootstrapInFlight;
  static const _welcomePrefix = 'welcome-';

  // Phase 7 — persistence outbox: failed message inserts retry on a short
  // timer instead of being lost forever. In-memory only (a restart loses the
  // outbox, same as before, but a transient outage no longer eats turns).
  final List<_PendingInsert> _outbox = <_PendingInsert>[];
  Timer? _outboxTimer;
  Timer? _messagePoll;
  bool _flushing = false;
  bool _disposed = false;

  // Test seam: the retry backstop period (production: 6 s).
  Duration outboxRetryInterval = const Duration(seconds: 6);

  // Phase 8 — with autoDispose, queued persistence must survive the screen
  // closing: a keep-alive link holds this provider open while rows wait in
  // the outbox and is released the moment the outbox drains. A thread with
  // no pending rows (the common case) is disposable immediately.
  void Function()? _releaseKeepAlive;

  @override
  List<ChatMessage> build() {
    // Phase 7 — re-key on auth changes (AuthSession == by user id, so token
    // refreshes don't rebuild); a new account resets the outbox so the
    // previous account's queue is never flushed into its context.
    final sessionId = ref.watch(authProvider)?.id;
    if (_bootstrappedForSession != sessionId) {
      _bootstrappedForSession = sessionId;
      _bootstrapped = false;
      _outbox.clear();
      _outboxTimer?.cancel();
      _outboxTimer = null;
      _messagePoll?.cancel();
      _messagePoll = null;
    }
    ref.onDispose(() {
      _disposed = true;
      _outboxTimer?.cancel();
      _outboxTimer = null;
      _messagePoll?.cancel();
      _messagePoll = null;
      _flushPendingAfterDispose();
    });
    if (!_bootstrapped) {
      _bootstrapped = true;
      // A build's completion note is written to this thread by the pipeline
      // while the screen is open — a light merge poll picks it up (the
      // greeting/outbox merge rules make repeated polls harmless).
      if (ref.read(chatRepositoryProvider) != null) {
        _messagePoll = Timer.periodic(
          const Duration(seconds: 15),
          (_) {
            if (!_disposed) unawaited(_doBootstrap());
          },
        );
      }
      // Defer past build(): bootstrap's synchronous path (mock mode seeds
      // the greeting with no await in between) touches state, which is
      // illegal while the provider is still building. Real-mode runs
      // suspend at the fetch await first, so only mock mode ever hit this.
      Future<void>.microtask(() => bootstrap());
    }
    return const [];
  }

  /// Pulls persisted messages for this thread. When the thread is brand new
  /// (or the store is offline) the agent greeting is seeded locally — it is
  /// intentionally never persisted.
  Future<void> bootstrap() {
    // Phase 7 — idempotent: the screen's initState AND the build hook both
    // call this on first open; one fetch, one merge (the old double fetch
    // let two merges interleave last-writer-wins).
    return _bootstrapInFlight ??= _doBootstrap();
  }

  Future<void> _doBootstrap() async {
    final repo = ref.read(chatRepositoryProvider);
    if (repo == null) {
      _seedGreeting();
      return;
    }
    try {
      final rows = await repo.listMessages(arg).timeout(
        const Duration(seconds: 5),
      );
      if (_disposed) return; // Phase 7 — disposed mid-fetch
      if (rows.isEmpty) {
        _seedGreeting();
        return;
      }
      final server = [
        for (final row in rows)
          ChatMessage(
            id: row.id,
            role: row.role == 'user' ? ChatRole.user : ChatRole.assistant,
            text: row.content,
            planName: row.planName,
            planSummary: row.planSummary,
            projectId: row.projectId,
            at: row.createdAt,
          ),
      ];
      // Merge, don't clobber: turns sent while this fetch was in flight (and
      // the reply streaming onto them) stay in place. The old overwrite wiped
      // them, they vanished from the thread, then "reordered" back into view
      // once their own insert landed and a later bootstrap restored them.
      if (_disposed) return; // Phase 7 — disposed mid-merge
      final serverIds = {for (final m in server) m.id};
      final local = [
        for (final m in state)
          if (!serverIds.contains(m.id) && !m.id.startsWith(_welcomePrefix)) m,
      ];
      state = [...server, ...local];
    } catch (_) {
      // Phase 7 — a store outage must not look like data loss: keep whatever
      // is on screen (local turns, a previous greeting) instead of reseeding
      // the greeting over real history.
      if (!_disposed && state.isEmpty) _seedGreeting();
    }
  }

  void _seedGreeting() {
    if (state.isNotEmpty) return;
    add(
      ChatMessage(
        id: '$_welcomePrefix$arg',
        role: ChatRole.assistant,
        text: MockChatService.greeting,
        at: DateTime.now(),
      ),
    );
  }

  void _enqueue(_PendingInsert row) {
    _outbox.add(row);
    // Riverpod note: keepAlive() is legal any time while mounted — holding
    // the link keeps this autoDispose entry alive through the flush.
    _releaseKeepAlive ??= ref.keepAlive().close;
    _outboxTimer ??=
        Timer.periodic(outboxRetryInterval, (_) => _flushOutbox());
    // First attempt is immediate: a transient hiccup usually clears within a
    // second, so the 6 s timer stays a backstop rather than the first try.
    unawaited(_flushOutbox());
  }

  Future<void> _flushOutbox() async {
    if (_flushing || _outbox.isEmpty) return;
    final store = ref.read(chatRepositoryProvider);
    if (store == null || _disposed) return;
    _flushing = true;
    try {
      while (_outbox.isNotEmpty && !_disposed) {
        final row = _outbox.first;
        try {
          await store.insertMessage(
            id: row.id,
            chatId: arg,
            role: row.role,
            content: row.content,
            planName: row.planName,
            planSummary: row.planSummary,
            projectId: row.projectId,
          );
          _outbox.removeAt(0);
        } catch (_) {
          break; // still unreachable — retry on the next tick
        }
      }
    } finally {
      _flushing = false;
      if (_outbox.isEmpty) {
        _outboxTimer?.cancel();
        _outboxTimer = null;
        _releaseKeepAlive?.call();
        _releaseKeepAlive = null;
      }
    }
  }

  /// Called from onDispose: the provider is going away with rows still
  /// queued. One last drain attempt, hand-rolled so it never touches the
  /// provider again — if the store is still unreachable the rows are lost
  /// (a restart shows the turn as never-sent; the screen kept its copy).
  void _flushPendingAfterDispose() {
    if (_outbox.isEmpty) return;
    final rows = List<_PendingInsert>.of(_outbox);
    _outbox.clear();
    _releaseKeepAlive = null;
    try {
      final store = ref.read(chatRepositoryProvider);
      if (store == null) return;
      final chatId = arg;
      unawaited(
        () async {
          for (final row in rows) {
            try {
              await store.insertMessage(
                id: row.id,
                chatId: chatId,
                role: row.role,
                content: row.content,
                planName: row.planName,
                planSummary: row.planSummary,
                projectId: row.projectId,
              );
            } catch (_) {
              break; // store still down — nothing further to try
            }
          }
        }(),
      );
    } catch (_) {
      // The element is gone; the rows were already cleared either way.
    }
  }

  void add(ChatMessage message) {
    state = [...state, message];
    // Persist user turns immediately; assistant turns are persisted once at
    // completion (finishStreaming), so streaming churn never hits the DB.
    // The greeting is a fixed intro never worth storing.
    final isUser = message.role == ChatRole.user;
    final isGreeting = message.id.startsWith(_welcomePrefix);
    final store = ref.read(chatRepositoryProvider);
    if (isUser && !isGreeting && store != null) {
      unawaited(
        (() async {
          try {
            await store.insertMessage(
              id: message.id,
              chatId: arg,
              role: 'user',
              content: message.text,
              projectId: message.projectId,
            );
          } catch (_) {
            // Phase 7 — queue for retry instead of losing the turn.
            _enqueue((
              id: message.id,
              role: 'user',
              content: message.text,
              planName: null,
              planSummary: null,
              projectId: message.projectId,
            ));
          }
        })(),
      );
    }
  }

  /// Links a plan message to the build it launched: the bubble becomes a
  /// shortcut to the Apps screen, and the bridge lets the pipeline post its
  /// completion note back into this thread. Best-effort persistence.
  void attachBuild(String messageId, String projectId) {
    substitute(messageId, (m) => m..projectId = projectId);
    final store = ref.read(chatRepositoryProvider);
    if (store == null) return;
    unawaited(
      (() async {
        try {
          await store.linkMessageProject(messageId, projectId);
        } catch (_) {
          // Degrade: the in-memory shortcut still works this session.
        }
      })(),
    );
  }

  void setText(String messageId, String text) =>
      substitute(messageId, (m) => m..text = text);

  void attachPlan(
    String messageId, {
    required String appName,
    required String summary,
  }) => substitute(
    messageId,
    (m) => m
      ..planName = appName
      ..planSummary = summary,
  );

  void finishStreaming(String messageId) {
    final persisted = substitute(
      messageId,
      (m) => m..isStreaming = false,
    );
    ChatMessage? done;
    for (final m in persisted) {
      if (m.id == messageId) {
        done = m;
        break;
      }
    }
    final store = ref.read(chatRepositoryProvider);
    if (done == null || store == null) return;
    final finalReply = done; // final local -> promoted to non-null for closure
    if (finalReply.id.startsWith(_welcomePrefix)) return;
    if (finalReply.text.isEmpty) return;
    unawaited(
      (() async {
        final row = (
          id: finalReply.id,
          role: 'assistant',
          content: finalReply.text,
          planName: finalReply.planName,
          planSummary: finalReply.planSummary,
          projectId: finalReply.projectId,
        );
        try {
          await store.insertMessage(
            id: row.id,
            chatId: arg,
            role: row.role,
            content: row.content,
            planName: row.planName,
            planSummary: row.planSummary,
            projectId: row.projectId,
          );
        } catch (_) {
          // Phase 7 — the outbox retries instead of losing the reply.
          _enqueue(row);
        }
      })(),
    );
  }

  void markActionUsed(String messageId) =>
      substitute(messageId, (m) => m..actionUsed = true);

  List<ChatMessage> substitute(
    String messageId,
    ChatMessage Function(ChatMessage) change,
  ) {
    final result = [
      for (final m in state)
        if (m.id == messageId) change(m) else m,
    ];
    state = result;
    return result;
  }
}

/// Phase 8 — autoDispose family: an unwatched thread no longer pins its
/// whole message history in memory. Pending outbox rows hold a keep-alive
/// link until they are safely written (see [_flushOutbox]).
final messagesProvider =
    NotifierProvider.autoDispose
        .family<MessagesState, List<ChatMessage>, String>(
      MessagesState.new,
    );

String _titleFrom(String message) {
  final trimmed = message.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (trimmed.isEmpty) return 'New chat';
  if (trimmed.length <= 42) return trimmed;
  return '${trimmed.substring(0, 42)}…';
}
