import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';
import 'keyboard.dart';
import 'trackpad.dart';

class RemoteView extends StatefulWidget {
  const RemoteView(
    this.desk, {
    super.key,
    required this.sensitivity,
    required this.reverse,
    required this.haptic,
    required this.tap,
    required this.scrollSensitivity,
  });
  final DeskConnection desk;
  final double sensitivity;
  final double scrollSensitivity;
  final bool reverse;
  final bool haptic;
  final bool tap;

  @override
  State<RemoteView> createState() => _RemoteViewState();
}

class _RemoteViewState extends State<RemoteView> {
  bool keyboard = false;

  void openFullscreen(Trackpad pad) {
    if (keyboard) {
      FocusScope.of(context).unfocus();
      setState(() => keyboard = false);
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => _FullscreenTrackpad(pad)));
  }

  Future<void> power() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, title, icon) in [
              ('lock', tr(context, 'Lock PC', 'PC 잠금'), Icons.lock_outline),
              (
                'display_off',
                tr(context, 'Turn off display', '모니터 끄기'),
                Icons.monitor_outlined,
              ),
              ('sleep', tr(context, 'Sleep', '절전'), Icons.bedtime_outlined),
              ('restart', tr(context, 'Restart', '다시 시작'), Icons.restart_alt),
              (
                'shutdown',
                tr(context, 'Shut down', '종료'),
                Icons.power_settings_new,
              ),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(title),
                onTap: () => Navigator.pop(context, id),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final disruptive = const [
      'sleep',
      'restart',
      'shutdown',
    ].contains(selected);
    if (disruptive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr(context, 'Confirm PC power action', 'PC 전원 작업 확인')),
          content: Text(
            tr(
              context,
              'The Windows connection may be interrupted.',
              'Windows 연결이 끊어질 수 있습니다.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr(context, 'Cancel', '취소')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr(context, 'Confirm', '확인')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    widget.desk.send('system.power', {
      'action': selected,
      'confirmed': disruptive,
    });
  }

  @override
  Widget build(BuildContext context) {
    final desk = widget.desk;
    final input = Listenable.merge([desk.capabilities, desk.inputReady]);
    final pad = Trackpad(
      desk,
      sensitivity: widget.sensitivity,
      reverse: widget.reverse,
      tap: widget.tap,
      haptic: widget.haptic,
      scrollSensitivity: widget.scrollSensitivity,
    );
    final mouseControls = ListenableBuilder(
      listenable: input,
      builder: (context, _) => Row(
        children: [
          Expanded(child: MouseButtons(desk)),
          const SizedBox(width: 4),
          IconButton(
            tooltip: tr(context, 'Landscape full screen', '가로 전체화면'),
            icon: const Icon(Icons.fullscreen),
            onPressed: desk.inputReady.value && desk.allows(4)
                ? () => openFullscreen(pad)
                : null,
          ),
          IconButton.filledTonal(
            tooltip: keyboard
                ? tr(context, 'Hide keyboard', '키보드 닫기')
                : tr(context, 'Remote keyboard', '원격 키보드'),
            isSelected: keyboard,
            icon: const Icon(Icons.keyboard_outlined),
            selectedIcon: const Icon(Icons.keyboard_hide_outlined),
            onPressed: keyboard || (desk.inputReady.value && desk.allows(8))
                ? () {
                    if (keyboard) FocusScope.of(context).unfocus();
                    setState(() => keyboard = !keyboard);
                  }
                : null,
          ),
          if (desk.allows(64))
            IconButton(
              tooltip: tr(context, 'PC power', 'PC 전원'),
              onPressed: power,
              icon: const Icon(Icons.more_vert),
            ),
        ],
      ),
    );
    final keyboardPanel = SingleChildScrollView(
      child: ListenableBuilder(
        listenable: input,
        builder: (context, _) => RemoteKeyboard(
          desk,
          ready: desk.inputReady.value && desk.allows(8),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 660;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  children: [
                    Expanded(child: pad),
                    const SizedBox(height: 8),
                    mouseControls,
                    if (keyboard && !wide) ...[
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: min(232, box.maxHeight * .42),
                        ),
                        child: keyboardPanel,
                      ),
                    ],
                  ],
                ),
              ),
              if (keyboard && wide) ...[
                const SizedBox(width: 10),
                Expanded(flex: 2, child: keyboardPanel),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _FullscreenTrackpad extends StatefulWidget {
  const _FullscreenTrackpad(this.pad);

  final Trackpad pad;

  @override
  State<_FullscreenTrackpad> createState() => _FullscreenTrackpadState();
}

class _FullscreenTrackpadState extends State<_FullscreenTrackpad> {
  static const _platform = MethodChannel('deskcontrol/platform');

  Future<void> setFullscreen(bool enabled) async {
    try {
      await _platform.invokeMethod<void>('fullscreenTrackpad', enabled);
    } on MissingPluginException {
      // The trackpad still expands in the current orientation off Android.
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(setFullscreen(true));
  }

  @override
  void dispose() {
    unawaited(setFullscreen(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Expanded(child: widget.pad),
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton(
                  tooltip: tr(context, 'Exit full screen', '전체화면 닫기'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.fullscreen_exit),
                ),
                const SizedBox(width: 4),
                Expanded(child: MouseButtons(widget.pad.desk)),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
