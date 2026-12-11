// Phase 8 scale-out gates — autoDispose families with outbox keep-alive,
// keyset pagination, lifecycle-aware polling, and the derived lookup
// provider, locked by tests.
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app_building/data/chat_repository.dart';
import 'package:app_building/data/models.dart';
import 'package:app_building/data/project_repository.dart';
import 'package:app_building/data/providers.dart';
import 'package:app_building/features/chats/chats_providers.dart';
import 'package:app_building/features/projects/projects_providers.dart';

const _session = AuthSession(id: 'user-1', name: 'Owner', email: 'o@x.dev');

class _AuthStub extends AuthState {
  _AuthStub(this._session);
  final AuthSession? _session;

  @override
  AuthSession? build() => _session;
}

Future<void> settle([int ms = 20]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PagedList', () {
    test('copyWith preserves paging flags unless overridden', () {
      const page = PagedList<int>([1, 2], hasMore: true, loadingMore: true);
      final grown = page.copyWith(items: [1, 2, 3]);
      expect(grown.items, [1, 2, 3]);
      expect(grown.hasMore, isTrue);
      expect(grown.loadingMore, isTrue);
      expect(page.copyWith(hasMore: false).hasMore, isFalse);
    });
  });

  group('projectByIdProvider', () {
    test('resolves rows and misses cleanly', () async {
      final a = AppProject(
        id: 'a',
        name: 'A',
        summary: '',
        createdAt: DateTime(2026, 11, 1),
      );
      final b = AppProject(
        id: 'b',
        name: 'B',
        summary: '',
        createdAt: DateTime(2026, 11, 2),
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _AuthStub(_session)),
          projectsProvider.overrideWith(
            () => _SeededProjects([b, a]),
          ),
        ],
      );
      addTearDown(container.dispose);
      // Warm the graph: reading builds the provider; the seed lands on a
      // microtask right after.
      container.read(projectsProvider);
      await settle();
      expect(container.read(projectByIdProvider('a'))?.name, 'A');
      expect(container.read(projectByIdProvider('b'))?.name, 'B');
      expect(container.read(projectByIdProvider('zz')), isNull);
    });
  });

  group('messages autoDispose family', () {
    test('unwatched threads dispose and reboot fresh', () async {
      final store = _ToggleStore();
      final container = _messageContainer(store);
      final sub1 = container.listen(messagesProvider('t1'), (_, _) {});
      await settle();
      final n1 = container.read(messagesProvider('t1').notifier);
      expect(container.read(messagesProvider('t1')), isNotEmpty,
          reason: 'the greeting seeds locally on first open');

      sub1.close(); // nobody watches, no pending work -> disposable
      await settle(60);

      final sub2 = container.listen(messagesProvider('t1'), (_, _) {});
      await settle();
      final n2 = container.read(messagesProvider('t1').notifier);
      expect(identical(n1, n2), isFalse,
          reason: 'a disposed entry must reboot fresh, not resurrect state');
      sub2.close();
    });

    test('pending outbox keeps the entry alive until it drains', () async {
      final store = _ToggleStore(); // failing until the test flips it
      final container = _messageContainer(store);
      final sub1 = container.listen(messagesProvider('t2'), (_, _) {});
      await settle();
      final n = container.read(messagesProvider('t2').notifier);
      n.outboxRetryInterval = const Duration(milliseconds: 40);

      n.add(
        ChatMessage(
          id: 'u-1',
          role: ChatRole.user,
          text: 'hello',
          at: DateTime.now(),
        ),
      );
      await settle(150);
      expect(store.insertedIds, isEmpty, reason: 'the store is still down');

      // The user leaves the screen: nothing watches anymore.
      sub1.close();
      await settle(60);

      final stillAlive = container.read(messagesProvider('t2').notifier);
      expect(identical(n, stillAlive), isTrue,
          reason: 'a queued outbox row must hold the autoDispose entry open');

      // The store recovers: the flush drains the row and releases the link.
      store.failInsert = false;
      await settle(250);
      expect(store.insertedIds, ['u-1']);

      // Drained -> nothing holds the entry -> it disposes and reboots fresh.
      await settle(120);
      final sub2 = container.listen(messagesProvider('t2'), (_, _) {});
      await settle();
      final afterDrain = container.read(messagesProvider('t2').notifier);
      expect(identical(n, afterDrain), isFalse,
          reason: 'once the outbox drains the entry must become disposable');
      expect(container.read(messagesProvider('t2')), isNotEmpty,
          reason: 'a rebooted entry re-seeds its greeting');
      sub2.close();
    });
  });

  group('projects pagination', () {
    test('pages with keyset cursors and converges on hasMore', () async {
      final base = DateTime.now();
      final page1 = _projectRows(40, base, 'p1');
      final page2 = _projectRows(25, base.subtract(const Duration(hours: 5)),
          'p2');
      final repo = _FakeProjectRepo([page1, page2]);
      final container = _projectsContainer(repo);
      // Warm the provider: the build kicks off the initial page-1 load.
      container.read(projectsProvider);
      await settle(30);

      final state1 = container.read(projectsProvider);
      expect(state1.items.length, 40);
      expect(state1.hasMore, isTrue);
      expect(state1.loadingMore, isFalse);
      expect(state1.items.first.id, 'p1-00',
          reason: 'newest-first, as the server ordered them');

      expect(
        await container.read(projectsProvider.notifier).loadMore(),
        isTrue,
      );
      final state2 = container.read(projectsProvider);
      expect(state2.items.length, 65);
      expect(state2.hasMore, isFalse, reason: 'page 2 came back short');

      // The keyset cursor is page 1's last (oldest) row, as the repo's
      // `created_at.lt X / and(created_at.eq X, id.lt Y)` filter expects.
      final oldest = _projectOldest(page1);
      expect(repo.cursors[1]?.atUtcIso,
          oldest.createdAt.toUtc().toIso8601String());
      expect(repo.cursors[1]?.lastId, oldest.id);

      // Converged: a further request is a no-op, not another fetch.
      expect(
        await container.read(projectsProvider.notifier).loadMore(),
        isTrue,
      );
      expect(repo.listCalls, 2);
      expect(container.read(projectsProvider).items.length, 65);
    });

    test('retry holds clean stages across a stale server poll', () async {
      final at = DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String();
      final stale = ProjectRow(
        id: 'old-app',
        name: 'Old app',
        prompt: '',
        summary: '',
        status: 'failed',
        stageTimes: {
          'generating': at,
          'generating_done': at,
          'pushing': at,
          'pushing_done': at,
        },
        createdAt: DateTime.parse(at),
        updatedAt: DateTime.parse(at),
      );
      final repo = _StaleRepo(stale);
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(() => _AuthStub(_session)),
        projectRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(c.dispose);
      c.read(projectsProvider);
      await settle(30);
      final before = c.read(projectsProvider).items.first;
      expect(before.failed, isTrue);
      expect(before.stageFinished, isNotEmpty,
          reason: 'the old server row still has completed step markers');

      c.read(projectsProvider.notifier).retry('old-app');
      var after = c.read(projectsProvider).items.first;
      expect(after.stage, BuildStage.generating);
      expect(after.stageFinished, isEmpty);

      // Server still serves the old snapshot: the poll must NOT resurrect
      // generating/pushing as "done" while the retry is in flight.
      c.read(projectsProvider.notifier).debugPollTick();
      await settle(30);
      after = c.read(projectsProvider).items.first;
      expect(after.stage, BuildStage.generating);
      expect(after.stageFinished, isEmpty,
          reason: 'stale done markers must not flash after a retry');

      // Once the server actually reports generating, the row is reabsorbed.
      repo.row = ProjectRow(
        id: 'old-app',
        name: 'Old app',
        prompt: '',
        summary: '',
        status: 'generating',
        stageTimes: {'generating': at},
        createdAt: DateTime.parse(at),
        updatedAt: DateTime.parse(at),
      );
      c.read(projectsProvider.notifier).debugPollTick();
      await settle(30);
      expect(c.read(projectsProvider).items.first.failed, isFalse);
    });

    test('a refused project cannot be retried past the monthly cap', () async {
      final at = DateTime.now().toUtc().toIso8601String();
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(() => _AuthStub(_session)),
        projectRepositoryProvider.overrideWithValue(
          _StaleRepo(
            ProjectRow(
              id: 'refused-app',
              name: 'Refused',
              prompt: '',
              summary: '',
              status: 'failed',
              refused: true,
              error: 'Monthly limit reached',
              stageTimes: const {},
              createdAt: DateTime.parse(at),
              updatedAt: DateTime.parse(at),
            ),
          ),
        ),
      ]);
      addTearDown(c.dispose);
      c.read(projectsProvider);
      await settle(30);
      c.read(projectsProvider.notifier).retry('refused-app');
      final state = c.read(projectsProvider).items.first;
      expect(state.failed, isTrue, reason: 'a refused app stays refused');
      expect(state.error, contains('limit'));
    });

    test('a failed page keeps the loaded list and reports retryable', () async {
      final page1 = _projectRows(40, DateTime.now(), 'p1');
      final repo = _FakeProjectRepo([page1]);
      final container = _projectsContainer(repo);
      container.read(projectsProvider);
      await settle(30);
      repo.failNextPage = true; // only the load-more call fails
      expect(container.read(projectsProvider).hasMore, isTrue);

      expect(
        await container.read(projectsProvider.notifier).loadMore(),
        isFalse,
        reason: 'the cell flips into a tappable retry on false',
      );
      final state = container.read(projectsProvider);
      expect(state.items.length, 40);
      expect(state.loadingMore, isFalse);
      expect(state.hasMore, isTrue, reason: 'retry may help next time');
    });
  });

  group('poll lifecycle awareness', () {
    test('backgrounded ticks skip; resume refreshes on the spot', () async {
      final repo = _FakeProjectRepo([[]]);
      final container = _projectsContainer(repo);
      container.listen(projectsProvider, (_, _) {});
      await settle(30);
      expect(repo.listCalls, 1, reason: 'the initial page-1 load');

      final binding = TestWidgetsFlutterBinding.instance;
      // A real backgrounding walk: paused. (AppLifecycleListener asserts
      // valid transitions — paused is legal straight from null.)
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final beforePause = repo.listCalls;
      container.read(projectsProvider.notifier).debugPollTick();
      await settle(30);
      expect(repo.listCalls, beforePause,
          reason: 'backgrounded ticks must not fetch');

      // Foreground return: the real path is paused → hidden → inactive →
      // resumed; resumed straight from paused trips the listener's
      // transition assert, which the binding dispatch swallows silently.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(50);
      expect(repo.listCalls, greaterThan(beforePause),
          reason: 'returning to the foreground refreshes immediately');

      final afterResume = repo.listCalls;
      container.read(projectsProvider.notifier).debugPollTick();
      await settle(30);
      expect(repo.listCalls, afterResume + 1,
          reason: 'foreground ticks fetch again');
    });
  });

  group('chats pagination', () {
    test('pages with keyset cursors; local creates ride on top', () async {
      final base = DateTime.now();
      final page1 = _chatRows(40, base, 'c1');
      final page2 = _chatRows(
        10,
        base.subtract(const Duration(hours: 5)),
        'c2',
      );
      final repo = _FakeChatRepo([page1, page2]);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _AuthStub(_session)),
          chatRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      // Warm the provider: the build kicks off the initial page-1 load.
      container.read(chatsProvider);
      await settle(30);

      expect(container.read(chatsProvider).items.length, 40);
      expect(container.read(chatsProvider).hasMore, isTrue);

      // An optimistic thread (newest timestamp) rides above page 1…
      final thread = container.read(chatsProvider.notifier).create();
      expect(container.read(chatsProvider).items.first.id, thread.id);

      expect(await container.read(chatsProvider.notifier).loadMore(), isTrue);
      final state = container.read(chatsProvider);
      expect(state.items.length, 51, reason: '40 server + 1 local + 10 deeper');
      expect(state.hasMore, isFalse);
      expect(repo.cursors[1]?.lastId, _chatOldest(page1).id,
          reason: 'cursor strictly after page 1 (local rows never order '
              'older than page 1 in a fresh install)');
    });
  });
}

