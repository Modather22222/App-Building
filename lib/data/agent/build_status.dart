import '../models.dart';

/// Live build context for the chat agent. The app already polls project
/// status for the Apps screen; injecting a compact digest into the history
/// lets the agent answer "is my app ready?" truthfully without any new
/// backend call or edge-function deployment.
///
/// The instruction also keeps the agent's replies free of implementation
/// detail — users talk about their apps, never tools or infrastructure.
String buildStatusDigest(List<AppProject> projects) {
  if (projects.isEmpty) return '';
  final lines = projects.take(5).map((p) {
    final state = p.failed
        ? 'needs another try'
        : p.stage == BuildStage.ready
        ? 'ready to install'
        : 'being made';
    return '- ${p.name}: $state';
  });
  return '[Live status of the user\'s apps — use it for status questions; '
      'never invent a state. Do not propose a new app for a status-only '
      'question. Talk about the person\'s apps in plain, friendly words — '
      'never mention tools, code, repositories, runners, or platform names.]\n'
      '${lines.join('\n')}';
}
