import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_desktop_ide/workspace_palette.dart';

void main() {
  testWidgets('palette filters and selects commands', (tester) async {
    WorkspaceCommand? result;
    final command = WorkspaceCommand('View: Split Editor', () {});
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<WorkspaceCommand>(
                  context: context,
                  builder: (_) => WorkspacePalette(
                    commands: [command, WorkspaceCommand('File: Save', () {})],
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'split');
    await tester.pumpAndSettle();
    expect(find.text('File: Save'), findsNothing);
    await tester.tap(find.text('View: Split Editor'));
    await tester.pumpAndSettle();
    expect(result, same(command));
  });
}
