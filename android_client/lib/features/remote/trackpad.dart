import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

class Trackpad extends StatefulWidget {
  const Trackpad(
    this.desk, {
    super.key,
    this.sensitivity = 1.45,
    this.reverse = false,
    this.tap = true,
    this.haptic = true,
    this.scrollSensitivity = 1,
  });
  final DeskConnection desk;
  final double sensitivity;
  final bool reverse;
  final bool tap;
  final bool haptic;
  final double scrollSensitivity;
  @override
  State<Trackpad> createState() => _TrackpadState();
}

class _TrackpadState extends State<Trackpad> {
  final points = <int, Offset>{};
  final stopwatch = Stopwatch();
  Timer? frame;
  Timer? inertia;
  Offset cursor = Offset.zero;
  Offset wheel = Offset.zero;
  Offset travel = Offset.zero;
  Offset lastScroll = Offset.zero;
  int fingers = 0;
  bool drag = false;
  bool secondTap = false;
  bool precision = false;
  bool pinch = false;
  double spread = 0;
  double pinchAmount = 0;
  DateTime? lastTap;
  DateTime? lastMotion;

  bool emit(String name, Data p) =>
      widget.desk.send('input.$name', p, input: true);
  void click(int button) {
    if (widget.desk.allows(4) &&
        emit('mouse.click', {'button': button}) &&
        widget.haptic) {
      unawaited(HapticFeedback.selectionClick());
    }
  }

  void down(PointerDownEvent e) {
    if (!widget.desk.inputReady.value || !widget.desk.allows(4)) return;
    inertia?.cancel();
    if (points.isEmpty) {
      stopwatch
        ..reset()
        ..start();
      travel = Offset.zero;
      fingers = 0;
      pinch = false;
      pinchAmount = 0;
      lastScroll = Offset.zero;
      secondTap =
          widget.tap &&
          lastTap != null &&
          DateTime.now().difference(lastTap!).inMilliseconds < 290;
    }
    flush();
    points[e.pointer] = e.localPosition;
    fingers = max(fingers, points.length);
    if (points.length == 2) {
      if (drag) {
        emit('mouse.button', {'button': 0, 'down': false});
        drag = false;
      }
      travel = Offset.zero;
      spread = (points.values.first - points.values.last).distance;
    }
    if (points.length >= 3) travel = Offset.zero;
  }

  void move(PointerMoveEvent e) {
    final prior = points[e.pointer];
    if (prior == null) return;
    final delta = e.localPosition - prior;
    points[e.pointer] = e.localPosition;
    travel += delta;
    if (points.length == 1 && fingers == 1) {
      if (secondTap && !drag && travel.distance > 5) {
        flush();
        drag = emit('mouse.button', {'button': 0, 'down': true});
      }
      final speed = precision
          ? .4
          : widget.sensitivity * (1 + min(delta.distance / 16, .6));
      cursor += delta * speed;
    } else if (points.length == 2 && fingers == 2) {
      final currentSpread = (points.values.first - points.values.last).distance;
      if (!pinch &&
          travel.distance < 16 &&
          (currentSpread - spread).abs() > 15 &&
          widget.desk.allows(8)) {
        pinch = true;
        wheel = Offset.zero;
        pinchAmount = 0;
      }
      if (pinch) {
        pinchAmount += currentSpread - spread;
        if (pinchAmount.abs() >= 14) {
          final tick = pinchAmount > 0 ? 120 : -120;
          emit('gesture.zoom', {'step': tick});
          pinchAmount = 0;
        }
        spread = currentSpread;
      } else {
        final step =
            delta * ((widget.reverse ? 1 : -1) * 5 * widget.scrollSensitivity);
        wheel += Offset(step.dx, -step.dy);
        lastScroll = Offset(step.dx, -step.dy);
        lastMotion = DateTime.now();
      }
    }
    frame ??= Timer(const Duration(milliseconds: 10), () {
      frame = null;
      flush();
    });
  }

  void flush() {
    final x = cursor.dx.truncate().clamp(-500, 500);
    final y = cursor.dy.truncate().clamp(-500, 500);
    if (x != 0 || y != 0) {
      emit('mouse.move', {'x': x, 'y': y});
      cursor = Offset(
        cursor.dx - cursor.dx.truncate(),
        cursor.dy - cursor.dy.truncate(),
      );
    }
    final h = wheel.dx.truncate().clamp(-1200, 1200);
    final v = wheel.dy.truncate().clamp(-1200, 1200);
    if (h != 0 || v != 0) {
      emit('mouse.scroll', {'x': h, 'y': v});
      wheel = Offset(
        wheel.dx - wheel.dx.truncate(),
        wheel.dy - wheel.dy.truncate(),
      );
    }
  }

