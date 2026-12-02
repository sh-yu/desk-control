import 'package:desk_control/features/actions/actions.dart';
import 'package:desk_control/networking/desk_connection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class ShortcutDesk extends DeskConnection {
  List<int>? lastKeys;

  @override
  bool send(String kind, Data payload, {bool input = false}) {
    if (input && kind == 'input.keyboard.shortcut') {
      lastKeys = (payload['keys'] as List).cast<int>().toList();
    }
    return true;
  }
}

void main() {
  testWidgets('Creates, persists and runs a named PC shortcut', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final desk = ShortcutDesk()
      ..capabilities.value = const {'access': 24, 'actions': []}
      ..inputReady.value = true;
    addTearDown(desk.dispose);
    Widget screen() => MaterialApp(home: Scaffold(body: ActionsView(desk)));
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Copy text');
    await tester.tap(find.text('Ctrl'));
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.text('Ctrl + C'), findsOneWidget);
    await tester.tap(find.text('Copy text'));
    expect(desk.lastKeys, [17, 67]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
