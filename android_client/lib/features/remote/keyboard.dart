import 'package:flutter/material.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

class TextDelta {
  const TextDelta(this.erase, this.text);
  final int erase;
  final String text;

  factory TextDelta.between(String sent, String next) {
    final before = sent.characters.toList();
    final after = next.characters.toList();
    var prefix = 0;
    while (prefix < before.length &&
        prefix < after.length &&
        before[prefix] == after[prefix]) {
      prefix++;
    }
    return TextDelta(before.length - prefix, after.skip(prefix).join());
  }
}

class RemoteKeyboard extends StatefulWidget {
  const RemoteKeyboard(this.desk, {super.key, required this.ready});
  final DeskConnection desk;
  final bool ready;
  @override
  State<RemoteKeyboard> createState() => _RemoteKeyboardState();
}

class _RemoteKeyboardState extends State<RemoteKeyboard> {
  final editor = TextEditingController();
  final mods = <int>[];
  bool live = false;
  bool pcMode = false;
  bool showOptions = false;
  String sent = '';
  String anchor = '';
  String? problem;

  bool push(String text, int erase) {
    if (text.isEmpty && erase == 0) return true;
    if (!widget.ready || text.length > 1024 || erase > 128) return false;
    return widget.desk.send('input.keyboard.text', {
      'text': text,
      'erase': erase,
    }, input: true);
  }

  void changed() {
    if (!live || !widget.ready) return;
    final v = editor.value;
    if (v.composing.isValid && !v.composing.isCollapsed) return;
    final text = v.text.replaceAll('\r', '');
    if (!text.startsWith(anchor)) {
      setState(
        () => problem = tr(
          context,
          'Start a new live entry to edit earlier text.',
          '이전 내용을 수정하려면 새 실시간 입력을 시작하세요.',
        ),
      );
      return;
    }
    final next = text.substring(anchor.length);
    final delta = TextDelta.between(sent, next);
    if (!push(delta.text, delta.erase)) {
      setState(
        () => problem = tr(
          context,
          'Text could not be sent.',
          '텍스트를 전송할 수 없습니다.',
        ),
      );
      return;
    }
    if (sent != next && problem != null) setState(() => problem = null);
    sent = next;
    if (sent.characters.length >= 110 || sent.length >= 850) {
      final keep = sent.characters.takeLast(32).join();
      anchor = text.substring(0, text.length - keep.length);
      sent = keep;
    }
  }

  void reset() {
    sent = anchor = '';
    problem = null;
    final oldLive = live;
    live = false;
    editor.clear();
    live = oldLive;
  }

  void key(int key) {
    final keys = <int>{...mods, key}.toList();
    if (widget.desk.send('input.keyboard.shortcut', {
      'keys': keys,
    }, input: true)) {
      setState(mods.clear);
    }
  }

  @override
  void initState() {
    super.initState();
    editor.addListener(changed);
  }

