import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'theme.dart';

/// A titled card, like the skeleton's Settings `Section`: title (+ optional
/// (i) help) above a flat card.
class Section extends StatelessWidget {
  final String title;
  final String? info;
  final Widget child;
  final Widget? trailing;
  final EdgeInsets padding;

  const Section({
    super.key,
    required this.title,
    required this.child,
    this.info,
    this.trailing,
    this.padding = const EdgeInsets.all(14),
  });

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
          child: Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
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
        Card(
          child: Padding(padding: padding, child: child),
        ),
      ],
    );
  }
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
