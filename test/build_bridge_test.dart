// Phase 8 chat<->apps bridge gates: a fresh build is visible on its detail
// screen immediately, the agent gets live status context, and user-facing
// copy never leaks implementation detail.
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app_building/app.dart';
import 'package:app_building/core/router.dart';
import 'package:app_building/core/utils/friendly_copy.dart';
import 'package:app_building/data/agent/build_status.dart';
import 'package:app_building/data/chat_repository.dart';
import 'package:app_building/data/models.dart';
import 'package:app_building/data/project_repository.dart';
import 'package:app_building/data/providers.dart';
import 'package:app_building/features/chats/chat_screen.dart';
import 'package:app_building/features/chats/chats_providers.dart';
import 'package:app_building/features/projects/projects_providers.dart';

class _RecordingRepo extends ProjectRepository {
  String? parentProjectId;
  String? chatId;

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
    this.chatId = chatId;
    this.parentProjectId = parentProjectId;
  }
}

class _Auth extends AuthState {
  @override
  AuthSession? build() =>
      const AuthSession(id: 'u1', name: 'N', email: 'e@x.dev');
}

class _Repo extends ProjectRepository {
  @override
  Future<List<ProjectRow>> listProjects(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async =>
      const [];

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
  }) async {}
}

class _ChatStore extends ChatRepository {
  final List<(String, String)> links = [];
  List<MessageRow> rows = const [];

  @override
  Future<void> linkMessageProject(String messageId, String projectId) async {
    links.add((messageId, projectId));
  }

  @override
  Future<List<MessageRow>> listMessages(String chatId) async => rows;
}

final _backendMessages = <String>[
  'codegen step failed (see log above)',
  'The build hit GitHub\u0027s rate limiter — retry in a few minutes.',
  'The build runs on GitHub Actions in the shared build repo.',
  'worker step failed at line 412 (see this run log)',
  'The factory is not configured yet (missing FACTORY_DISPATCH_TOKEN)',
  'Monthly limit reached — 3 projects per month on Free.',
  'Build service returned status 503.',
  'See https://github.com/o/r/releases/download/x/app-release.apk',
];

