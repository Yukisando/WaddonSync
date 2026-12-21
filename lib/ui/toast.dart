import 'dart:async';

import 'package:flutter/material.dart';

import 'theme.dart';

enum ToastKind { info, warning, error, success }

/// What a toast shows and what clicks on it do (the skeleton's ToastOptions).
/// A click always closes the toast after its action runs, except a middle
/// click with no [onMiddleClick].
class ToastOptions {
  final bool picture; // big app icon on top (welcome / update cards)
  final VoidCallback? onClick, onRightClick, onMiddleClick, onLink;
  final String? link;
  final ToastKind kind;
  final int showMs;

  const ToastOptions({
    this.picture = false,
    this.onClick,
    this.onRightClick,
    this.onMiddleClick,
    this.link,
    this.onLink,
    this.kind = ToastKind.info,
    this.showMs = 5000,
  });
}

class _ToastData {
  final String title, detail;
  final ToastOptions o;
  final int id;
  _ToastData(this.title, this.detail, this.o, this.id);
}

/// ColdSnap's toast, from the windows-app skeleton: one at a time in the
/// bottom-right corner, never steals focus, waits while hovered, fades.
/// WaddonSync has no tray, so the corner is the app window's.
class Toasts {
  static final ValueNotifier<_ToastData?> _current = ValueNotifier(null);
  static int _ids = 0;

  static void show(String title, String detail, [ToastOptions? o]) {
    _current.value = _ToastData(
      title,
      detail,
      o ?? const ToastOptions(),
      ++_ids,
    );
  }

  /// A compact notice. Picks warning/error looks from [kind].
  static void notice(
    String text, {
    ToastKind kind = ToastKind.info,
    String? title,
  }) {
    show(
      title ??
          switch (kind) {
            ToastKind.error => 'Something went wrong',
            ToastKind.warning => 'Heads up',
            ToastKind.success => 'Done',
            ToastKind.info => 'WaddonSync',
          },
      text,
      ToastOptions(kind: kind, showMs: kind == ToastKind.error ? 9000 : 5000),
    );
  }

  static void close() => _current.value = null;
}

/// Put once above the Navigator (MaterialApp.builder), so toasts sit above
/// dialogs too.
class ToastHost extends StatelessWidget {
  const ToastHost({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_ToastData?>(
      valueListenable: Toasts._current,
      builder: (context, data, _) {
        if (data == null) return const SizedBox.shrink();
        return Positioned(
          right: 16,
          bottom: 16,
          child: _ToastCard(key: ValueKey(data.id), data: data),
        );
      },
    );
  }
}

class _ToastCard extends StatefulWidget {
  final _ToastData data;
  const _ToastCard({super.key, required this.data});

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..forward();
  Timer? _timer;
  bool _hover = false,
      _hoverClose = false,
      _hoverLink = false,
      _closing = false;
  DateTime _shownAt = DateTime.now();

  ToastOptions get o => widget.data.o;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  void _tick() {
    if (_closing) return;
    final now = DateTime.now();
    if (_hover) {
      // after leaving it, it stays a moment longer
      final floor = now.subtract(Duration(milliseconds: o.showMs - 1500));
      if (_shownAt.isBefore(floor)) _shownAt = floor;
    } else if (now.difference(_shownAt).inMilliseconds > o.showMs) {
      _fadeOut();
    }
  }

  Future<void> _fadeOut() async {
    if (_closing) return;
    _closing = true;
    await _fade.reverse();
    if (mounted && Toasts._current.value?.id == widget.data.id) Toasts.close();
  }

  void _closeNow() {
    _closing = true;
    if (Toasts._current.value?.id == widget.data.id) Toasts.close();
  }

  void _run(VoidCallback? action, {bool middle = false}) {
    if (middle && action == null) return;
    _closeNow();
    try {
      action?.call();
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final kindColor = switch (o.kind) {
      ToastKind.error => Palette.error,
      ToastKind.warning => Palette.warning,
      ToastKind.success => Palette.success,
      ToastKind.info => null,
    };
    final titleStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: c.text,
      height: 1.25,
    );
    final detailStyle = TextStyle(
      fontSize: 12.5,
      color: c.textSecondary,
      height: 1.3,
    );

    Widget closeButton() => AnimatedOpacity(
      opacity: _hover ? 1 : 0,
      duration: const Duration(milliseconds: 100),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoverClose = true),
        onExit: (_) => setState(() => _hoverClose = false),
        child: GestureDetector(
          onTap: _closeNow,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: _hoverClose ? 0.78 : 0.47),
              borderRadius: BorderRadius.circular(4),
            ),
            child: const Icon(Icons.close, size: 14, color: Colors.white),
          ),
        ),
      ),
    );

    Widget? linkWidget() => o.link == null
        ? null
        : MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hoverLink = true),
            onExit: (_) => setState(() => _hoverLink = false),
            child: GestureDetector(
              onTap: () => _run(o.onLink),
              child: Text(
                o.link!,
                style: TextStyle(
                  fontSize: 12,
                  color: _hoverLink ? c.text : c.accent,
                  decoration: _hoverLink
                      ? TextDecoration.underline
                      : TextDecoration.none,
                ),
              ),
            ),
          );

    final Widget body;
    if (o.picture) {
      body = SizedBox(
        width: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              children: [
                Container(
                  height: 120,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: c.dark
                        ? const Color(0xFF1A1A1A)
                        : const Color(0xFFEEEEEE),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  alignment: Alignment.center,
                  child: Image.asset('assets/icon.png', width: 88, height: 88),
                ),
                Positioned(top: 0, right: 0, child: closeButton()),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.data.title,
                    style: titleStyle.copyWith(color: kindColor ?? c.text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (linkWidget() case final l?) ...[
                  const SizedBox(width: 8),
                  l,
                ],
              ],
            ),
            const SizedBox(height: 2),
            Text(
              widget.data.detail,
              style: detailStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      );
    } else {
      body = SizedBox(
        width: 340,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: SizedBox(
                width: 32,
                height: 32,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Image.asset('assets/app_icon.png', width: 32, height: 32),
                    if (kindColor != null)
                      Positioned(
                        right: -3,
                        bottom: -3,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: kindColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: c.card, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.data.title,
                          style: titleStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      closeButton(),
                    ],
                  ),
                  if (widget.data.detail.isNotEmpty)
                    Text(
                      widget.data.detail,
                      style: detailStyle,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (linkWidget() case final l?) ...[
                    const SizedBox(height: 6),
                    l,
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return FadeTransition(
      opacity: _fade,
      child: MouseRegion(
        cursor: o.onClick != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() {
          _hover = true;
          if (_closing) {
            _closing = false;
            _fade.forward();
          }
        }),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: () => _run(o.onClick),
          onSecondaryTap: () => _run(o.onRightClick),
          onTertiaryTapUp: (_) => _run(o.onMiddleClick, middle: true),
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _hover ? Palette.blend(c.card, c.text, 0.96) : c.card,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.controlBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: c.dark ? 0.45 : 0.14),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}