  void up(PointerEvent e, {bool cancelled = false}) {
    if (points.remove(e.pointer) == null) return;
    if (cancelled) {
      reset();
      return;
    }
    if (points.isNotEmpty) return;
    flush();
    if (drag) {
      emit('mouse.button', {'button': 0, 'down': false});
      drag = false;
    } else if (widget.tap &&
        !pinch &&
        travel.distance < 9 &&
        stopwatch.elapsedMilliseconds < 270 &&
        fingers <= 2) {
      click(fingers == 1 ? 0 : 1);
      lastTap = fingers == 1 && !secondTap ? DateTime.now() : null;
    } else if (fingers >= 3 &&
        fingers <= 4 &&
        travel.distance > 78 &&
        widget.desk.allows(8)) {
      final horizontal = travel.dx.abs() > travel.dy.abs();
      final right = travel.dx > 0;
      final keys = horizontal
          ? (fingers == 4
                ? [91, 17, right ? 39 : 37]
                : (right ? [18, 9] : [18, 16, 9]))
          : (fingers == 3 ? [91, travel.dy < 0 ? 9 : 68] : <int>[]);
      if (keys.isNotEmpty) emit('keyboard.shortcut', {'keys': keys});
    } else if (fingers == 2 &&
        !pinch &&
        lastMotion != null &&
        DateTime.now().difference(lastMotion!).inMilliseconds < 42) {
      var momentum = lastScroll;
      inertia = Timer.periodic(const Duration(milliseconds: 16), (timer) {
        momentum *= .83;
        if (momentum.distance < 1.5 || !widget.desk.inputReady.value) {
          timer.cancel();
          return;
        }
        wheel += momentum;
        flush();
      });
    }
    stopwatch.stop();
  }

  void reset() {
    frame?.cancel();
    frame = null;
    inertia?.cancel();
    points.clear();
    cursor = wheel = Offset.zero;
    if (drag) emit('mouse.button', {'button': 0, 'down': false});
    drag = false;
    lastTap = null;
  }

  @override
  void initState() {
    super.initState();
    widget.desk.inputReady.addListener(onReady);
  }

  void onReady() {
    if (!widget.desk.inputReady.value) reset();
  }

  @override
  void dispose() {
    widget.desk.inputReady.removeListener(onReady);
    reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ValueListenableBuilder(
      valueListenable: widget.desk.inputReady,
      builder: (context, ready, _) {
        final active = ready && widget.desk.allows(4);
        return Panel(
          padding: EdgeInsets.zero,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: down,
                onPointerMove: move,
                onPointerUp: up,
                onPointerCancel: (e) => up(e, cancelled: true),
                child: Semantics(
                  label: tr(
                    context,
                    'Trackpad. Two fingers to scroll.',
                    '트랙패드. 두 손가락으로 스크롤.',
                  ),
                  child: CustomPaint(
                    painter: _Dots(
                      colors.outlineVariant.withValues(alpha: .62),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.touch_app_outlined,
                            color: colors.primary,
                            size: 30,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            active
                                ? tr(context, 'Trackpad', '트랙패드')
                                : tr(
                                    context,
                                    'Input unavailable',
                                    '원격 입력 사용 불가',
                                  ),
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 5,
                right: 5,
                child: IconButton(
                  tooltip: tr(context, 'Precision mode', '정밀 이동'),
                  isSelected: precision,
                  onPressed: active
                      ? () => setState(() => precision = !precision)
                      : null,
                  icon: const Icon(Icons.gps_not_fixed),
                  selectedIcon: const Icon(Icons.gps_fixed),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Dots extends CustomPainter {
  _Dots(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..color = color;
    final rounded = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(22),
    );
    canvas.save();
    canvas.clipRRect(rounded);
    for (var x = 15.0; x < size.width; x += 16) {
      for (var y = 15.0; y < size.height; y += 16) {
        final center = Offset(x, y) - size.center(Offset.zero);
        if (center.dx.abs() > 72 || center.dy.abs() > 46) {
          canvas.drawCircle(Offset(x, y), 1, brush);
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Dots old) => old.color != color;
}

class MouseButtons extends StatelessWidget {
  const MouseButtons(this.desk, {super.key});
  final DeskConnection desk;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: desk.inputReady,
    builder: (context, ready, _) => Row(
      children: [
        for (final (button, label) in [
          (0, tr(context, 'Left', '왼쪽')),
          (2, tr(context, 'Middle', '가운데')),
          (1, tr(context, 'Right', '오른쪽')),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _MouseButton(desk, button, label, ready && desk.allows(4)),
            ),
          ),
      ],
    ),
  );
}

class _MouseButton extends StatefulWidget {
  const _MouseButton(this.desk, this.button, this.label, this.enabled);
  final DeskConnection desk;
  final int button;
  final String label;
  final bool enabled;
  @override
  State<_MouseButton> createState() => _MouseButtonState();
}

class _MouseButtonState extends State<_MouseButton> {
  int? held;
  void release() {
    if (held == null) return;
    held = null;
    widget.desk.send('input.mouse.button', {
      'button': widget.button,
      'down': false,
    }, input: true);
  }

  @override
  void dispose() {
    release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: widget.label,
      enabled: widget.enabled,
      onTap: widget.enabled
          ? () => widget.desk.send('input.mouse.click', {
              'button': widget.button,
            }, input: true)
          : null,
      child: Listener(
        onPointerDown: widget.enabled
            ? (e) {
                if (held == null &&
                    widget.desk.send('input.mouse.button', {
                      'button': widget.button,
                      'down': true,
                    }, input: true)) {
                  setState(() => held = e.pointer);
                }
              }
            : null,
        onPointerUp: (e) {
          if (e.pointer == held) setState(release);
        },
        onPointerCancel: (e) {
          if (e.pointer == held) setState(release);
        },
        child: ExcludeSemantics(
          child: Container(
            alignment: Alignment.center,
            height: 48,
            decoration: BoxDecoration(
              color: held == null
                  ? colors.surfaceContainer
                  : colors.primaryContainer,
              border: Border.all(color: colors.outlineVariant),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                color: widget.enabled
                    ? colors.onSurface
                    : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
