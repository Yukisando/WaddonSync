import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'task_dialog.dart';
import 'theme.dart';

/// A titled card: a gold icon badge and title above a chunky card with a
/// solid "sticker" drop under it.
class Section extends StatelessWidget {
  final String title;
  final String? info;
  final IconData? icon;
  final Widget child;
  final Widget? trailing;
  final EdgeInsets padding;

  /// Fill the height the parent gives (the card stretches to the bottom).
  final bool expand;

  const Section({
    super.key,
    required this.title,
    required this.child,
    this.expand = false,
    this.icon,
    this.info,
    this.trailing,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final card = Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: c.cardBorder, offset: const Offset(0, 4))],
      ),
      child: Card(
        child: Padding(padding: padding, child: child),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
          child: Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Palette.gold,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: Palette.navy, width: 2),
                  ),
                  child: Icon(icon, size: 16, color: Palette.navy),
                ),
                const SizedBox(width: 10),
              ],
              Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.text,
                ),
              ),
              if (info != null) ...[const SizedBox(width: 6), InfoTip(info!)],
              const Spacer(),
              ?trailing,
            ],
          ),
        ),
        expand ? Expanded(child: card) : card,
      ],
    );
  }
}

/// The penguin and his status bubble. The bubble says what the app is doing
/// right now (the running task's step, else the last result, else [line]),
/// so it always carries news. Only he and his board move, the wave under them
/// stays still (tools/make_mascot_layers.py splits the art). He hops when a task succeeds, droops when one
/// fails, and bobs faster while busy. [onTap] makes the bubble a button
/// (e.g. "Update available! Click me").
class Mascot extends StatefulWidget {
  final String line;
  final bool busy;
  final double size;
  final VoidCallback? onTap;
  const Mascot({
    super.key,
    required this.line,
    this.busy = false,
    this.size = 92,
    this.onTap,
  });

  @override
  State<Mascot> createState() => _MascotState();
}

class _MascotState extends State<Mascot> with TickerProviderStateMixin {
  late final _bob = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();
  late final _hop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  bool? _mood; // true = cheering, false = sad, null = calm
  Timer? _moodTimer;

  @override
  void initState() {
    super.initState();
    TaskController.lastResult.addListener(_onResult);
    TaskController.live.addListener(_onLive);
  }

  bool get _busy => widget.busy || TaskController.live.value != null;

  void _onLive() {
    if (!mounted) return;
    setState(() {
      if (TaskController.live.value != null) _mood = null;
    });
    _syncBob();
  }

  void _syncBob() {
    final ms = _busy ? 700 : 2400;
    if (_bob.duration?.inMilliseconds != ms) {
      _bob.duration = Duration(milliseconds: ms);
      _bob.repeat();
    }
  }

  void _onResult() {
    final r = TaskController.lastResult.value;
    if (r == null || !mounted) return;
    setState(() => _mood = r);
    if (r) _hop.forward(from: 0);
    // The result stays in the bubble a while, then the status line returns.
    _moodTimer?.cancel();
    _moodTimer = Timer(const Duration(seconds: 25), () {
      if (mounted) setState(() => _mood = null);
    });
  }

  @override
  void didUpdateWidget(Mascot old) {
    super.didUpdateWidget(old);
    if (widget.busy != old.busy) {
      _syncBob();
      if (widget.busy) _mood = null;
    }
  }

  @override
  void dispose() {
    TaskController.lastResult.removeListener(_onResult);
    TaskController.live.removeListener(_onLive);
    _moodTimer?.cancel();
    _bob.dispose();
    _hop.dispose();
    super.dispose();
  }

  Widget _layer(String asset) => Image.asset(
    asset,
    width: widget.size,
    height: widget.size,
    filterQuality: FilterQuality.medium,
  );

