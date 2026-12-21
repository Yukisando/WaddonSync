import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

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
/// bottom-right corner of the desktop (primary screen, above the taskbar),
/// never steals focus, waits while hovered, fades. Flutter draws the card
/// off-screen; the runner's ToastWindow (windows/runner/toast_window.cpp)
/// shows it in its own always-on-top window and sends the mouse back.
class Toasts {
  static _ToastData? _current;
  static int _ids = 0;

  static void show(String title, String detail, [ToastOptions? o]) {
    _current = _ToastData(title, detail, o ?? const ToastOptions(), ++_ids);
    _DesktopToast.instance.start(_current!);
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

  static void close() {
    _current = null;
    _DesktopToast.instance.closeNow();
  }
}

/// Drives the native toast window: lifetime, hover, clicks, redraws.
class _DesktopToast {
  static final instance = _DesktopToast._();
  _DesktopToast._() {
    _channel.setMethodCallHandler(_onEvent);
  }

  static const _channel = MethodChannel('waddonsync/toast');

  _ToastData? _data;
  Timer? _timer;
  DateTime _shownAt = DateTime.now();
  bool _hover = false, _hoverClose = false, _hoverLink = false;
  bool _closing = false;
  double _scale = 1;
  Rect? _closeRect, _linkRect;
  int _renders = 0;

  ToastOptions get o => _data!.o;

  Future<void> start(_ToastData data) async {
    _data = data;
    _hover = _hoverClose = _hoverLink = _closing = false;
    _shownAt = DateTime.now();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    try {
      final s = await _channel.invokeMethod<double>('scale');
      if (s != null && s > 0) _scale = s;
    } catch (_) {}
    await _redraw();
  }

  void _tick() {
    if (_data == null || _closing) return;
    final now = DateTime.now();
    if (_hover) {
      // after leaving it, it stays a moment longer
      final floor = now.subtract(Duration(milliseconds: o.showMs - 1500));
      if (_shownAt.isBefore(floor)) _shownAt = floor;
    } else if (now.difference(_shownAt).inMilliseconds > o.showMs) {
      _closing = true;
      _invoke('hide');
    }
  }

  void closeNow() {
    _timer?.cancel();
    _data = null;
    _invoke('close');
  }

  Future<void> _invoke(String method, [Object? args]) async {
    try {
      await _channel.invokeMethod(method, args);
    } catch (e) {
      // No native toast window (tests): nothing to show.
      debugPrint('Toast $method: $e');
    }
  }

  Future<dynamic> _onEvent(MethodCall call) async {
    if (call.method != 'event' || _data == null) return;
    final e = Map<String, dynamic>.from(call.arguments as Map);
    final at = Offset((e['x'] as int) / _scale, (e['y'] as int) / _scale);
    switch (e['type']) {
      case 'enter':
        _hover = true;
        if (_closing) _closing = false; // the redraw fades it back in
        await _redraw();
      case 'move':
        final c = _closeRect?.contains(at) ?? false;
        final l = _linkRect?.contains(at) ?? false;
        if (c != _hoverClose || l != _hoverLink) {
          _hoverClose = c;
          _hoverLink = l;
          await _redraw();
        }
      case 'leave':
        _hover = _hoverClose = _hoverLink = false;
        if (!_closing) await _redraw();
      case 'click':
        _click(e['button'] as int, at);
      case 'hidden':
        if (_closing) {
          _timer?.cancel();
          _data = null;
          Toasts._current = null;
        }
    }
  }

  void _click(int button, Offset at) {
    if (_closeRect?.contains(at) ?? false) return Toasts.close();
    final VoidCallback? action;
    if (button == 1 && o.link != null && (_linkRect?.contains(at) ?? false)) {
      action = o.onLink;
    } else {
      action = switch (button) {
        1 => o.onClick,
        2 => o.onRightClick,
        _ => o.onMiddleClick,
      };
      if (button == 3 && action == null) return;
    }
    Toasts.close();
    try {
      action?.call();
    } catch (_) {}
  }

  Future<void> _redraw() async {
    final data = _data;
    if (data == null) return;
    final n = ++_renders;
    final closeKey = GlobalKey(), linkKey = GlobalKey();
    final dark =
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    await _Pictures.load();
    final shot = await _renderOffscreen(
      _ToastCard(
        data: data,
        hover: _hover,
        hoverClose: _hoverClose,
        hoverLink: _hoverLink,
        closeKey: closeKey,
        linkKey: linkKey,
      ),
      dark: dark,
      scale: _scale,
      keys: [closeKey, linkKey],
    );
    if (shot == null || n != _renders || _data?.id != data.id) return;
    _closeRect = shot.rects[0];
    _linkRect = shot.rects[1];
    await _invoke('show', {
      'pixels': shot.pixels,
      'width': shot.width,
      'height': shot.height,
      'hand': o.onClick != null,
    });
  }
}

/// The two pictures a toast uses, decoded once (an offscreen tree cannot
/// wait for Image.asset to load).
class _Pictures {
  static ui.Image? icon, appIcon;

