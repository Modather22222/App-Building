import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/auth_screen.dart';
import '../features/chats/chat_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/projects/project_detail_screen.dart';
import '../features/projects/projects_screen.dart';

part 'typed_routes.g.dart';

// Phase 9.3 — compile-time route definitions. Shell branches are assembled
// manually in router.dart; the leaf routes below are generated, so a typo in
// a path or a missing constructor argument becomes a build error.
@TypedGoRoute<OnboardingRoute>(path: '/onboarding')
class OnboardingRoute extends GoRouteData with $OnboardingRoute {
  @override
  Widget build(BuildContext context, GoRouterState state) =>
      const OnboardingScreen();
}

@TypedGoRoute<AuthRoute>(path: '/auth')
class AuthRoute extends GoRouteData with $AuthRoute {
  @override
  Widget build(BuildContext context, GoRouterState state) => const AuthScreen();
}

@TypedGoRoute<ChatsRoute>(path: '/chats')
class ChatsRoute extends GoRouteData with $ChatsRoute {
  @override
  Widget build(BuildContext context, GoRouterState state) => const ChatsScreen();
}

@TypedGoRoute<ChatRoute>(path: '/chat/:id')
class ChatRoute extends GoRouteData with $ChatRoute {
  ChatRoute({required this.id, this.source});
  final String id;
  final String? source;

  @override
  Widget build(BuildContext context, GoRouterState state) => ChatScreen(
        threadId: id,
        sourceProjectId: source,
      );
}

@TypedGoRoute<AppsRoute>(path: '/apps')
class AppsRoute extends GoRouteData with $AppsRoute {
  @override
  Widget build(BuildContext context, GoRouterState state) =>
      const ProjectsScreen();
}

@TypedGoRoute<ProjectRoute>(path: '/project/:id')
class ProjectRoute extends GoRouteData with $ProjectRoute {
  ProjectRoute({required this.id});
  final String id;

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      ProjectDetailScreen(projectId: id);
}

@TypedGoRoute<ProfileRoute>(path: '/profile')
class ProfileRoute extends GoRouteData with $ProfileRoute {
  @override
  Widget build(BuildContext context, GoRouterState state) =>
      const ProfileScreen();
}
