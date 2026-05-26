import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/prompt_chain_models.dart';
import '../services/on_device_ai/on_device_ai_channel.dart';

/// Plan-and-Solve pipeline: dynamic outline from on-device AI, hybrid prompts with
/// [accumulatedContext], per-step summarization for chaining, then sequential execution.
class OndaChainController extends ChangeNotifier {
  /// User's latest submitted prompt (empty until the first send).
  String currentQuery = '';

  /// True while the pipeline is running (planning + step execution).
  bool isProcessing = false;

  /// Ordered plan steps (outline titles + bodies + statuses).
  List<OndaStep> steps = [];

  /// Rolling summary of prior steps (fed into the next step’s generation prompt).
  String accumulatedContext = '';

  /// JSON from native code describing on-device ML stacks (TFLite, AICore, Core ML, …).
  String deviceEnvironmentReport = '';

  /// Starts (or restarts) the chain with [userQuery] as [currentQuery].
  ///
  /// Clears [accumulatedContext], generates a 3–4 step outline via on-device AI,
  /// refreshes [deviceEnvironmentReport], then runs [_processStep] from index 0.
  void startProcess(String userQuery) {
    unawaited(_startAsync(userQuery));
  }

  Future<void> _startAsync(String userQuery) async {
    final trimmed = userQuery.trim();
    currentQuery = trimmed;
    accumulatedContext = '';
    deviceEnvironmentReport = '';
    steps = [];
    notifyListeners();

    final planPrompt =
        "Analyze the user query: '$trimmed'. Create a 3 to 4 step outline to answer it. Return ONLY a comma-separated list of step titles. No intro, no formatting.";

    String planRaw = '';
    try {
      planRaw = await OnDeviceAiChannel.generateOnDevice(prompt: planPrompt).timeout(
        const Duration(seconds: 90),
        onTimeout: () => '',
      );
    } catch (_) {
      planRaw = '';
    }

    steps = _parsePlanSteps(planRaw);
    isProcessing = true;
    notifyListeners();

    try {
      deviceEnvironmentReport = await OnDeviceAiChannel.getEnvironmentReport();
    } catch (e, st) {
      deviceEnvironmentReport =
          '{"error":"${e.runtimeType}","message":"${e.toString().replaceAll('"', "'")}","stack":"${st.toString().replaceAll('"', "'")}"}';
    }
    notifyListeners();

    await _processStep(0);
  }

  /// Generate → summarize (updates [accumulatedContext]) → complete, then chain.
  Future<void> _processStep(int index) async {
    if (index < 0 || index >= steps.length) {
      _finishPipeline();
      return;
    }

    _setStep(
      index,
      steps[index].copyWith(status: StepStatus.generating, content: ''),
    );

    final streamed = await _simulateStreamingContent(index);
    _setStep(
      index,
      steps[index].copyWith(content: streamed, status: StepStatus.generating),
    );

    _setStep(index, steps[index].copyWith(status: StepStatus.thinking));

    final body = steps[index].content;
    final summary = await _summarizeStepForContext(body);
    accumulatedContext = accumulatedContext.isEmpty
        ? summary
        : '$accumulatedContext | $summary';
    notifyListeners();

    _setStep(index, steps[index].copyWith(status: StepStatus.completed));

    if (index + 1 < steps.length) {
      await _processStep(index + 1);
    } else {
      _finishPipeline();
    }
  }

  Future<String> _summarizeStepForContext(String stepContent) async {
    final safe = stepContent.length > 6000 ? '${stepContent.substring(0, 6000)}…' : stepContent;
    final prompt =
        'Summarize the following text in under 15 words. Focus ONLY on the key facts, entities, or results needed for the next step. Text: $safe';
    try {
      final out = await OnDeviceAiChannel.generateOnDevice(prompt: prompt).timeout(
        const Duration(seconds: 60),
        onTimeout: () => '',
      );
      final t = out.trim();
      if (t.isEmpty || t.startsWith('[[nano_error]]') || t.startsWith('[[apple_error]]')) {
        return _fallbackShortSummary(stepContent);
      }
      return t;
    } catch (_) {
      return _fallbackShortSummary(stepContent);
    }
  }

  /// First ~12 words when the model cannot summarize.
  String _fallbackShortSummary(String text) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(12).join(' ');
    return words.isEmpty ? 'No extractable summary.' : '$words…';
  }

  List<OndaStep> _parsePlanSteps(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty ||
        cleaned.startsWith('[[nano_error]]') ||
        cleaned.startsWith('[[apple_error]]')) {
      return _defaultPlanSteps();
    }
    final parts = cleaned
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return _defaultPlanSteps();
    return parts.map((t) => OndaStep(title: t)).toList();
  }

  List<OndaStep> _defaultPlanSteps() => const [
        OndaStep(title: 'Clarify the question'),
        OndaStep(title: 'Develop the answer'),
        OndaStep(title: 'Verify and conclude'),
      ];

  void _setStep(int index, OndaStep updated) {
    if (index < 0 || index >= steps.length) return;
    steps = List<OndaStep>.from(steps)..[index] = updated;
    notifyListeners();
  }

  void _finishPipeline() {
    if (!isProcessing) return;
    isProcessing = false;
    notifyListeners();
  }

  /// Chunked UI updates; full text comes from on-device models when available.
  Future<String> _simulateStreamingContent(int index) async {
    final full = await _resolveStepText(index);
    const chunkSize = 6;
    final buffer = StringBuffer();

    for (var i = 0; i < full.length; i += chunkSize) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final end = (i + chunkSize > full.length) ? full.length : i + chunkSize;
      buffer.write(full.substring(i, end));
      _setStep(
        index,
        steps[index].copyWith(
          content: buffer.toString(),
          status: StepStatus.generating,
        ),
      );
    }
    return buffer.toString();
  }

  /// Hybrid prompt chaining: goal + [accumulatedContext] + current step title.
  Future<String> _resolveStepText(int index) async {
    final prompt = _buildChainedPrompt(index);
    try {
      final out = await OnDeviceAiChannel.generateOnDevice(prompt: prompt).timeout(
        const Duration(seconds: 90),
        onTimeout: () => '',
      );
      final trimmed = out.trim();
      if (trimmed.isEmpty) return _mockParagraphForStep(index);
      if (trimmed.startsWith('[[nano_error]]') || trimmed.startsWith('[[apple_error]]')) {
        return '$trimmed\n\n--- fallback ---\n${_mockParagraphForStep(index)}';
      }
      return trimmed;
    } catch (_) {
      return _mockParagraphForStep(index);
    }
  }

  String _buildChainedPrompt(int index) {
    final title = steps[index].title;
    final prev = accumulatedContext.trim().isEmpty ? 'None' : accumulatedContext.trim();
    return 'Overall Goal: $currentQuery. \n'
        '    Previous Context: $prev (If accumulatedContext is empty, say \'None\'). \n'
        "    Current Task: Write detailed content for the step '$title' based on the overall goal and previous context.";
  }

  String _mockParagraphForStep(int index) {
    switch (index) {
      case 0:
        return 'Mise en place: wash, peel, and chop vegetables. '
            'Preheat the pan and measure spices so everything is ready '
            'before heat goes on.';
      case 1:
        return 'Sear proteins, bloom aromatics, then simmer until tender. '
            'Taste and adjust salt, acid, and fat until the flavor balances.';
      case 2:
        return 'Rest briefly, plate with height and color contrast, '
            'finish with fresh herbs and a light drizzle of oil.';
      default:
        return 'Step $index placeholder detail text for the mock stream.';
    }
  }

}
