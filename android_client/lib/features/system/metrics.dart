import 'dart:math';
import 'package:flutter/material.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

typedef _Point = ({
  int time,
  double? cpu,
  double? ram,
  double? down,
  double? up,
});

class MetricHistory extends ChangeNotifier {
  MetricHistory(this.desk) {
    desk.system.addListener(_record);
    _record();
  }

  final DeskConnection desk;
  final _clock = Stopwatch()..start();
  final _points = <_Point>[];
  Data? get latest => desk.system.value;

  void _record() {
    final data = latest;
    if (data == null) {
      _points.clear();
    } else {
      final now = _clock.elapsedMilliseconds;
      _points.removeWhere((point) => point.time < now - 60000);
      _points.add((
        time: now,
        cpu: _measure(data['cpu']),
        ram: _measure(data['ram']),
        down: _measure(data['download']),
        up: _measure(data['upload']),
      ));
    }
    notifyListeners();
  }

  @override
  void dispose() {
    desk.system.removeListener(_record);
    super.dispose();
  }
}

double? _measure(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value.toDouble() : null;

class HomeVitals extends StatelessWidget {
  const HomeVitals(this.history, {super.key, required this.openSystem});
  final MetricHistory history;
  final VoidCallback openSystem;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: history,
    builder: (_, _) => _MetricPanel(history, openSystem: openSystem),
  );
}

