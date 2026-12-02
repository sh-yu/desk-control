import 'dart:math';
import 'package:flutter/material.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

class MasterVolume extends StatelessWidget {
  const MasterVolume(
    this.desk, {
    super.key,
    this.dial = false,
    this.compact = false,
  });
  final DeskConnection desk;
  final bool dial;
  final bool compact;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: desk.audio,
    builder: (context, audio, _) {
      if (audio == null) {
        return Panel(
          child: SectionTitle(
            Icons.volume_off_outlined,
            tr(context, 'PC volume unavailable', 'PC 볼륨을 사용할 수 없음'),
          ),
        );
      }
      final muted = audio['muted'] == true;
      final value = numeric(audio['volume']);
      void setVolume(double v) => desk.send('audio.volume', {'value': v});
      final mute = IconButton(
        tooltip: muted
            ? tr(context, 'Unmute', '음소거 해제')
            : tr(context, 'Mute', '음소거'),
        onPressed: () => desk.send('audio.mute', {'muted': !muted}),
        icon: Icon(
          muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
        ),
      );
      if (compact && !dial) {
        final theme = Theme.of(context);
        return Panel(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 4),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(context, 'PC volume', 'PC 볼륨'),
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          audio['device'] as String,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    percent(value),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  mute,
                  Expanded(
                    child: DeskSlider(value: value, change: setVolume),
                  ),
                ],
              ),
            ],
          ),
        );
      }
      return Panel(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle(
              Icons.speaker_outlined,
              tr(context, 'PC volume', 'PC 볼륨'),
              trailing: mute,
            ),
            if (dial)
              Center(
                child: _VolumeDial(value: value, onChanged: setVolume),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: DeskSlider(value: value, change: setVolume),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(percent(value), textAlign: TextAlign.end),
                  ),
                ],
              ),
            Text(
              audio['device'] as String,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    },
  );
}

