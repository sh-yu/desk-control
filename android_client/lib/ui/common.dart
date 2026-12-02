import 'package:flutter/material.dart';

String tr(BuildContext context, String en, String ko) =>
    Localizations.localeOf(context).languageCode == 'ko' ? ko : en;
double numeric(dynamic value) => (value as num?)?.toDouble() ?? 0;
String percent(dynamic value) => '${(numeric(value) * 100).round()}%';

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.icon, this.label, {super.key, this.trailing});
  final IconData icon;
  final String label;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 19, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Text(label, style: Theme.of(context).textTheme.titleMedium),
      ),
      ?trailing,
    ],
  );
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel(this.icon, this.title, this.body, {super.key, this.action});
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 30, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          body,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

class PageList extends StatelessWidget {
  const PageList({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ListView.separated(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    itemCount: children.length,
    separatorBuilder: (_, _) => const SizedBox(height: 10),
    itemBuilder: (_, index) => children[index],
  );
}

class DeskSlider extends StatefulWidget {
  const DeskSlider({
    super.key,
    required this.value,
    required this.change,
    this.label,
    this.live = true,
  });
  final double value;
  final ValueChanged<double> change;
  final String? label;
  final bool live;
  @override
  State<DeskSlider> createState() => _DeskSliderState();
}

class _DeskSliderState extends State<DeskSlider> {
  double? local;
  bool dragging = false;
  DateTime? last;
  DateTime? grace;

  @override
  void didUpdateWidget(covariant DeskSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!dragging &&
        (grace == null ||
            DateTime.now().isAfter(grace!) ||
            (widget.value - (local ?? widget.value)).abs() < .015)) {
      local = null;
    }
  }

  @override
  Widget build(BuildContext context) => Slider(
    value: (local ?? widget.value).clamp(0, 1),
    label: widget.label ?? percent(local ?? widget.value),
    onChangeStart: (_) => dragging = true,
    onChanged: (v) {
      setState(() => local = v);
      final now = DateTime.now();
      if (widget.live &&
          (last == null || now.difference(last!).inMilliseconds >= 70)) {
        last = now;
        widget.change(v);
      }
    },
    onChangeEnd: (v) {
      dragging = false;
      widget.change(v);
      grace = DateTime.now().add(const Duration(milliseconds: 400));
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        if (mounted &&
            !dragging &&
            grace != null &&
            DateTime.now().isAfter(grace!)) {
          setState(() => local = null);
        }
      });
    },
  );
}
