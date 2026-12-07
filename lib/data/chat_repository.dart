import 'models.dart';
import 'supabase_config.dart';

/// Thin, best-effort Supabase-backed chat store.
///
/// Every call degrades on failure: [ChatStoreOffline] is thrown and providers
/// fall back to in-memory behavior instead of breaking the UI. This keeps the
/// white-screen failure philosophy from Phase 1 ("never brick the app").
class ChatStoreOffline implements Exception {}

class ChatRepository {
  const ChatRepository();

  Future<void> insertChat({
    required String id,
    required String userId,
    required String title,
  }) async {
    try {
      await SupabaseConfig.client.from('chats').insert({
        'id': id,
        'user_id': userId,
        'title': title,
      });
    } catch (_) {
      throw ChatStoreOffline();
    }
  }

  Future<void> renameChat({
    required String id,
    String? title,
    DateTime? updatedAt,
  }) => _touch(id, title: title, updatedAt: updatedAt);

  Future<void> touchChat({required String id, DateTime? updatedAt}) =>
      _touch(id, updatedAt: updatedAt);

  Future<void> _touch(String id, {String? title, DateTime? updatedAt}) async {
    try {
      final patch = <String, Object?>{
        'title': ?title,
        'updated_at': ?updatedAt?.toIso8601String(),
      };
      if (patch.isEmpty) return;
      await SupabaseConfig.client.from('chats').update(patch).eq('id', id);
    } catch (_) {
      throw ChatStoreOffline();
    }
  }

  Future<void> insertMessage({
    required String id,
    required String chatId,
    required String role,
    required String content,
    String? planName,
    String? planSummary,
    String? projectId,
  }) async {
    try {
      await SupabaseConfig.client.from('messages').insert({
        'id': id,
        'chat_id': chatId,
        'role': role,
        'content': content,
        'plan_name': ?planName,
        'plan_summary': ?planSummary,
        'project_id': ?projectId,
      });
    } catch (_) {
      throw ChatStoreOffline();
    }
  }

  /// Best-effort link of a plan message to the build it launched. A failed
  /// write only loses the cross-screen shortcut for that message — the chat
  /// keeps working from memory.
  Future<void> linkMessageProject(String messageId, String projectId) async {
    try {
      await SupabaseConfig.client
          .from('messages')
          .update({'project_id': projectId})
          .eq('id', messageId);
    } catch (_) {
      throw ChatStoreOffline();
    }
  }

  /// Chats newest-first, as the list screen renders them, one page at a
  /// time (Phase 8). Keyset pagination on (created_at, id) — mirrors
  /// [ProjectRepository.listProjects]; ties resolved identically.
  Future<List<ChatRow>> listChats(
    String userId, {
    int limit = 40,
    PageCursor? olderThan,
  }) async {
    try {
      final query = SupabaseConfig.client.from('chats').select();
      if (olderThan != null) {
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
          ChatRow(
            id: r['id'] as String,
            title: r['title'] as String,
            createdAt: DateTime.parse(r['created_at'] as String),
            updatedAt: DateTime.parse(r['updated_at'] as String),
          ),
      ];
    } catch (_) {
      throw ChatStoreOffline();
    }
  }

  /// Messages oldest-first, as the conversation renders them.
  Future<List<MessageRow>> listMessages(String chatId) async {
    try {
      final rows = await SupabaseConfig.client
          .from('messages')
          .select()
          .eq('chat_id', chatId)
          .order('created_at', ascending: true)
          // Stable tie-break: created_at ties (same-microsecond inserts) must
          // not flap between fetches — id ordering is deterministic even when
          // it isn't chronological.
          .order('id', ascending: true);
      return [
        for (final r in rows as List)
          MessageRow(
            id: r['id'] as String,
            role: r['role'] as String,
            content: r['content'] as String,
            planName: r['plan_name'] as String?,
            planSummary: r['plan_summary'] as String?,
            projectId: r['project_id'] as String?,
            createdAt: DateTime.parse(r['created_at'] as String),
          ),
      ];
    } catch (_) {
      throw ChatStoreOffline();
    }
  }
}

class ChatRow {
  const ChatRow({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class MessageRow {
  const MessageRow({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
    this.planName,
    this.planSummary,
    this.projectId,
  });

  final String id;
  final String role;
  final String content;
  final String? planName;
  final String? planSummary;
  final String? projectId;
  final DateTime createdAt;
}