class _VolumeDial extends StatefulWidget {
  const _VolumeDial({required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double> onChanged;
  @override
  State<_VolumeDial> createState() => _VolumeDialState();
}

class _VolumeDialState extends State<_VolumeDial> {
  DateTime last = DateTime.fromMillisecondsSinceEpoch(0);
  double? current;

  void update(Offset p) {
    var a = atan2(p.dy - 54, p.dx - 54) - 3 * pi / 4;
    if (a < 0) a += 2 * pi;
    final v = a > 3 * pi / 2 ? (a > 7 * pi / 4 ? 0.0 : 1.0) : a / (3 * pi / 2);
    setState(() => current = v);
    final now = DateTime.now();
    if (now.difference(last).inMilliseconds >= 70) {
      last = now;
      widget.onChanged(v);
    }
  }

  void finish() {
    if (current != null) widget.onChanged(current!);
    setState(() => current = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final v = current ?? widget.value;
    final above = min(1.0, v + .05);
    final below = max(0.0, v - .05);
    return Semantics(
      slider: true,
      label: tr(context, 'PC volume', 'PC 볼륨'),
      value: percent(v),
      increasedValue: percent(above),
      decreasedValue: percent(below),
      onIncrease: v < 1 ? () => widget.onChanged(above) : null,
      onDecrease: v > 0 ? () => widget.onChanged(below) : null,
      child: GestureDetector(
        onTapUp: (e) {
          update(e.localPosition);
          finish();
        },
        onPanStart: (e) => update(e.localPosition),
        onPanUpdate: (e) => update(e.localPosition),
        onPanEnd: (_) => finish(),
        onPanCancel: () => setState(() => current = null),
        child: SizedBox.square(
          dimension: 108,
          child: CustomPaint(
            painter: _DialPaint(v, c.primary, c.outlineVariant),
            child: Center(
              child: Text(
                percent(v),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DialPaint extends CustomPainter {
  _DialPaint(this.value, this.accent, this.channel);
  final double value;
  final Color accent;
  final Color channel;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(9);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 3 * pi / 4, 3 * pi / 2, false, brush..color = channel);
    if (value > 0) {
      canvas.drawArc(
        rect,
        3 * pi / 4,
        value * 3 * pi / 2,
        false,
        brush..color = accent,
      );
    }
  }

  @override
  bool shouldRepaint(_DialPaint old) =>
      old.value != value || old.accent != accent || old.channel != channel;
}

class Mixer extends StatefulWidget {
  const Mixer(this.desk, {super.key, this.compact = false});
  final DeskConnection desk;
  final bool compact;
  @override
  State<Mixer> createState() => _MixerState();
}

class _MixerState extends State<Mixer> {
  bool group = false;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.desk.audio,
    builder: (context, audio, _) {
      final apps = (audio?['apps'] as List? ?? []).cast<Data>();
      final groups = <String, List<Data>>{};
      for (final app in apps) {
        final name = app['group'] as String;
        final key = group && name.isNotEmpty ? name : app['id'] as String;
        (groups[key] ??= []).add(app);
      }
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle(
              Icons.tune,
              tr(context, 'App mixer', '앱 볼륨 믹서'),
              trailing: widget.compact
                  ? null
                  : FilterChip(
                      label: Text(tr(context, 'Group', '그룹')),
                      selected: group,
                      onSelected: (v) => setState(() => group = v),
                    ),
            ),
            if (apps.isEmpty) ...[
              const SizedBox(height: 10),
              Text(
                tr(
                  context,
                  'Audio sessions appear when Windows apps play sound.',
                  'Windows 앱에서 소리를 재생하면 오디오 세션이 표시됩니다.',
                ),
              ),
            ],
            for (final row in groups.entries.take(
              widget.compact ? 2 : groups.length,
            ))
              _AudioSession(
                key: ValueKey(row.key),
                desk: widget.desk,
                apps: row.value,
                peaks: !widget.compact,
              ),
          ],
        ),
      );
    },
  );
}

class _AudioSession extends StatelessWidget {
  const _AudioSession({
    super.key,
    required this.desk,
    required this.apps,
    required this.peaks,
  });
  final DeskConnection desk;
  final List<Data> apps;
  final bool peaks;
  @override
  Widget build(BuildContext context) {
    final volume =
        apps.map((a) => numeric(a['volume'])).reduce((a, b) => a + b) /
        apps.length;
    final peak = apps
        .map((a) => numeric(a['peak']))
        .reduce(max)
        .clamp(0.0, 1.0);
    final muted = apps.every((x) => x['muted'] == true);
    final name = apps.first['systemSounds'] == true
        ? tr(context, 'System sounds', '시스템 소리')
        : apps.first['name'] as String;
    final label = apps.length == 1 ? name : '$name (${apps.length})';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          Row(
            children: [
              IconButton(
                tooltip: muted
                    ? tr(context, 'Unmute', '음소거 해제')
                    : tr(context, 'Mute', '음소거'),
                icon: Icon(
                  muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
                ),
                onPressed: () => desk.send('audio.mute', {
                  'ids': apps.map((a) => a['id']).toList(),
                  'muted': !muted,
                }),
              ),
              Expanded(
                child: DeskSlider(
                  value: volume,
                  change: (v) => desk.send('audio.volume', {
                    'ids': apps.map((a) => a['id']).toList(),
                    'value': v,
                  }),
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(percent(volume), textAlign: TextAlign.end),
              ),
            ],
          ),
          if (peaks)
            LinearProgressIndicator(
              value: peak,
              minHeight: 3,
              semanticsLabel: tr(context, 'Audio peak', '오디오 피크'),
            ),
        ],
      ),
    );
  }
}

class OutputDevices extends StatelessWidget {
  const OutputDevices(this.desk, {super.key});
  final DeskConnection desk;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: desk.audio,
    builder: (context, audio, _) {
      final outputs = (audio?['outputs'] as List? ?? []).cast<Data>();
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle(
              Icons.headphones_outlined,
              tr(context, 'Output devices', '출력 장치'),
            ),
            for (final output in outputs)
              Column(
                key: ValueKey(output['id']),
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(output['name'] as String),
                    trailing: output['id'] == audio?['deviceId']
                        ? const Icon(Icons.check_circle_outline)
                        : TextButton(
                            onPressed: () => desk.send('audio.device.select', {
                              'id': output['id'],
                            }),
                            child: Text(tr(context, 'Select', '선택')),
                          ),
                  ),
                  DeskSlider(
                    value: numeric(output['volume']),
                    change: (v) => desk.send('audio.volume', {
                      'output': output['id'],
                      'value': v,
                    }),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}
