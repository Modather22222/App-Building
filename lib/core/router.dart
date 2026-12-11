import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/models.dart';
import '../data/providers.dart';
import '../features/shell/home_shell.dart';
import 'typed_routes.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  // Phase 7 — ONE GoRouter for the app's lifetime. The old provider watched
  // auth/onboarding directly and rebuilt the whole router on every auth
  // event (including token refreshes), resetting the navigation stack
  // mid-flow. State changes now drive `refreshListenable`, and `redirect`
  // reads the mirrored notifiers.
  final onboarded = ValueNotifier<bool>(ref.read(onboardingProvider));
  final session = ValueNotifier<AuthSession?>(ref.read(authProvider));
  ref
    ..listen(onboardingProvider, (_, bool v) => onboarded.value = v)
    ..listen(authProvider, (_, AuthSession? v) => session.value = v);

  final router = GoRouter(
    initialLocation: '/chats',
    refreshListenable: Listenable.merge([onboarded, session]),
    redirect: (context, state) {
      final path = state.uri.path;
      if (!onboarded.value) {
        return path == '/onboarding' ? null : '/onboarding';
      }
      if (path == '/onboarding') return '/chats';
      if (session.value == null) return path == '/auth' ? null : '/auth';
      if (path == '/auth') return '/chats';
      return null;
    },
    routes: [
      $onboardingRoute,
      $authRoute,
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => HomeShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [$chatsRoute, $chatRoute]),
          StatefulShellBranch(routes: [$appsRoute, $projectRoute]),
          StatefulShellBranch(routes: [$profileRoute]),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    onboarded.dispose();
    session.dispose();
  });
  return router;
});
