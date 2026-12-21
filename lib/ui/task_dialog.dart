import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Thrown inside a task to stop it with a plain message for the user.
class TaskFailure implements Exception {
  final String message;
  final String? details;
  TaskFailure(this.message, {this.details});
  @override
  String toString() => message;
}

enum _Outcome { running, success, warning, failure }

/// Drives the blocking task dialog: which step runs, its progress, the end.
class TaskController extends ChangeNotifier {
  /// True while any blocking task runs (other actions, like installing an
  /// update from a toast, wait for it).
  static bool busy = false;

  /// Outcome of the last finished task (true = it worked), for the mascot.
  static final lastResult = ValueNotifier<bool?>(null);

  /// Headline of the last finished task, for the mascot's bubble.
  static String lastHeadline = '';

  /// What the running task does right now, short enough for the mascot's
  /// bubble ("Zipping! 40%"). Null when no blocking task runs.
  static final live = ValueNotifier<String?>(null);

  /// Step names as the penguin says them.
  static const _says = {
    'Collect the files': 'Gathering your files!',
    'Compress the backup': 'Zipping!',
    'Connect to Google Drive': 'Connecting to Google Drive!',
    'Upload': 'Uploading!',
    'Check the save on Google Drive': 'Double-checking the save!',
    'Download from Google Drive': 'Downloading!',
    'Restore the files into WoW': 'Restoring your files!',
  };

  void _publish() {
    if (_outcome != _Outcome.running || _current < 0 || _current >= steps.length) {
      return;
    }
    final step = steps[_current];
    final say = _says[step] ?? '$step...';
    final p = _progress;
    live.value = p != null && p > 0 && p < 1 ? '$say ${(p * 100).round()}%' : say;
  }

  final String title;
  final List<String> steps;
  int _current = -1;
  double? _progress;
  String _detail = '';
  _Outcome _outcome = _Outcome.running;
  String _headline = '';
  List<String> _lines = const [];
  String? _errorDetails;

  TaskController(this.title, this.steps);

  int get currentStep => _current;

  /// Starts step [index] (0-based). Earlier steps show as done.
  void step(int index, {String detail = '', double? progress}) {
    _current = index;
    _detail = detail;
    _progress = progress;
    _publish();
    notifyListeners();
  }

  /// Progress 0..1 of the current step (null = unknown, moving bar).
  void progress(double? value, {String? detail}) {
    _progress = value?.clamp(0.0, 1.0);
    if (detail != null) _detail = detail;
    _publish();
    notifyListeners();
  }

  void succeed(
    String headline, {
    List<String> lines = const [],
    bool warning = false,
  }) {
    _outcome = warning ? _Outcome.warning : _Outcome.success;
    _headline = headline;
    lastHeadline = headline;
    live.value = null;
    lastResult.value = null; // so two wins in a row both notify
    lastResult.value = true;
    _lines = lines;
    _current = steps.length;
    notifyListeners();
  }

  void fail(String message, {String? details}) {
    _outcome = _Outcome.failure;
    _headline = message;
    lastHeadline = message;
    live.value = null;
    lastResult.value = null;
    lastResult.value = false;
    _errorDetails = details;
    notifyListeners();
  }

  void _reset() {
    _current = -1;
    _progress = null;
    _detail = '';
    _outcome = _Outcome.running;
    _headline = '';
    _lines = const [];
    _errorDetails = null;
    notifyListeners();
  }
}

/// Runs [body] behind a modal dialog that blocks the rest of the app: steps
/// with ticks, a real progress bar, and an end screen that stays until OK
/// (success) or Close/Retry (failure). Returns what [body] returned, or null
/// when it failed and the user closed.
Future<T?> runBlockingTask<T>(
  BuildContext context, {
  required String title,
  required List<String> steps,
  required Future<T> Function(TaskController task) body,
  bool canRetry = true,
}) async {
  final task = TaskController(title, steps);
  T? result;
  var ok = false;

  Future<void> run() async {
    task._reset();
    try {
      result = await body(task);
      ok = true;
      if (task._outcome == _Outcome.running) task.succeed('Done');
    } on TaskFailure catch (e) {
      ok = false;
      task.fail(e.message, details: e.details);
    } catch (e) {
      ok = false;
      task.fail('Something went wrong.', details: '$e');
    }
  }

  TaskController.busy = true;
  try {
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TaskDialog(task: task, onRetry: canRetry ? run : null),
    );
    await run();
    await dialog;
  } finally {
    TaskController.busy = false;
    TaskController.live.value = null;
  }
  return ok ? result : null;
}

