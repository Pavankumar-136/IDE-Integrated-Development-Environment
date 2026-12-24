import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_desktop_ide/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Workspace starts with folder controls', (tester) async {
    await tester.pumpWidget(const IdeApp());
    expect(find.text('LUMEN'), findsOneWidget);
    expect(find.textContaining('Project ▾'), findsOneWidget);
    expect(find.byTooltip('Toggle assistant'), findsOneWidget);
  });

  testWidgets('Open folder invokes the Windows browser', (tester) async {
    const channel = MethodChannel('ide/folders');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const IdeApp());
    await tester.tap(find.textContaining('Project ▾'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open folder').last);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'pick');
  });

  testWidgets('Settings opens', (tester) async {
    await tester.pumpWidget(const IdeApp());
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('Workspace settings'), findsOneWidget);
  });
}
