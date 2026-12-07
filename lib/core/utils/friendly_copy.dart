/// User-facing copy boundary.
///
/// Backend detail (worker failures, service errors, agent chatter) is useful
/// for diagnostics but MUST NOT reach the screen: users see plain, friendly
/// language about their apps — never tools, repositories, runners, SDKs,
/// raw statuses or URLs. Keep the substitution tables here so one change
/// covers every surface (failure cards, chat errors, streamed replies).
library;

const _genericFailure =
    'Something went wrong while making your app. Please try again in a moment.';

// Specific backend phrases first — the generic scrub below would otherwise
// turn them into a grammatically odd mishmash.
final _specific = <RegExp, String>{
  RegExp(r'monthly limit reached', caseSensitive: false):
      "You've reached this month's app limit. You can try again next month.",
  RegExp(r'(no usable account|account pool|quarantined)', caseSensitive: false):
      "We couldn't start your build right now — please try again shortly.",
  RegExp(r'(codegen|smoke test|generated code|repair pass|pubspec|main\.dart)',
      caseSensitive: false):
      'We had trouble putting your app together. Please try again.',
  RegExp(r'(rate limit|secondary rate|too many requests)',
      caseSensitive: false):
      "We're a little busy right now — try again in a few minutes.",
  RegExp(r'(timed out|timeout|hung)', caseSensitive: false):
      'Your app took longer than expected — please try again.',
  RegExp(r'(not configured|missing [A-Z_]+)', caseSensitive: false):
      "We're still getting ready — please try again soon.",
  RegExp(r'(network|couldn.t reach|unreachable|connection)',
      caseSensitive: false):
      "We couldn't connect just now — please try again.",
  RegExp(r'(cancelled|canceled)', caseSensitive: false):
      'This build was stopped — please try again.',
  RegExp(r'((apk|build|app) (link|asset) is still syncing)',
      caseSensitive: false):
      'Your app is almost ready — check again in a moment.',
  RegExp(r'(invalid|expired) (or expired )?(session|token)',
      caseSensitive: false):
      'Your session ended — please sign in again.',
};

// Last-resort word substitutions for anything the map above did not catch.
final _scrub = <RegExp, String>{
  RegExp(r'https?://\S+', caseSensitive: false): '',
  RegExp(r'\bGitHub Actions\b', caseSensitive: false): 'our build service',
  RegExp(r'\bGitHub\b|\bgit\b', caseSensitive: false): 'our build service',
  RegExp(r'\bAPK\b', caseSensitive: false): 'install file',
  RegExp(r'\bFlutter\b', caseSensitive: false): 'your app',
  RegExp(r'\bDart\b|\bGradle\b|\bpub\.dev\b', caseSensitive: false): 'tools',
  RegExp(r'\brepositor(?:y|ies)\b|\brepos?\b', caseSensitive: false): 'project',
  RegExp(r'\brunners?\b', caseSensitive: false): 'build',
  RegExp(r'\bfactory\b', caseSensitive: false): 'we',
  RegExp(r'\bedge function\b|\bSupabase\b', caseSensitive: false): 'service',
  RegExp(r'\bdispatch(?:ed|ing)?\b', caseSensitive: false): 'started',
  RegExp(r'\bstatus\s*\d{3}\b|\bHTTP\s*\d{3}\b', caseSensitive: false): '',
  RegExp(r'\bbuild service\b', caseSensitive: false): 'build',
  RegExp(r'\bline\s*\d+\b', caseSensitive: false): '',
};

final _leakCheck = RegExp(
  r'github|gitlab|runner|repository|\brepo\b|flutter|apk|\bdart\b|gradle|'
  r'supabase|codegen|compile|pubspec|webhook|edge function|status\s*\d|'
  r'\bworker\b|\brun log\b|\bstage\b|pipeline|source code',
  caseSensitive: false,
);

String friendlyText(String input) {
  var text = input.trim();
  if (text.isEmpty) return '';
  for (final entry in _specific.entries) {
    if (entry.key.hasMatch(text)) return entry.value;
  }
  for (final entry in _scrub.entries) {
    text = text.replaceAll(entry.key, entry.value);
  }
  // Tidy the seams the substitutions leave behind.
  text = text
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .replaceAll(RegExp(r'\s+—\s*$'), '')
      .replaceAll(RegExp(r'^\s*[—-]\s*'), '')
      .trim();
  if (text.isEmpty || _leakCheck.hasMatch(text)) return _genericFailure;
  return text;
}

/// Streamed agent text: scrub implementation words quietly, with no
/// "something went wrong" fallback (that would corrupt an innocent reply).
String friendlyAgentText(String input) {
  var text = input.trim();
  if (text.isEmpty) return '';
  for (final entry in _scrub.entries) {
    text = text.replaceAll(entry.key, entry.value);
  }
  return text
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .replaceAll('your your', 'your')
      .trim();
}

/// Errors from the build pipeline can arrive verbatim from a backend row.
/// Never show them raw — map to plain language, with a safe fallback.
String friendlyError(String? message) =>
    (message == null || message.trim().isEmpty)
        ? _genericFailure
        : friendlyText(message);
