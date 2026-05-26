import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../controllers/onda_chain_controller.dart';
import '../models/prompt_chain_models.dart';

/// Main chat UI for TwinglOnda: empty-state composer vs. chained step transcript.
class OndaChatScreen extends StatefulWidget {
  const OndaChatScreen({
    super.key,
    required this.controller,
  });

  final OndaChainController controller;

  @override
  State<OndaChatScreen> createState() => _OndaChatScreenState();
}

class _OndaChatScreenState extends State<OndaChatScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _initialPromptController = TextEditingController();
  final TextEditingController _bottomPromptController = TextEditingController();

  /// When true, new AI content keeps the list pinned to the latest line.
  /// User drags away from the bottom → false until they scroll back within tolerance.
  bool _followTail = true;

  /// Skips treating [ScrollEndNotification] as user intent while we jump programmatically.
  bool _programmaticJump = false;

  /// At most one tail scroll per frame (streaming triggers many rebuilds).
  bool _tailScrollScheduled = false;

  static const double _kTailPinTolerance = 56;

  OndaChainController get _c => widget.controller;

  @override
  void dispose() {
    _scrollController.dispose();
    _initialPromptController.dispose();
    _bottomPromptController.dispose();
    super.dispose();
  }

  bool _isPinnedToBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return true;
    return pos.maxScrollExtent - pos.pixels <= _kTailPinTolerance;
  }

  void _syncFollowTailFromUserScroll() {
    if (!_scrollController.hasClients) return;
    final pinned = _isPinnedToBottom();
    if (pinned == _followTail) return;
    setState(() => _followTail = pinned);
  }

  bool _handleScrollNotification(ScrollNotification n) {
    if (_programmaticJump) return false;
    if (n is ScrollUpdateNotification) {
      final userDrag = n.dragDetails != null;
      final delta = n.scrollDelta;
      final wheelOrTrackpad = delta != null && delta != 0.0;
      if (userDrag || wheelOrTrackpad) {
        _syncFollowTailFromUserScroll();
      }
    } else if (n is ScrollEndNotification) {
      _syncFollowTailFromUserScroll();
    }
    return false;
  }

  void _scheduleTailScrollIfFollowing() {
    if (!_followTail || _c.currentQuery.isEmpty) return;
    if (_tailScrollScheduled) return;
    _tailScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tailScrollScheduled = false;
      if (!mounted || !_followTail || _c.currentQuery.isEmpty) return;
      if (!_scrollController.hasClients) return;
      final pos = _scrollController.position;
      if (!pos.hasContentDimensions) return;
      final max = pos.maxScrollExtent;
      if ((pos.pixels - max).abs() < 0.5) return;
      _programmaticJump = true;
      _scrollController.jumpTo(max);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _programmaticJump = false;
      });
    });
  }

  void _submitInitial() {
    final text = _initialPromptController.text.trim();
    if (text.isEmpty) return;
    setState(() => _followTail = true);
    _c.startProcess(text);
    _initialPromptController.clear();
  }

  void _submitBottom() {
    final text = _bottomPromptController.text.trim();
    if (text.isEmpty || _c.isProcessing) return;
    setState(() => _followTail = true);
    _c.startProcess(text);
    _bottomPromptController.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TwinglOnda'),
      ),
      body: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          if (_c.currentQuery.isNotEmpty) {
            _scheduleTailScrollIfFollowing();
          }
          if (_c.currentQuery.isEmpty) {
            return _InitialPromptLayout(
              controller: _initialPromptController,
              onSubmit: _submitInitial,
            );
          }
          return Column(
            children: [
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    itemCount: _c.steps.length,
                    itemBuilder: (context, index) {
                      final step = _c.steps[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 20),
                        child: _StepBubble(step: step),
                      );
                    },
                  ),
                ),
              ),
              _BottomComposer(
                controller: _bottomPromptController,
                enabled: !_c.isProcessing,
                onSend: _submitBottom,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InitialPromptLayout extends StatelessWidget {
  const _InitialPromptLayout({
    required this.controller,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'What would you like to cook up?',
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              TextField(
                controller: controller,
                minLines: 4,
                maxLines: 8,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: 'Describe your task or question…',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  contentPadding: const EdgeInsets.all(20),
                ),
                onSubmitted: (_) => onSubmit(),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onSubmit,
                icon: const Icon(Icons.send_rounded),
                label: const Text('Start chain'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Removes the first `**...**` span when it sits at the very top of the body
/// (models often repeat the step as a bold line). Incomplete `**` has no
/// closing pair yet → returns [content] unchanged so streaming stays stable.
String _stripLeadingBoldHeadline(String content) {
  if (content.isEmpty) return content;
  var i = 0;
  while (i < content.length) {
    final c = content.codeUnitAt(i);
    if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d) {
      i++;
      continue;
    }
    break;
  }
  if (i + 2 > content.length || content.substring(i, i + 2) != '**') {
    return content;
  }
  final close = content.indexOf('**', i + 2);
  if (close < 0) return content;
  var after = content.substring(close + 2);
  var j = 0;
  while (j < after.length) {
    final c = after.codeUnitAt(j);
    if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d) {
      j++;
      continue;
    }
    break;
  }
  return after.substring(j);
}

/// Balances a trailing unclosed `**` while tokens stream in, so the markdown
/// parser does not treat the rest of the message as bold.
String _markdownDataForStep(OndaStep step) {
  final raw = _stripLeadingBoldHeadline(step.content);
  if (raw.isEmpty) return raw;
  final streaming = step.status == StepStatus.generating;
  if (!streaming) return raw;
  var out = raw;
  final doubleStars = RegExp(r'\*\*').allMatches(out).length;
  if (doubleStars.isOdd) {
    out = '$out**';
  }
  return out;
}

MarkdownStyleSheet _ondaChatMarkdownStyle(ThemeData theme) {
  final cs = theme.colorScheme;
  final body = theme.textTheme.bodyLarge ?? theme.textTheme.bodyMedium!;
  return MarkdownStyleSheet.fromTheme(theme).copyWith(
    p: body.copyWith(color: cs.onSurface, height: 1.35),
    pPadding: EdgeInsets.zero,
    strong: body.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface),
    em: body.copyWith(fontStyle: FontStyle.italic, color: cs.onSurface),
    a: body.copyWith(
      color: cs.primary,
      decoration: TextDecoration.underline,
      decorationColor: cs.primary,
    ),
    h1: theme.textTheme.titleLarge?.copyWith(color: cs.onSurface),
    h2: theme.textTheme.titleMedium?.copyWith(
      color: cs.onSurface,
      fontWeight: FontWeight.w600,
    ),
    h3: theme.textTheme.titleSmall?.copyWith(
      color: cs.onSurface,
      fontWeight: FontWeight.w600,
    ),
    h4: body.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface),
    h5: body.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface),
    h6: body.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface),
    code: body.copyWith(
      fontFamily: 'monospace',
      fontSize: (body.fontSize ?? 14) * 0.92,
      color: cs.onSurface,
      backgroundColor: cs.surfaceContainerHighest.withValues(alpha: 0.55),
    ),
    blockquote: body.copyWith(color: cs.onSurfaceVariant),
    listBullet: body.copyWith(color: cs.onSurface),
    tableBorder: TableBorder.all(color: cs.outlineVariant, width: 0.5),
  );
}

class _StepBubble extends StatelessWidget {
  const _StepBubble({required this.step});

  final OndaStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showEllipsis = step.content.isEmpty && step.status == StepStatus.generating;
    final mdData = _markdownDataForStep(step);
    final mdStyle = _ondaChatMarkdownStyle(theme);

    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            step.title,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: showEllipsis
                  ? Text('…', style: theme.textTheme.bodyLarge)
                  : MarkdownBody(
                      data: mdData,
                      selectable: true,
                      styleSheet: mdStyle,
                      softLineBreak: true,
                    ),
            ),
          ),
          if (step.status == StepStatus.thinking) ...[
            const SizedBox(height: 8),
            Text(
              'Thinking…',
              style: theme.textTheme.bodySmall?.copyWith(
                fontStyle: FontStyle.italic,
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.85),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BottomComposer extends StatelessWidget {
  const _BottomComposer({
    required this.controller,
    required this.enabled,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  enabled: enabled,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: 'Next prompt…',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: enabled ? onSend : null,
                icon: const Icon(Icons.send_rounded),
                tooltip: 'Send',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
