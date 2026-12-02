import 'dart:convert';
import 'package:desk_control/features/audio/audio.dart';
import 'package:desk_control/features/home/music.dart';
import 'package:desk_control/features/remote/keyboard.dart';
import 'package:desk_control/features/settings/settings.dart';
import 'package:desk_control/main.dart';
import 'package:desk_control/networking/desk_connection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('Saving a MAC address closes the focused dialog cleanly', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final desk = DeskConnection();
    final settings = DeskSettings();
    addTearDown(desk.dispose);
    addTearDown(settings.dispose);
    await tester.pumpWidget(MaterialApp(home: SettingsPage(desk, settings)));
    final tile = find.text('PC MAC address');
    await tester.scrollUntilVisible(tile, 250);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final input = find.byType(EditableText);
    await tester.enterText(input, '02:00:00:00:ZZ:ab');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a 12-digit hexadecimal MAC address.'),
      findsOneWidget,
    );
    expect(await settings.prefs.getString('mac'), isNull);

    await tester.enterText(input, ' 02-00-00-00-00-ab ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.mac, '02-00-00-00-00-AB');
    expect(await settings.prefs.getString('mac'), settings.mac);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).controller.text, settings.mac);
    await tester.enterText(input, '020000000099');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await settings.prefs.getString('mac'), '02-00-00-00-00-AB');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Shows pairing and all five destinations while offline', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await tester.pumpWidget(const ProviderScope(child: DeskApp()));
    await tester.pumpAndSettle();
    for (final label in [
      'Home',
      'Remote',
      'Audio',
      'Actions',
      'System',
      'Pair a PC',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Pair a PC'));
    await tester.pumpAndSettle();
    expect(find.text('Scan QR'), findsOneWidget);
    expect(find.text('Or paste pairing code'), findsOneWidget);
  });

  testWidgets('Wide dashboard places music and the volume dial side by side', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.physicalSize = const Size(1040, 660);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final desk = DeskConnection();
    addTearDown(desk.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [connectionProvider.overrideWithValue(desk)],
        child: const DeskApp(),
      ),
    );
    await tester.pumpAndSettle();
    desk.capabilities.value = const {'access': 3};
    desk.audio.value = const {
      'volume': .42,
      'muted': false,
      'device': 'Test output',
    };
    desk.status.value = DeskStatus.connected;
    await tester.pumpAndSettle();
    final music = find.byType(MusicCard);
    final volume = find.byType(MasterVolume);
    expect(tester.widget<MasterVolume>(volume).dial, isTrue);
    expect(tester.getTopLeft(music).dy, tester.getTopLeft(volume).dy);
    expect(tester.getTopLeft(music).dx, lessThan(tester.getTopLeft(volume).dx));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Portrait home fits artwork, playback and volume into compact cards',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desk = DeskConnection();
      addTearDown(desk.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [connectionProvider.overrideWithValue(desk)],
          child: const DeskApp(),
        ),
      );
      await tester.pumpAndSettle();
      desk.capabilities.value = const {'access': 35};
      desk.audio.value = const {
        'volume': .42,
        'muted': false,
        'device': 'Headphones',
      };
      desk.system.value = const {
        'cpu': .21,
        'ram': .58,
        'download': 40960,
        'upload': 1024,
        'uptime': 3600,
      };
      desk.track.value = const {
        'title': 'Track with a long title',
        'artist': 'Artist',
        'duration': 234,
        'position': 12,
        'playing': false,
        'controls': ['search', 'next', 'previous', 'toggle', 'seek', 'volume'],
      };
      desk.status.value = DeskStatus.connected;
      await tester.pumpAndSettle();

      final music = find.byType(MusicCard);
      final volume = find.byType(MasterVolume);
      final artwork = tester.getRect(find.byIcon(Icons.graphic_eq));
      final title = tester.getRect(find.text('Track with a long title'));
      expect(artwork.center.dx, lessThan(title.left));
      expect(tester.getSize(music).height, lessThan(250));
      expect(tester.getSize(volume).height, lessThan(112));
      expect(tester.getBottomLeft(volume).dy, lessThan(560));
      expect(find.byTooltip('Search YouTube Music'), findsOneWidget);
      expect(find.byTooltip('Playback options'), findsOneWidget);
      expect(find.byTooltip('Next'), findsOneWidget);
      expect(find.byTooltip('Mute'), findsOneWidget);
      expect(find.text('PC at a glance'), findsOneWidget);
      expect(find.text('21%'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Open system'));
      await tester.tap(find.byTooltip('Open system'));
      await tester.pumpAndSettle();
      expect(find.text('Performance'), findsOneWidget);
      expect(find.text('Network'), findsOneWidget);
      expect(find.text('Uptime'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('Accepts a local endpoint and validates bootstrap fields', () {
    final json = {
      'host': '192.168.0.8',
      'port': 47831,
      'pin': 'a' * 64,
      'code': '1' * 48,
    };
    String encode(Map<String, Object> fields) =>
        'deskcontrol:${base64Encode(utf8.encode(jsonEncode(fields)))}';
    final code = PairingCode.parse(encode(json));
    expect(code.endpoint.host, '192.168.0.8');
    expect(code.endpoint.uri('/pair').scheme, 'https');
    expect(
      () => PairingCode.parse(encode({...json, 'host': '8.8.8.8'})),
      throwsFormatException,
    );
    expect(
      () => PairingCode.parse(encode({...json, 'pin': 'x' * 64})),
      throwsFormatException,
    );
  });

  test(
    'Live edits preserve confirmed Korean and rewrite a grapheme suffix',
    () {
      var diff = TextDelta.between('대한민', '대한민국🙂');
      expect(diff.erase, 0);
      expect(diff.text, '국🙂');
      diff = TextDelta.between('한글👨‍👩‍👧‍👦', '한글!');
      expect(diff.erase, 1);
      expect(diff.text, '!');
    },
  );
}
