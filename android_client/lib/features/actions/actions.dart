import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

typedef _Shortcut = ({String name, List<int> keys});

class ActionsView extends StatefulWidget {
  const ActionsView(this.desk, {super.key});
  final DeskConnection desk;
  @override
  State<ActionsView> createState() => _ActionsViewState();
}

class _ActionsViewState extends State<ActionsView> {
  final prefs = SharedPreferencesAsync();
  static const storageKey = 'custom-shortcuts-v1';
  List<_Shortcut> custom = [];
  bool loading = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final loaded = <_Shortcut>[];
    try {
      for (final item in (await prefs.getStringList(storageKey) ?? []).take(
        40,
      )) {
        try {
          final data = jsonDecode(item) as Data;
          final name = data['name'] as String;
          final keys = (data['keys'] as List).cast<int>().toList();
          if (name.trim().isNotEmpty &&
              name.length <= 32 &&
              keys.isNotEmpty &&
              keys.length <= 4 &&
              keys.toSet().length == keys.length &&
              keys.every(
                (k) => keyNames.containsKey(k) || modifiers.containsKey(k),
              )) {
            loaded.add((name: name, keys: keys));
          }
        } on FormatException {
          // Skip invalid entries.
        } on TypeError {
          // Skip invalid entries.
        }
      }
    } on Exception {
      if (mounted) {
        notify(tr(context, 'Could not load shortcuts.', '단축키를 불러오지 못했습니다.'));
      }
    }
    if (mounted) {
      setState(() {
        custom = loaded;
        loading = false;
      });
    }
  }

  Future<void> save(List<_Shortcut> next) async {
    setState(() => saving = true);
    try {
      await prefs.setStringList(storageKey, [
        for (final item in next)
          jsonEncode({'name': item.name, 'keys': item.keys}),
      ]);
      if (mounted) setState(() => custom = next);
    } on Exception {
      if (mounted) {
        notify(tr(context, 'Could not save shortcut.', '단축키를 저장하지 못했습니다.'));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void notify(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> edit([int? index]) async {
    final result = await showDialog<_Shortcut>(
      context: context,
      builder: (_) => _Editor(initial: index == null ? null : custom[index]),
    );
    if (result == null || !mounted) return;
    final next = [...custom];
    if (index == null) {
      next.add(result);
    } else {
      next[index] = result;
    }
    await save(next);
  }

  Future<void> remove(int index) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr(context, 'Remove shortcut?', '단축키를 삭제할까요?')),
        content: Text(custom[index].name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(context, 'Cancel', '취소')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr(context, 'Remove', '삭제')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await save([...custom]..removeAt(index));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.desk.capabilities,
      widget.desk.inputReady,
    ]),
    builder: (context, _) {
      final desk = widget.desk;
      final available = desk.capabilities.value?['actions'];
      final defaults = (available as List? ?? []).cast<Data>();
      final keyboard = desk.allows(8);
      final ready = keyboard && desk.inputReady.value && available is List;
      final canAdd = keyboard && !loading && !saving && custom.length < 40;
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'My shortcuts', '내 단축키'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: canAdd ? () => edit() : null,
                    icon: const Icon(Icons.add),
                    label: Text(tr(context, 'Add', '추가')),
                  ),
                ],
              ),
            ),
          ),
          if (custom.isEmpty && !loading)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
              sliver: SliverToBoxAdapter(
                child: Text(
                  keyboard
                      ? tr(
                          context,
                          'Add a key combination you use often.',
                          '자주 쓰는 키 조합을 추가하세요.',
                        )
                      : tr(
                          context,
                          'PC keyboard access is required.',
                          'PC 키보드 권한이 필요합니다.',
                        ),
                ),
              ),
            ),
          if (custom.isNotEmpty)
            grid([
              for (var i = 0; i < custom.length; i++)
                _ActionTile(
                  Icons.keyboard_outlined,
                  custom[i].name,
                  describe(custom[i].keys),
                  run: ready
                      ? () => desk.send('input.keyboard.shortcut', {
                          'keys': custom[i].keys,
                        }, input: true)
                      : null,
                  menu: PopupMenuButton<String>(
                    tooltip: tr(context, 'Shortcut options', '단축키 옵션'),
                    enabled: !saving,
                    onSelected: (value) {
                      if (value == 'edit') {
                        edit(i);
                      } else {
                        remove(i);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(tr(context, 'Edit', '편집')),
                      ),
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(tr(context, 'Remove', '삭제')),
                      ),
                    ],
                  ),
                ),
            ]),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 16, 14, 10),
            sliver: SliverToBoxAdapter(
              child: Text(
                tr(context, 'PC actions', 'PC 액션'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          if (defaults.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              sliver: SliverToBoxAdapter(
                child: Text(
                  tr(
                    context,
                    'PC actions are unavailable.',
                    'PC 액션을 사용할 수 없습니다.',
                  ),
                ),
              ),
            )
          else
            grid([for (final item in defaults) builtIn(context, desk, item)]),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      );
    },
  );

  SliverPadding grid(List<Widget> tiles) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    sliver: SliverGrid(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 235,
        mainAxisExtent: 104,
        crossAxisSpacing: 9,
        mainAxisSpacing: 9,
      ),
      delegate: SliverChildListDelegate(tiles),
    ),
  );

  Widget builtIn(BuildContext context, DeskConnection desk, Data item) {
    final name = item['name'] as String;
    final keyboard = item['keyboard'] == true;
    final details = switch (item['id']) {
      'switch' => (Icons.swap_horiz, 'Switch apps', '창 전환'),
      'taskview' => (Icons.view_carousel_outlined, 'Task view', '작업 보기'),
      'desktop' => (Icons.desktop_windows_outlined, 'Show desktop', '바탕 화면'),
      'files' => (Icons.folder_open_outlined, 'File Explorer', '파일 탐색기'),
      'close-tab' => (Icons.tab_unselected, 'Close browser tab', '브라우저 탭 닫기'),
      'new-tab' => (Icons.add_box_outlined, 'New browser tab', '새 브라우저 탭'),
      'restore-tab' => (Icons.restore, 'Restore closed tab', '닫은 탭 다시 열기'),
      'address' => (Icons.link, 'Address bar', '주소창 선택'),
      'fullscreen' => (Icons.fullscreen, 'Full screen', '전체 화면'),
      'close' => (Icons.close, 'Close window', '창 닫기'),
      'back' => (Icons.arrow_back, 'Browser back', '브라우저 뒤로'),
      'forward' => (Icons.arrow_forward, 'Browser forward', '브라우저 앞으로'),
      'reload' => (Icons.refresh, 'Refresh', '새로고침'),
      'screenshot' => (
        Icons.screenshot_monitor_outlined,
        'Screenshot',
        '화면 캡처',
      ),
      'taskmgr' => (Icons.monitor_heart_outlined, 'Task Manager', '작업 관리자'),
      'notepad' => (Icons.description_outlined, 'Notepad', '메모장'),
      _ => (keyboard ? Icons.keyboard_outlined : Icons.open_in_new, name, name),
    };
    final label = tr(context, details.$2, details.$3);
    return _ActionTile(
      details.$1,
      label,
      keyboard && name != label ? name : '',
      run: keyboard && !desk.inputReady.value
          ? null
          : () {
              desk.send('action.execute', {'id': item['id']}, input: keyboard);
            },
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile(this.icon, this.label, this.hint, {this.run, this.menu});
  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback? run;
  final Widget? menu;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Material(
      color: c.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: c.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: InkWell(
              onTap: run,
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, 10, menu == null ? 12 : 32, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: run == null ? c.onSurfaceVariant : c.primary,
                    ),
                    const SizedBox(height: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    if (hint.isNotEmpty)
                      Text(
                        hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (menu != null) Positioned(right: 0, top: 0, child: menu!),
        ],
      ),
    );
  }
}