class _TaskDialog extends StatelessWidget {
  final TaskController task;
  final Future<void> Function()? onRetry;
  const _TaskDialog({required this.task, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: task,
      builder: (context, _) {
        final running = task._outcome == _Outcome.running;
        return PopScope(
          canPop: !running,
          child: AlertDialog(
            title: Text(task.title),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < task.steps.length; i++)
                    _StepRow(task: task, index: i),
                  const SizedBox(height: 14),
                  if (running) _ProgressBlock(task: task) else _End(task: task),
                ],
              ),
            ),
            actions: running ? null : _actions(context),
          ),
        );
      },
    );
  }

  List<Widget> _actions(BuildContext context) {
    if (task._outcome == _Outcome.failure) {
      final copyText = [task._headline, ?task._errorDetails].join('\n\n');
      return [
        TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: copyText)),
          child: const Text('Copy error'),
        ),
        if (onRetry != null)
          OutlinedButton(
            onPressed: () => onRetry!(),
            child: const Text('Retry'),
          ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ];
    }
    return [
      FilledButton(
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('OK'),
      ),
    ];
  }
}

class _StepRow extends StatelessWidget {
  final TaskController task;
  final int index;
  const _StepRow({required this.task, required this.index});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final failedHere =
        task._outcome == _Outcome.failure && index == task._current;
    final done =
        index < task._current ||
        (task._outcome != _Outcome.running &&
            task._outcome != _Outcome.failure);
    final active = index == task._current && task._outcome == _Outcome.running;

    final Widget icon;
    if (failedHere) {
      icon = const Icon(Icons.error, size: 20, color: Palette.error);
    } else if (done) {
      icon = const Icon(Icons.check_circle, size: 20, color: Palette.success);
    } else if (active) {
      icon = SizedBox(
        width: 20,
        height: 20,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: CircularProgressIndicator(strokeWidth: 2.5, color: c.accent),
        ),
      );
    } else {
      icon = Icon(
        Icons.radio_button_unchecked,
        size: 20,
        color: c.textDisabled,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              task.steps[index],
              style: TextStyle(
                fontSize: 14,
                fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                color: done || active || failedHere ? c.text : c.textDisabled,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressBlock extends StatelessWidget {
  final TaskController task;
  const _ProgressBlock({required this.task});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final pct = task._progress == null ? null : (task._progress! * 100).floor();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                task._detail,
                style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (pct != null)
              Text(
                '$pct%',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: c.text,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(value: task._progress, minHeight: 10),
        ),
        const SizedBox(height: 10),
        Text(
          'Keep WaddonSync open until this finishes.',
          style: TextStyle(fontSize: 12, color: c.textSecondary),
        ),
      ],
    );
  }
}

class _End extends StatelessWidget {
  final TaskController task;
  const _End({required this.task});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final (icon, color) = switch (task._outcome) {
      _Outcome.failure => (Icons.error, Palette.error),
      _Outcome.warning => (Icons.warning_rounded, Palette.warning),
      _ => (Icons.check_circle, Palette.success),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Palette.blend(color, c.card, 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Palette.blend(color, c.card, 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  task._headline,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.text,
                  ),
                ),
                for (final l in task._lines) ...[
                  const SizedBox(height: 4),
                  SelectableText(
                    l,
                    style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                  ),
                ],
                if (task._errorDetails != null) ...[
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        task._errorDetails!,
                        style: TextStyle(fontSize: 12, color: c.textSecondary),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
