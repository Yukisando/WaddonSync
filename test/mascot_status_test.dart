import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waddonsync/ui/task_dialog.dart';
import 'package:waddonsync/ui/theme.dart';
import 'package:waddonsync/ui/widgets.dart';

void main() {
  testWidgets('bubble follows the running task, then its result', (t) async {
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.build(dark: true)),
        home: Scaffold(
          body: Mascot(line: "You're up to date! (1.3.0)", onTap: () => taps++),
        ),
      ),
    );
    expect(find.text("You're up to date! (1.3.0)"), findsOneWidget);
    await t.tap(find.text("You're up to date! (1.3.0)"));
    expect(taps, 1);

    final task = TaskController('Backing up', const [
      'Collect the files',
      'Compress the backup',
    ]);
    task.step(1, progress: 0.42);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Zipping! 42%'), findsOneWidget);

    task.succeed('Backup saved on this PC.');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Done! Backup saved on this PC.'), findsOneWidget);
    await t.pump(const Duration(seconds: 26));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text("You're up to date! (1.3.0)"), findsOneWidget);
  });
}