const modifiers = {17: 'Ctrl', 16: 'Shift', 18: 'Alt', 91: 'Win'};
final keyNames = <int, String>{
  for (var i = 65; i <= 90; i++) i: String.fromCharCode(i),
  for (var i = 0; i < 10; i++) 48 + i: '$i',
  for (var i = 1; i <= 12; i++) 111 + i: 'F$i',
  27: 'Esc',
  9: 'Tab',
  13: 'Enter',
  32: 'Space',
  8: 'Backspace',
  45: 'Insert',
  46: 'Delete',
  36: 'Home',
  35: 'End',
  33: 'Page Up',
  34: 'Page Down',
  37: '←',
  38: '↑',
  39: '→',
  40: '↓',
  44: 'Print Screen',
  186: ';',
  187: '=',
  188: ',',
  189: '-',
  190: '.',
  191: '/',
  192: '\u0060',
  219: '[',
  220: r'\',
  221: ']',
  222: "'",
};
String describe(List<int> keys) =>
    keys.map((code) => modifiers[code] ?? keyNames[code] ?? '?').join(' + ');

class _Editor extends StatefulWidget {
  const _Editor({this.initial});
  final _Shortcut? initial;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final name = TextEditingController(text: widget.initial?.name);
  late final selected = <int>{
    ...?widget.initial?.keys.where(modifiers.containsKey),
  };
  late int? key = widget.initial?.keys.last;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chord = [...modifiers.keys.where(selected.contains), ?key];
    return AlertDialog(
      title: Text(
        widget.initial == null
            ? tr(context, 'Add shortcut', '단축키 추가')
            : tr(context, 'Edit shortcut', '단축키 편집'),
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: name,
            maxLength: 32,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: tr(context, 'Button name', '버튼 이름'),
            ),
          ),
          Wrap(
            spacing: 5,
            children: [
              for (final entry in modifiers.entries)
                FilterChip(
                  label: Text(entry.value),
                  selected: selected.contains(entry.key),
                  onSelected: (value) => setState(() {
                    if (value && selected.length < 3) selected.add(entry.key);
                    if (!value) selected.remove(entry.key);
                  }),
                ),
            ],
          ),
          DropdownButtonFormField<int>(
            initialValue: key,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr(context, 'Key', '키 선택')),
            items: [
              for (final entry in keyNames.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) => setState(() => key = value),
          ),
          if (key != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(describe(chord)),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr(context, 'Cancel', '취소')),
        ),
        FilledButton(
          onPressed: key == null || name.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (
                  name: name.text.trim(),
                  keys: chord,
                )),
          child: Text(tr(context, 'Save', '저장')),
        ),
      ],
    );
  }
}