final _leak = RegExp(
  r'github|runner|repo|flutter|\bapk\b|\bdart\b|gradle|supabase|codegen|'
  r'worker|status\s*\d|dispatch|factory|https?://',
  caseSensitive: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('friendly copy', () {
    for (final raw in _backendMessages) {
      test('sanitizes: ${raw.substring(0, 24)}', () {
        final clean = friendlyError(raw);
        expect(clean, isNotEmpty);
        expect(_leak.hasMatch(clean), isFalse,
            reason: 'backend detail leaked into: "$clean"');
      });
    }

    test('agent chatter is scrubbed without turning into an error', () {
      final clean = friendlyAgentText(
        "I'll build your Flutter app and push it to GitHub.",
      );
      expect(clean, contains('app'));
      expect(_leak.hasMatch(clean), isFalse);
      expect(clean, isNot(contains('Something went wrong')));
    });
  });

  group('build status context', () {
    test('reports real states and asks for plain language', () {
      final digest = buildStatusDigest([
        AppProject(
          id: 'a',
          name: 'Tip App',
          summary: '',
          createdAt: DateTime(2026),
          stage: BuildStage.ready,
        ),
        AppProject(
          id: 'b',
          name: 'Notes',
          summary: '',
          createdAt: DateTime(2026),
          failed: true,
        ),
      ]);
      expect(digest, contains('Tip App: ready to install'));
      expect(digest, contains('Notes: needs another try'));
      expect(digest, contains('plain, friendly words'));
      expect(buildStatusDigest(const []), isEmpty);
    });
  });

  group('chat <-> apps link', () {
    test('attachBuild links the plan message and persists best-effort',
        () async {
      final store = _ChatStore();
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        chatRepositoryProvider.overrideWithValue(store),
      ]);
      addTearDown(c.dispose);
      final sub = c.listen(messagesProvider('chat-1'), (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final notifier = c.read(messagesProvider('chat-1').notifier);
      final text = ChatMessage(
        id: 'm1',
        role: ChatRole.assistant,
        text: 'plan',
        at: DateTime.now(),
        planName: 'Tip App',
      );
      notifier.add(text);
      notifier.attachBuild('m1', 'proj-1');
      expect(
        c.read(messagesProvider('chat-1')).firstWhere((m) => m.id == 'm1').projectId,
        'proj-1',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.links, contains(('m1', 'proj-1')));
      sub.close();
    });

    test('completion note from a build reaches thread history', () async {
      final store = _ChatStore()
        ..rows = [
          MessageRow(
            id: 'build-ok-p1',
            role: 'assistant',
            content: 'Your app Tip App is ready! Open your Apps to install it.',
            createdAt: DateTime(2026, 12, 7),
            projectId: 'p1',
          ),
        ];
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        chatRepositoryProvider.overrideWithValue(store),
      ]);
      addTearDown(c.dispose);
      final sub = c.listen(messagesProvider('chat-1'), (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final messages = c.read(messagesProvider('chat-1'));
      final note = messages.firstWhere((m) => m.id == 'build-ok-p1');
      expect(note.projectId, 'p1');
      expect(note.text, contains('ready'));
      sub.close();
    });

    test('an edit builds a linked new version in the same chat', () {
      final repo = _RecordingRepo();
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        projectRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(c.dispose);
      c.read(projectsProvider.notifier).create(
            name: 'Newer app',
            summary: 's',
            chatId: 'chat-1',
            parentProjectId: 'proj-old',
          );
      expect(repo.parentProjectId, 'proj-old');
      expect(repo.chatId, 'chat-1');
    });

    testWidgets('source project survives chat route', (tester) async {
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
      ]);
      final router = GoRouter(
        initialLocation: '/chat/chat-1?source=proj-old',
        routes: [
          GoRoute(
            path: '/chat/:id',
            builder: (_, state) => ChatScreen(
              threadId: state.pathParameters['id']!,
              sourceProjectId: state.uri.queryParameters['source'],
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final screen = tester.widget<ChatScreen>(find.byType(ChatScreen));
      expect(screen.sourceProjectId, 'proj-old');
      c.dispose();
    });

    testWidgets('assistant replies render as Markdown with actions',
        (tester) async {
      final store = _ChatStore()
        ..rows = [
          MessageRow(
            id: 'md-1',
            role: 'assistant',
            content: '**Bold idea** and `a hint`',
            createdAt: DateTime(2026, 12, 11),
          ),
        ];
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        chatRepositoryProvider.overrideWithValue(store),
      ]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: ChatScreen(threadId: 'chat-md')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(MarkdownBody), findsWidgets);
      expect(find.text('Copy'), findsWidgets);
      expect(find.text('Try again'), findsWidgets);
      c.dispose();
    });

    test('project visible via derived provider immediately after create', () {
      final c = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        projectRepositoryProvider.overrideWithValue(_Repo()),
      ]);
      addTearDown(c.dispose);
      final id = c.read(projectsProvider.notifier).create(
            name: 'Tip App',
            summary: 's',
            chatId: 'chat-1',
          );
      expect(c.read(projectByIdProvider(id)), isNotNull);
    });

    testWidgets('real shell: detail screen shows a just-started build',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_Auth.new),
        projectRepositoryProvider.overrideWithValue(_Repo()),
      ]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const AppBuildingApp(),
        ),
      );
      final router = c.read(appRouterProvider);
      router.go('/chats');
      await tester.pump();
      final id = c.read(projectsProvider.notifier).create(
            name: 'Tip App',
            summary: 's',
            chatId: 'chat-1',
          );
      router.push('/project/$id');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Getting your app ready'), findsNothing);
      expect(find.text('Tip App'), findsWidgets);
      c.dispose();
    });
    testWidgets('missing project shows a shimmer, not a dead-end', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_Auth.new),
        projectRepositoryProvider.overrideWithValue(_Repo()),
      ]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const AppBuildingApp(),
        ),
      );
      final router = c.read(appRouterProvider);
      router.go('/project/not-created-yet');
      await tester.pump();
      expect(find.text('Getting your app ready'), findsOneWidget);
      expect(find.text('This app no longer exists.'), findsNothing);
      c.dispose();
    });
  });
}
