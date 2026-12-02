import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

class MusicCard extends StatelessWidget {
  const MusicCard(this.desk, {super.key});
  final DeskConnection desk;

  void media(String command, [double? value]) =>
      desk.send('media.control', {'command': command, 'value': value});

  Future<void> search(BuildContext context) async {
    var query = '';
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr(context, 'Search YouTube Music', 'YouTube Music 검색')),
        content: TextField(
          autofocus: true,
          maxLength: 160,
          onChanged: (value) => query = value,
          onSubmitted: (value) {
            if (value.trim().isEmpty) return;
            desk.send('media.control', {
              'command': 'search',
              'argument': value.trim(),
            });
            Navigator.pop(context);
          },
          decoration: InputDecoration(
            hintText: tr(context, 'Song, artist or album', '곡, 아티스트 또는 앨범'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr(context, 'Cancel', '취소')),
          ),
          FilledButton(
            onPressed: () {
              if (query.trim().isEmpty) return;
              desk.send('media.control', {
                'command': 'search',
                'argument': query.trim(),
              });
              Navigator.pop(context);
            },
            child: Text(tr(context, 'Search on PC', 'PC에서 검색')),
          ),
        ],
      ),
    );
  }

  void options(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ValueListenableBuilder(
        valueListenable: desk.track,
        builder: (context, track, _) {
          final supported = (track?['controls'] as List? ?? []).cast<String>();
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (supported.contains('volume')) ...[
                  Text(tr(context, 'YouTube Music volume', 'YouTube Music 볼륨')),
                  DeskSlider(
                    value: numeric(track?['volume']),
                    change: (v) => media('volume', v),
                  ),
                ],
                for (final (id, icon, label) in [
                  (
                    'like',
                    Icons.thumb_up_outlined,
                    tr(context, 'Like or unlike', '좋아요 또는 취소'),
                  ),
                  ('shuffle', Icons.shuffle, tr(context, 'Shuffle', '셔플')),
                  ('repeat', Icons.repeat, tr(context, 'Repeat', '반복')),
                  (
                    'focus',
                    Icons.open_in_new,
                    tr(context, 'Focus PC player', 'PC 플레이어로 전환'),
                  ),
                ])
                  if (supported.contains(id))
                    ListTile(
                      leading: Icon(icon),
                      title: Text(label),
                      onTap: () => media(id),
                    ),
              ],
            ),
          );
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: desk.track,
    builder: (context, track, _) {
      final theme = Theme.of(context);
      final supported = (track?['controls'] as List? ?? []).cast<String>();
      final playing = track?['playing'] == true;
      final transport = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: tr(context, 'Previous', '이전 곡'),
            icon: const Icon(Icons.skip_previous),
            onPressed: supported.contains('previous')
                ? () => media('previous')
                : null,
          ),
          IconButton.filled(
            tooltip: playing
                ? tr(context, 'Pause', '일시정지')
                : tr(context, 'Play', '재생'),
            icon: Icon(playing ? Icons.pause : Icons.play_arrow),
            onPressed: supported.contains('toggle')
                ? () => media('toggle')
                : null,
          ),
          IconButton(
            tooltip: tr(context, 'Next', '다음 곡'),
            icon: const Icon(Icons.skip_next),
            onPressed: supported.contains('next') ? () => media('next') : null,
          ),
        ],
      );
      return Panel(
        padding: const EdgeInsets.fromLTRB(14, 4, 10, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SectionTitle(
                    Icons.music_note_outlined,
                    'YouTube Music',
                  ),
                ),
                if (supported.contains('search'))
                  IconButton(
                    tooltip: tr(
                      context,
                      'Search YouTube Music',
                      'YouTube Music 검색',
                    ),
                    icon: const Icon(Icons.search),
                    onPressed: () => search(context),
                  ),
                if (supported.any(
                  const {
                    'volume',
                    'like',
                    'shuffle',
                    'repeat',
                    'focus',
                  }.contains,
                ))
                  IconButton(
                    tooltip: tr(context, 'Playback options', '재생 옵션'),
                    icon: const Icon(Icons.more_horiz),
                    onPressed: () => options(context),
                  ),
              ],
            ),
            if (track == null)
              Padding(
                padding: const EdgeInsets.only(top: 8, right: 4, bottom: 10),
                child: Text(
                  tr(
                    context,
                    'Play a song on YouTube Music in Chrome on the PC.',
                    'PC의 Chrome에서 YouTube Music 곡을 재생하세요.',
                  ),
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              )
            else ...[
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (context, size) {
                  final tight = size.maxWidth < 255;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _Artwork(desk, dimension: tight ? 60 : 88),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track['title'] as String,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge,
                                ),
                                if ((track['artist'] as String).isNotEmpty)
                                  Text(
                                    track['artist'] as String,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                if (!tight) transport,
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (tight) Center(child: transport),
                    ],
                  );
                },
              ),
              _Timeline(
                track: track,
                seek: supported.contains('seek')
                    ? (value) => media('seek', value)
                    : null,
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _Artwork extends StatelessWidget {
  const _Artwork(this.desk, {required this.dimension});
  final DeskConnection desk;
  final double dimension;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: dimension,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ValueListenableBuilder(
        valueListenable: desk.artwork,
        builder: (context, bytes, _) {
          final colors = Theme.of(context).colorScheme;
          final fallback = SizedBox.expand(
            child: ColoredBox(
              color: colors.primaryContainer,
              child: Icon(
                Icons.graphic_eq,
                size: dimension * .38,
                color: colors.onPrimaryContainer,
              ),
            ),
          );
          return AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            child: bytes == null
                ? fallback
                : Image.memory(
                    bytes,
                    semanticLabel: tr(context, 'Album artwork', '앨범 아트'),
                    key: ObjectKey(bytes),
                    fit: BoxFit.cover,
                    width: dimension,
                    height: dimension,
                    cacheWidth: 400,
                    errorBuilder: (_, _, _) => fallback,
                  ),
          );
        },
      ),
    ),
  );
}

class _Timeline extends StatefulWidget {
  const _Timeline({required this.track, required this.seek});
  final Data track;
  final ValueChanged<double>? seek;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (widget.track['playing'] == true) setState(() {});
    });
  }

  String clock(double seconds) {
    final value = seconds.floor();
    final minutes = value ~/ 60;
    return '$minutes:${(value % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final duration = numeric(track['duration']);
    if (duration <= 0) return const SizedBox.shrink();
    final elapsed = track['playing'] == true
        ? max(
                0,
                DateTime.now()
                    .difference(track['seen'] as DateTime)
                    .inMilliseconds,
              ) /
              1000
        : 0.0;
    final current = (numeric(track['position']) + elapsed).clamp(0.0, duration);
    final seek = widget.seek;
    return Row(
      children: [
        _TimeLabel(clock(current)),
        Expanded(
          child: seek == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: LinearProgressIndicator(value: current / duration),
                )
              : DeskSlider(
                  value: current / duration,
                  live: false,
                  change: (p) => seek(p * duration),
                ),
        ),
        _TimeLabel(clock(duration), trailing: true),
      ],
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }
}

class _TimeLabel extends StatelessWidget {
  const _TimeLabel(this.text, {this.trailing = false});
  final String text;
  final bool trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 38,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: trailing ? Alignment.centerRight : Alignment.centerLeft,
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}