class Metrics extends StatelessWidget {
  const Metrics(this.history, {super.key});
  final MetricHistory history;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: history,
    builder: (context, _) => LayoutBuilder(
      builder: (context, size) {
        final wide = size.maxWidth >= 690;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final minimum = (wide ? 260.0 : 450.0) + max(0.0, textScale - 1) * 140;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
          child: SizedBox(
            height: max(minimum, size.maxHeight - 22),
            child: Column(
              children: [
                if (wide)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 6, child: _MetricPanel(history)),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 5,
                          child: _MetricPanel(history, network: true),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Expanded(flex: 6, child: _MetricPanel(history)),
                  const SizedBox(height: 10),
                  Expanded(
                    flex: 4,
                    child: _MetricPanel(history, network: true),
                  ),
                ],
                const SizedBox(height: 10),
                _Uptime(history.latest?['uptime'] as int?),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _MetricPanel extends StatelessWidget {
  const _MetricPanel(this.history, {this.openSystem, this.network = false});
  final MetricHistory history;
  final VoidCallback? openSystem;
  final bool network;

  @override
  Widget build(BuildContext context) {
    final data = history.latest;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = network
        ? tr(context, 'Network', '네트워크')
        : openSystem == null
        ? tr(context, 'Performance', '성능')
        : tr(context, 'PC at a glance', 'PC 한눈에 보기');
    final down = _rate(data?['download']);
    final up = _rate(data?['upload']);
    final ramTotal = _measure(data?['ramTotal']);
    final memoryUnit = ramTotal == null || openSystem != null
        ? null
        : '${(ramTotal / 1073741824).toStringAsFixed(1)} GiB';
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
              if (openSystem != null)
                IconButton(
                  tooltip: tr(context, 'Open system', '시스템 열기'),
                  onPressed: openSystem,
                  icon: const Icon(Icons.arrow_outward_rounded, size: 20),
                )
              else
                Text(
                  tr(context, 'Last minute', '최근 1분'),
                  style: theme.textTheme.labelSmall,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Reading(
                  network ? tr(context, 'Receive', '수신') : 'CPU',
                  network ? down.$1 : _percent(data?['cpu']),
                  colors.primary,
                  icon: network ? Icons.south_rounded : null,
                  unit: network ? down.$2 : null,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _Reading(
                  network
                      ? tr(context, 'Send', '송신')
                      : tr(context, 'Memory', '메모리'),
                  network ? up.$1 : _percent(data?['ram']),
                  colors.tertiary,
                  icon: network ? Icons.north_rounded : null,
                  unit: network ? up.$2 : memoryUnit,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ExcludeSemantics(
              child: CustomPaint(
                painter: _HistoryPainter(
                  [...history._points],
                  network,
                  colors.primary,
                  colors.tertiary,
                  colors.outlineVariant,
                ),
                child: const SizedBox(height: 54),
              ),
            ),
          ),
          if (openSystem != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _RateSummary(
                    tr(context, 'Receive', '수신'),
                    Icons.south_rounded,
                    down,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _RateSummary(
                    tr(context, 'Send', '송신'),
                    Icons.north_rounded,
                    up,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading(this.label, this.value, this.color, {this.icon, this.unit});
  final String label, value;
  final Color color;
  final IconData? icon;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (icon != null)
              Icon(icon, size: 14, color: color)
            else
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              letterSpacing: -1.2,
              height: 1.1,
            ),
          ),
        ),
        if (unit != null)
          Text(
            unit!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class _RateSummary extends StatelessWidget {
  const _RateSummary(this.label, this.icon, this.rate);
  final String label;
  final IconData icon;
  final (String, String?) rate;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Row(
      children: [
        Icon(
          icon,
          size: 15,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            [rate.$1, ?rate.$2].join(' '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      ],
    ),
  );
}

class _Uptime extends StatelessWidget {
  const _Uptime(this.seconds);
  final int? seconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.schedule, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr(context, 'Uptime', '가동 시간'),
              style: theme.textTheme.titleMedium,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                seconds == null ? '—' : _duration(context, seconds!),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _percent(Object? value) =>
    _measure(value) == null ? '—' : percent(value);

(String, String?) _rate(Object? value) {
  final rate = _measure(value);
  if (rate == null) return ('—', null);
  final kb = rate / 1024;
  return kb >= 1024
      ? ((kb / 1024).toStringAsFixed(1), 'MiB/s')
      : (kb.toStringAsFixed(1), 'KiB/s');
}

String _duration(BuildContext context, int seconds) {
  final days = seconds ~/ 86400;
  final hours = seconds ~/ 3600 % 24;
  final minutes = seconds ~/ 60 % 60;
  final clock =
      '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  return days > 0 ? '${tr(context, '$days d', '$days일')} $clock' : clock;
}

class _HistoryPainter extends CustomPainter {
  const _HistoryPainter(
    this.points,
    this.network,
    this.primary,
    this.secondary,
    this.grid,
  );
  final List<_Point> points;
  final bool network;
  final Color primary, secondary, grid;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 4 || size.height < 4) return;
    final rect = Rect.fromLTWH(2, 2, size.width - 4, size.height - 4);
    final guide = Paint()
      ..color = grid.withValues(alpha: .7)
      ..strokeWidth = .7;
    for (var i = 0; i <= 3; i++) {
      final y = rect.top + i * rect.height / 3;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), guide);
    }
    if (points.isEmpty) return;
    final interval = (points.last.time - points.first.time).clamp(5000, 60000);
    final start = points.last.time - interval;
    final peak = network
        ? points.fold(
            1024.0,
            (maxRate, p) => max(maxRate, max(p.down ?? 0, p.up ?? 0)),
          )
        : 1.0;

    void series(double? Function(_Point) read, Color color) {
      final trace = Paint()
        ..color = color
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.round;
      Offset? previous;
      int? lastTime;
      for (final sample in points) {
        final value = read(sample);
        if (value == null) {
          previous = null;
          continue;
        }
        final current = Offset(
          rect.left + (sample.time - start) * rect.width / interval,
          rect.bottom - (value / peak).clamp(0.0, 1.0) * rect.height,
        );
        if (previous == null || sample.time - lastTime! > 5200) {
          canvas.drawCircle(current, 1.6, trace);
        } else {
          canvas.drawLine(previous, current, trace);
        }
        previous = current;
        lastTime = sample.time;
      }
    }

    series((p) => network ? p.up : p.ram, secondary);
    series((p) => network ? p.down : p.cpu, primary);
  }

  @override
  bool shouldRepaint(_HistoryPainter old) =>
      old.points != points ||
      old.network != network ||
      old.primary != primary ||
      old.secondary != secondary ||
      old.grid != grid;
}
