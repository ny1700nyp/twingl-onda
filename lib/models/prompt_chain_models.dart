/// Data models for the TwinglOnda prompt-chaining (Plan-and-Solve) pipeline.
///
/// Each outline item becomes an [OndaStep] that moves through [StepStatus]
/// as content is streamed, summarized, and finalized.
library;

/// Lifecycle of a single plan step in the chain.
enum StepStatus {
  /// Waiting to start (queued behind earlier steps).
  waiting,

  /// Actively streaming model output into [OndaStep.content].
  generating,

  /// Background summarization / handoff before the next step.
  thinking,

  /// Step finished successfully.
  completed,

  /// Terminal failure state (reserved for real API error handling).
  error,
}

/// One row in the plan: a title from the outline plus generated body text.
///
/// Instances are immutable so updates go through [copyWith], which plays
/// nicely with [ChangeNotifier] controllers that replace entries in a list.
class OndaStep {
  /// Short label from the planner (e.g. "Prep", "Cook").
  final String title;

  /// Accumulated streamed text for this step.
  final String content;

  /// Where this step is in the pipeline.
  final StepStatus status;

  const OndaStep({
    required this.title,
    this.content = '',
    this.status = StepStatus.waiting,
  });

  /// Returns a new step with any provided fields replaced.
  OndaStep copyWith({
    String? title,
    String? content,
    StepStatus? status,
  }) {
    return OndaStep(
      title: title ?? this.title,
      content: content ?? this.content,
      status: status ?? this.status,
    );
  }
}