  @override
  Widget build(BuildContext context) {
    final live = TaskController.live.value;
    final done = TaskController.lastHeadline;
    final line =
        live ??
        (widget.busy
            ? widget.line
            : _mood == true
            ? 'Done! $done'
            : _mood == false
            ? "That didn't work: $done"
            : widget.line);
    final busy = _busy;
    final tap = live == null && _mood == null ? widget.onTap : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AnimatedBuilder(
          animation: Listenable.merge([_bob, _hop]),
          builder: (context, child) {
            final t = _bob.value * 2 * math.pi;
            // Mostly upwards: a deep dip would push the board through the wave.
            final bob = math.sin(t) * (busy ? 3 : 3.5) - 1.5;
            final hop = math.sin(_hop.value * math.pi) * -18;
            final tilt = busy
                ? math.sin(t) * 0.06
                : _mood == false
                ? -0.08
                : math.sin(_hop.value * 2 * math.pi) * 0.08;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                _layer('assets/mascot_wave.png'),
                Transform.translate(
                  offset: Offset(0, bob + hop),
                  child: Transform.rotate(angle: tilt, child: child),
                ),
              ],
            );
          },
          child: _layer('assets/mascot_surfer.png'),
        ),
        const SizedBox(width: 6),
        Flexible(child: _SpeechBubble(line, onTap: tap)),
      ],
    );
  }
}

class _SpeechBubble extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  const _SpeechBubble(this.text, {this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final fill = c.dark ? c.control : c.window;
    final bubble = CustomPaint(
      painter: _TailPainter(fill: fill, stroke: c.controlBorder),
      child: Container(
        margin: const EdgeInsets.only(left: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.controlBorder, width: 1.5),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Text(
            text,
            // Same key while only the percentage moves: no fade per tick.
            key: ValueKey(text.replaceAll(RegExp(r'\s*\d+%$'), '')),
            style: TextStyle(fontSize: 14, color: c.text, height: 1.35),
          ),
        ),
      ),
    );
    if (onTap == null) return bubble;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: bubble),
    );
  }
}

/// The bubble's little tail, pointing left at the penguin.
class _TailPainter extends CustomPainter {
  final Color fill, stroke;
  _TailPainter({required this.fill, required this.stroke});

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final path = Path()
      ..moveTo(11.5, y - 8)
      ..lineTo(0, y + 2)
      ..lineTo(11.5, y + 6);
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TailPainter old) =>
      old.fill != fill || old.stroke != stroke;
}

/// (i) help: hover or click shows a themed popup. Help lives here, never as
/// caption paragraphs in the cards (Nathan, 2026-11-30).
class InfoTip extends StatelessWidget {
  final String text;
  const InfoTip(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    return Tooltip(
      message: text,
      triggerMode: TooltipTriggerMode.tap,
      preferBelow: true,
      showDuration: const Duration(seconds: 8),
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.all(10),
      child: MouseRegion(
        cursor: SystemMouseCursors.help,
        child: Icon(Icons.info_outline, size: 16, color: c.textSecondary),
      ),
    );
  }
}

/// A small rounded label, optionally with a coloured dot (the update badge).
class Pill extends StatelessWidget {
  final String text;
  final Color? dot;
  final VoidCallback? onTap;
  const Pill(this.text, {super.key, this.dot, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.control,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.controlBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Text(text, style: TextStyle(fontSize: 12, color: c.text)),
        ],
      ),
    );
    if (onTap == null) return pill;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: pill),
    );
  }
}

/// "Made with ♥ by Coldsnap" (the heart is a drawn picto, not an emoji).
class CreditBadge extends StatelessWidget {
  const CreditBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final style = TextStyle(fontSize: 12, color: c.textSecondary);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => launchUrl(Uri.parse('https://coldsnap.fr')),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: c.control,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.controlBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Made with ', style: style),
              const Icon(Icons.favorite, size: 12, color: Color(0xFFE04B6A)),
              Text(' by Coldsnap', style: style),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row with a label, an optional (i) and a control at the right.
class OptionRow extends StatelessWidget {
  final String label;
  final String? info;
  final Widget control;
  final bool enabled;
  const OptionRow({
    super.key,
    required this.label,
    required this.control,
    this.info,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: enabled ? c.text : c.textDisabled,
              ),
            ),
          ),
          if (info != null) ...[const SizedBox(width: 6), InfoTip(info!)],
          const Spacer(),
          control,
        ],
      ),
    );
  }
}