  static Future<void> load() async {
    icon ??= await _decode('assets/icon.png');
    appIcon ??= await _decode('assets/app_icon.png');
  }

  static Future<ui.Image> _decode(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    return (await codec.getNextFrame()).image;
  }
}

class _Shot {
  final Uint8List pixels;
  final int width, height;
  final List<Rect?> rects; // of [keys], in logical pixels
  _Shot(this.pixels, this.width, this.height, this.rects);
}

/// Lays out and paints [card] outside the app window (so it works while the
/// window is minimized) and returns its premultiplied RGBA pixels.
Future<_Shot?> _renderOffscreen(
  Widget card, {
  required bool dark,
  required double scale,
  required List<GlobalKey> keys,
}) async {
  final view =
      WidgetsBinding.instance.platformDispatcher.implicitView ??
      WidgetsBinding.instance.platformDispatcher.views.first;
  final boundary = RenderRepaintBoundary();
  final renderView = RenderView(
    view: view,
    child: boundary,
    configuration: ViewConfiguration(
      logicalConstraints: BoxConstraints.loose(const Size(600, 600)),
      devicePixelRatio: scale,
    ),
  );
  final pipeline = PipelineOwner()..rootNode = renderView;
  renderView.prepareInitialFrame();
  final focus = FocusManager();
  final build = BuildOwner(focusManager: focus);
  final theme = buildTheme(Palette.build(dark: dark));
  final tree = MediaQuery(
    data: MediaQueryData(devicePixelRatio: scale),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Theme(
        data: theme,
        child: DefaultTextStyle(
          style: theme.textTheme.bodyMedium!,
          // Room for the card's shadow; the card sits 16 px from the
          // screen's corner.
          child: Padding(padding: const EdgeInsets.all(16), child: card),
        ),
      ),
    ),
  );
  final root = RenderObjectToWidgetAdapter<RenderBox>(
    container: boundary,
    child: tree,
  ).attachToRenderTree(build);
  try {
    build
      ..buildScope(root)
      ..finalizeTree();
    pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final rects = [
      for (final k in keys)
        switch (k.currentContext?.findRenderObject()) {
          final RenderBox b when b.attached =>
            b.localToGlobal(Offset.zero, ancestor: boundary) & b.size,
          _ => null,
        },
    ];
    final image = await boundary.toImage(pixelRatio: scale);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final shot = bytes == null
        ? null
        : _Shot(bytes.buffer.asUint8List(), image.width, image.height, rects);
    image.dispose();
    return shot;
  } finally {
    // Unmount the tree so its elements and keys go away.
    RenderObjectToWidgetAdapter<RenderBox>(
      container: boundary,
    ).attachToRenderTree(build, root);
    build.finalizeTree();
    focus.dispose();
  }
}

/// The card itself, drawn as one picture per state (hover, close, link).
class _ToastCard extends StatelessWidget {
  final _ToastData data;
  final bool hover, hoverClose, hoverLink;
  final GlobalKey closeKey, linkKey;
  const _ToastCard({
    required this.data,
    required this.hover,
    required this.hoverClose,
    required this.hoverLink,
    required this.closeKey,
    required this.linkKey,
  });

  ToastOptions get o => data.o;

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

    Widget closeButton() => Opacity(
      opacity: hover ? 1 : 0,
      child: Container(
        key: closeKey,
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: hoverClose ? 0.78 : 0.47),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Icon(Icons.close, size: 14, color: Colors.white),
      ),
    );

    Widget? linkWidget() => o.link == null
        ? null
        : Text(
            o.link!,
            key: linkKey,
            style: TextStyle(
              fontSize: 12,
              color: hoverLink ? c.text : c.accent,
              decoration: hoverLink
                  ? TextDecoration.underline
                  : TextDecoration.none,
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
                  child: RawImage(
                    image: _Pictures.icon,
                    width: 88,
                    height: 88,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                Positioned(top: 0, right: 0, child: closeButton()),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    data.title,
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
              data.detail,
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
                    RawImage(
                      image: _Pictures.appIcon,
                      width: 32,
                      height: 32,
                      filterQuality: FilterQuality.medium,
                    ),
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
                          data.title,
                          style: titleStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      closeButton(),
                    ],
                  ),
                  if (data.detail.isNotEmpty)
                    Text(
                      data.detail,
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

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: hover ? Palette.blend(c.card, c.text, 0.96) : c.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.controlBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.dark ? 0.45 : 0.14),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: body,
    );
  }
}
