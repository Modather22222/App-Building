import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/tokens.dart';
import '../../core/theme/ui.dart';
import '../../core/utils/friendly_copy.dart';
import '../../core/utils/ids.dart';
import '../../data/agent/agent_chat_service.dart';
import '../../data/agent/build_status.dart';
import '../../data/mock/mock_chat_service.dart';
import '../../data/models.dart';
import '../../data/supabase_config.dart';
import '../projects/projects_providers.dart';
import 'chats_providers.dart';

part 'chat_bubbles_part.dart';
part 'chat_composer_part.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.threadId, this.sourceProjectId});

  final String threadId;

  /// Set when the user tapped "Change this app": the agent gets the current
  /// app's scope and the resulting build is linked as a new version.
  final String? sourceProjectId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  StreamSubscription<ReplyChunk>? _sub;
  String? _streamingReplyId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Messages load persisted turns; a brand-new (or offline) thread gets
      // the agent greeting seeded locally — never persisted.
      unawaited(
        ref
            .read(messagesProvider(widget.threadId).notifier)
            .bootstrap(),
      );
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  MessagesState get _messages =>
      ref.read(messagesProvider(widget.threadId).notifier);

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    _controller.clear();
    setState(() {});

    ref
        .read(chatsProvider.notifier)
        .renameFromFirstMessage(widget.threadId, text);
    ref.read(chatsProvider.notifier).touch(widget.threadId);

    _messages.add(
      ChatMessage(
        id: newId('u'),
        role: ChatRole.user,
        text: text,
        at: DateTime.now(),
      ),
    );
    HapticFeedback.selectionClick();
    _requestReply(text);
  }

  /// Re-asks the last user turn without adding another message — useful when
  /// a reply is cut short or the user wants another take.
  void _regenerate() {
    ChatMessage? lastUser;
    for (final m in ref.read(messagesProvider(widget.threadId))) {
      if (m.role == ChatRole.user) lastUser = m;
    }
    if (lastUser == null) return;
    HapticFeedback.selectionClick();
    _requestReply(lastUser.text);
  }

  void _requestReply(String prompt) {
    // Finish a previous in-flight reply so bubbles never keep blinking.
    if (_streamingReplyId != null) {
      _messages.finishStreaming(_streamingReplyId!);
      _sub?.cancel();
    }

    final replyId = newId('a');
    _streamingReplyId = replyId;
    _messages.add(
      ChatMessage(
        id: replyId,
        role: ChatRole.assistant,
        text: '',
        at: DateTime.now(),
        isStreaming: true,
      ),
    );

    // History for the real agent: the live app-status digest first, then
    // every visible turn (the user's question stays last).
    final statusContext = buildStatusDigest(ref.read(projectsProvider).items);
    final source = widget.sourceProjectId == null
        ? null
        : ref.read(projectByIdProvider(widget.sourceProjectId!));
    final history = <AgentTurn>[
      if (statusContext.isNotEmpty) AgentTurn('user', statusContext),
      if (source != null)
        AgentTurn(
          'user',
          '[The user is changing an existing app: ${source.name}. '
          'Its original request was: ${source.prompt}. Keep the same core '
          'purpose and fold the requested changes into a fresh plan.]',
        ),
      for (final m in ref.read(messagesProvider(widget.threadId)))
        if (m.id != replyId && !m.id.startsWith('welcome-'))
          AgentTurn(
            m.role == ChatRole.user ? 'user' : 'assistant',
            m.text,
          ),
    ];

    final stream = SupabaseConfig.enabled
        ? AgentChatService.reply(history: history)
        : MockChatService.reply(prompt);

    _sub = stream.listen(
      (chunk) {
        switch (chunk) {
          case TextChunk(:final text):
            _messages.setText(replyId, friendlyAgentText(text));
          case PlanChunk(:final appName, :final summary):
            _messages.attachPlan(replyId, appName: appName, summary: summary);
        }
      },
      onDone: () {
        _messages.finishStreaming(replyId);
        _streamingReplyId = null;
      },
      onError: (Object error) {
        _messages.setText(
          replyId,
          friendlyError(
            error is AgentChatException ? error.message : error.toString(),
          ),
        );
        _messages.finishStreaming(replyId);
        _streamingReplyId = null;
      },
    );
  }

  void _startBuild(ChatMessage message) {
    if (message.planName == null || message.actionUsed) return;
    HapticFeedback.mediumImpact();
    // The build prompt is the user request that produced this plan — find the
    // nearest preceding user turn so the factory generates what was asked.
    String prompt = '';
    for (final m in ref.read(messagesProvider(widget.threadId)).reversed) {
      if (m.role == ChatRole.user) {
        prompt = m.text;
        break;
      }
    }
    final source = widget.sourceProjectId == null
        ? null
        : ref.read(projectByIdProvider(widget.sourceProjectId!));
    final buildPrompt = source == null
        ? prompt
        : 'Starting from the existing app "${source.name}" '
            '(original request: ${source.prompt}). Update it as follows: $prompt';
    final projectId = ref
        .read(projectsProvider.notifier)
        .create(
          name: message.planName!,
          summary: message.planSummary ?? '',
          prompt: buildPrompt,
          chatId: widget.threadId,
          parentProjectId: source?.id,
        );
    _messages.markActionUsed(message.id);
    _messages.attachBuild(message.id, projectId);
    context.push('/project/$projectId');
  }

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(messagesProvider(widget.threadId));
    ChatThread? thread;
    for (final t in ref.watch(chatsProvider).items) {
      if (t.id == widget.threadId) {
        thread = t;
        break;
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(thread?.title ?? 'New chat')),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? _SuggestionPane(
                    onPick: (prompt) {
                      _controller.text = prompt;
                      _send();
                    },
                  )
                : _MessageList(
                    messages: messages,
                    onStartBuild: _startBuild,
                    onRegenerate: _regenerate,
                  ),
          ),
          _Composer(
            controller: _controller,
            focusNode: _focusNode,
            onSend: () => _send(),
          ),
        ],
      ),
    );
  }
}