ProviderContainer _messageContainer(_ToggleStore store) {
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(() => _AuthStub(_session)),
      chatRepositoryProvider.overrideWithValue(store),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

ProviderContainer _projectsContainer(_FakeProjectRepo repo) {
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(() => _AuthStub(_session)),
      projectRepositoryProvider.overrideWithValue(repo),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Injects a fixed project list (derived-lookup tests only — none of the
/// polling or persistence machinery runs).
class _SeededProjects extends ProjectsState {
  _SeededProjects(this._rows);
  final List<AppProject> _rows;

  @override
  PagedList<AppProject> build() {
    Future<void>.microtask(() => state = PagedList<AppProject>(_rows));
    return const PagedList<AppProject>([]);
  }
}

class _FakeProjectRepo extends ProjectRepository {
  _FakeProjectRepo(this.pages);
  final List<List<ProjectRow>> pages;
  bool failNextPage = false;
  int listCalls = 0;
  final List<PageCursor?> cursors = <PageCursor?>[];

  @override
  Future<List<ProjectRow>> listProjects(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async {
    listCalls++;
    cursors.add(olderThan);
    if (failNextPage) {
      failNextPage = false;
      throw ProjectStoreOffline();
    }
    return pages.isEmpty ? <ProjectRow>[] : pages.removeAt(0);
  }
}

class _StaleRepo extends ProjectRepository {
  _StaleRepo(this.row);
  ProjectRow row;

  @override
  Future<List<ProjectRow>> listProjects(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async =>
      [row];
}

class _FakeChatRepo extends ChatRepository {
  _FakeChatRepo(this.pages);
  final List<List<ChatRow>> pages;
  int listCalls = 0;
  final List<PageCursor?> cursors = <PageCursor?>[];

  @override
  Future<List<ChatRow>> listChats(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async {
    listCalls++;
    cursors.add(olderThan);
    return pages.isEmpty ? <ChatRow>[] : pages.removeAt(0);
  }

  @override
  Future<void> insertChat({
    required String id,
    required String userId,
    required String title,
  }) async {}

  @override
  Future<void> renameChat({
    required String id,
    String? title,
    DateTime? updatedAt,
  }) async {}

  @override
  Future<void> touchChat({required String id, DateTime? updatedAt}) async {}

  @override
  Future<void> insertMessage({
    required String id,
    required String chatId,
    required String role,
    required String content,
    String? planName,
    String? planSummary,
    String? projectId,
  }) async {}

  @override
  Future<List<MessageRow>> listMessages(String chatId) async => [];
}

/// Store that succeeds or fails on demand — drives the outbox paths without
/// ever touching Supabase.
class _ToggleStore extends ChatRepository {
  bool failInsert = true;
  final List<String> insertedIds = <String>[];

  @override
  Future<void> insertMessage({
    required String id,
    required String chatId,
    required String role,
    required String content,
    String? planName,
    String? planSummary,
    String? projectId,
  }) async {
    if (failInsert) throw ChatStoreOffline();
    insertedIds.add(id);
  }

  @override
  Future<void> insertChat({
    required String id,
    required String userId,
    required String title,
  }) async {}

  @override
  Future<void> renameChat({
    required String id,
    String? title,
    DateTime? updatedAt,
  }) async {}

  @override
  Future<void> touchChat({required String id, DateTime? updatedAt}) async {}

  @override
  Future<List<ChatRow>> listChats(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async =>
      const [];

  @override
  Future<List<MessageRow>> listMessages(String chatId) async => const [];
}

/// Server-shaped page: rows newest-first, one minute apart.
List<ProjectRow> _projectRows(int count, DateTime newest, String prefix) => [
      for (var i = 0; i < count; i++)
        ProjectRow(
          id: '$prefix-${i.toString().padLeft(2, '0')}',
          name: 'App $i',
          prompt: '',
          summary: '',
          status: 'ready',
          stageTimes: const {},
          createdAt: newest.subtract(Duration(minutes: i)),
          updatedAt: newest.subtract(Duration(minutes: i)),
        ),
    ];

ProjectRow _projectOldest(List<ProjectRow> rows) =>
    rows.reduce((a, b) => a.createdAt.isBefore(b.createdAt) ? a : b);

List<ChatRow> _chatRows(int count, DateTime newest, String prefix) => [
      for (var i = 0; i < count; i++)
        ChatRow(
          id: '$prefix-${i.toString().padLeft(2, '0')}',
          title: 'Chat $i',
          createdAt: newest.subtract(Duration(minutes: i)),
          updatedAt: newest.subtract(Duration(minutes: i)),
        ),
    ];

ChatRow _chatOldest(List<ChatRow> rows) =>
    rows.reduce((a, b) => a.createdAt.isBefore(b.createdAt) ? a : b);
