// Phase 9 slice 1 — data-layer seams. Providers now depend on narrow store
// interfaces, so state can be tested without a live Supabase client.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app_building/data/models.dart';
import 'package:app_building/data/profile_repository.dart';
import 'package:app_building/data/providers.dart';

class _Auth extends AuthState {
  @override
  AuthSession? build() =>
      const AuthSession(id: 'u1', name: 'Tester', email: 't@example.dev');
}

class _FakeProfileStore implements ProfileStore {
  @override
  Future<ProfileRow?> fetch() async =>
      const ProfileRow(plan: 'pro', displayName: 'Tester');
}

void main() {
  test('profile state is testable through the injected store seam', () async {
    final c = ProviderContainer(overrides: [
      authProvider.overrideWith(_Auth.new),
      profileRepositoryProvider.overrideWithValue(_FakeProfileStore()),
    ]);
    addTearDown(c.dispose);
    c.read(profileProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.read(profileProvider)?.plan, 'pro');
  });
}
