import 'package:desk_control/features/remote/remote.dart';
import 'package:desk_control/features/remote/trackpad.dart';
import 'package:desk_control/networking/desk_connection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class RecordingDesk extends DeskConnection {
  final sent = <String>[];

  @override
  bool send(String kind, Data payload, {bool input = false}) {
    if (input) sent.add(kind);
    return true;
  }
}

void main() {
  testWidgets(
    'Landscape fullscreen sends mouse input and restores the remote',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fullscreenRequests = <bool>[];
      const channel = MethodChannel('deskcontrol/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'fullscreenTrackpad');
        fullscreenRequests.add(call.arguments as bool);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final desk = RecordingDesk()
        ..capabilities.value = const {'access': 12}
        ..inputReady.value = true;
      addTearDown(desk.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Test PC')),
            body: RemoteView(
              desk,
              sensitivity: 1,
              reverse: false,
              haptic: false,
              tap: true,
              scrollSensitivity: 1,
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('Landscape full screen'));
      tester.view.physicalSize = const Size(740, 390);
      await tester.pumpAndSettle();
      final pad = find.byType(Trackpad);
      expect(fullscreenRequests, [true]);
      expect(find.text('Test PC'), findsNothing);
      expect(tester.getSize(pad).width, greaterThan(700));
      expect(find.text('Right'), findsOneWidget);
      await tester.drag(pad, const Offset(0, 70));
      expect(desk.sent, contains('input.mouse.move'));

      await tester.binding.handlePopRoute();
      tester.view.physicalSize = const Size(390, 740);
      await tester.pumpAndSettle();
      expect(fullscreenRequests, [true, false]);
      expect(find.text('Test PC'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Pad stays fixed while swipes move and scroll the PC', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final desk = RecordingDesk()
      ..capabilities.value = const {'access': 12}
      ..inputReady.value = true;
    addTearDown(desk.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('Test PC')),
          body: RemoteView(
            desk,
            sensitivity: 1,
            reverse: false,
            haptic: false,
            tap: true,
            scrollSensitivity: 1,
          ),
        ),
      ),
    );

    final pad = find.byType(Trackpad);
    final original = tester.getRect(pad);
    expect(find.byType(Scrollable), findsNothing);
    await tester.drag(pad, const Offset(0, -96));
    await tester.pumpAndSettle();
    expect(desk.sent, contains('input.mouse.move'));
    expect(tester.getRect(pad), original);

    await tester.tap(find.byTooltip('Remote keyboard'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byTooltip('Use PC keyboard'), findsNothing);
    expect(
      find.ancestor(of: pad, matching: find.byType(Scrollable)),
      findsNothing,
    );
    final withKeyboard = tester.getRect(pad);
    expect(withKeyboard.height, greaterThan(120));
    final first = await tester.startGesture(
      withKeyboard.center - const Offset(40, 0),
    );
    final second = await tester.startGesture(
      withKeyboard.center + const Offset(40, 0),
    );
    await first.moveBy(const Offset(0, 34));
    await second.moveBy(const Offset(0, 34));
    await tester.pump(const Duration(milliseconds: 20));
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(desk.sent, contains('input.mouse.scroll'));
    expect(tester.getRect(pad), withKeyboard);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