  @override
  void didUpdateWidget(covariant RemoteKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.ready && oldWidget.ready) reset();
  }

  @override
  void dispose() {
    editor.removeListener(changed);
    editor.dispose();
    super.dispose();
  }

  Widget command(BuildContext context, String label, int code) {
    final mod = const [17, 16, 18, 91].contains(code);
    if (mod) {
      return FilterChip(
        label: Text(label),
        selected: mods.contains(code),
        onSelected: !widget.ready
            ? null
            : (selected) {
                setState(() {
                  if (selected && mods.length < 3) mods.add(code);
                  if (!selected) mods.remove(code);
                });
              },
      );
    }
    return OutlinedButton(
      onPressed: widget.ready ? () => key(code) : null,
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final basics = <(String, int)>[
      ('Ctrl', 17),
      ('Shift', 16),
      ('Alt', 18),
      ('Win', 91),
      ('Esc', 27),
      ('Tab', 9),
      ('←', 37),
      ('↑', 38),
      ('↓', 40),
      ('→', 39),
      ('⌫', 8),
      ('Enter', 13),
    ];
    final extended = <(String, int)>[
      ('Caps', 20),
      ('한/영', 21),
      ('Ins', 45),
      ('Del', 46),
      ('Home', 36),
      ('End', 35),
      ('PgUp', 33),
      ('PgDn', 34),
      ('PrtSc', 44),
      ('Space', 32),
      for (var i = 1; i <= 12; i++) ('F$i', 111 + i),
      for (var i = 0; i < 10; i++) ('$i', 48 + i),
      for (final c in 'QWERTYUIOPASDFGHJKLZXCVBNM'.codeUnits)
        (String.fromCharCode(c), c),
      ('-', 189),
      ('=', 187),
      (',', 188),
      ('.', 190),
      ('/', 191),
      (';', 186),
      ('[', 219),
      (']', 221),
      ("'", 222),
      ('\\', 220),
    ];
    final options = <Widget>[
      Row(
        children: [
          Expanded(
            child: Text(
              pcMode
                  ? tr(context, 'PC keys', 'PC 키')
                  : tr(context, 'Phone keyboard', '휴대전화 키보드'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: pcMode
                ? tr(context, 'Use phone keyboard', '휴대전화 키보드 사용')
                : tr(context, 'Use PC keyboard', 'PC 키보드 사용'),
            onPressed: () {
              FocusScope.of(context).unfocus();
              setState(() {
                pcMode = !pcMode;
                mods.clear();
                reset();
              });
            },
            icon: Icon(
              pcMode ? Icons.keyboard_alt_outlined : Icons.apps_outlined,
            ),
          ),
        ],
      ),
      SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final (label, code) in basics)
              Padding(
                padding: const EdgeInsets.only(right: 5),
                child: command(context, label, code),
              ),
          ],
        ),
      ),
    ];
    return Panel(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pcMode) ...[
            ...options,
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final (label, code) in extended)
                  command(context, label, code),
              ],
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: editor,
                    enabled: widget.ready,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    minLines: 1,
                    maxLines: 2,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: tr(
                        context,
                        'Enter text for the PC',
                        'PC에 입력할 텍스트',
                      ),
                      errorText: problem,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: live
                      ? tr(context, 'New live entry', '새 실시간 입력')
                      : tr(context, 'Send text', '텍스트 보내기'),
                  onPressed: !widget.ready
                      ? null
                      : () {
                          if (live) {
                            setState(reset);
                            return;
                          }
                          final value = editor.value;
                          if (value.composing.isValid &&
                              !value.composing.isCollapsed) {
                            // The compose action sends the complete field as displayed.
                            FocusScope.of(context).unfocus();
                          }
                          if (push(value.text.replaceAll('\r', ''), 0)) {
                            setState(reset);
                          } else {
                            setState(
                              () => problem = tr(
                                context,
                                'Use up to 1,024 UTF-16 units per send.',
                                '한 번에 UTF-16 코드 단위 1,024개까지 보낼 수 있습니다.',
                              ),
                            );
                          }
                        },
                  icon: Icon(live ? Icons.restart_alt : Icons.send_outlined),
                ),
                IconButton(
                  tooltip: showOptions
                      ? tr(context, 'Hide keyboard options', '키보드 옵션 닫기')
                      : tr(context, 'Keyboard options', '키보드 옵션'),
                  isSelected: showOptions,
                  onPressed: () => setState(() => showOptions = !showOptions),
                  icon: const Icon(Icons.more_horiz),
                ),
              ],
            ),
            if (showOptions) ...[
              Row(
                children: [
                  Switch(
                    value: live,
                    onChanged: !widget.ready
                        ? null
                        : (value) => setState(() {
                            reset();
                            live = value;
                          }),
                  ),
                  Flexible(
                    child: Text(
                      live
                          ? tr(context, 'Live input', '실시간 입력')
                          : tr(context, 'Compose and send', '작성 후 보내기'),
                    ),
                  ),
                ],
              ),
              ...options,
            ],
          ],
        ],
      ),
    );
  }
}
