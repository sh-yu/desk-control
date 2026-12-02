import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../networking/desk_connection.dart';
import '../../ui/common.dart';

enum DeskTheme { system, light, dark, oled, bedtime, artwork }

const tabIds = ['home', 'remote', 'audio', 'actions', 'system'];

final _macFormat = RegExp(
  r'^(?:[0-9a-f]{12}|[0-9a-f]{2}([:-])(?:[0-9a-f]{2}\1){4}[0-9a-f]{2})$',
  caseSensitive: false,
);

class DeskSettings extends ChangeNotifier {
  late final prefs = SharedPreferencesAsync();
  DeskTheme theme = DeskTheme.dark;
  bool remember = true;
  int defaultTab = 0;
  int lastTab = 0;
  bool reverse = false;
  bool tap = true;
  bool haptic = true;
  bool dock = false;
  double sensitivity = 1.45;
  double scroll = 1;
  String mac = '';
  String broadcast = '255.255.255.255';

  Future<void> load() async {
    final values = await prefs.getAll();
    final mode = values['theme'];
    theme = DeskTheme.values.firstWhere(
      (x) => x.name == mode,
      orElse: () => DeskTheme.dark,
    );
    remember = values['remember'] as bool? ?? true;
    defaultTab = (values['defaultTab'] as int? ?? 0).clamp(0, 4);
    lastTab = (values['lastTab'] as int? ?? 0).clamp(0, 4);
    reverse = values['reverse'] as bool? ?? false;
    tap = values['tap'] as bool? ?? true;
    haptic = values['haptic'] as bool? ?? true;
    dock = values['dock'] as bool? ?? false;
    sensitivity = (values['sensitivity'] as double? ?? 1.45).clamp(.4, 3);
    scroll = (values['scroll'] as double? ?? 1.0).clamp(.25, 3);
    mac = values['mac'] as String? ?? '';
    broadcast = values['broadcast'] as String? ?? '255.255.255.255';
  }

  void update(String key, Object value) {
    switch (key) {
      case 'theme':
        theme = value as DeskTheme;
      case 'remember':
        remember = value as bool;
      case 'defaultTab':
        defaultTab = value as int;
      case 'lastTab':
        lastTab = value as int;
      case 'reverse':
        reverse = value as bool;
      case 'tap':
        tap = value as bool;
      case 'haptic':
        haptic = value as bool;
      case 'dock':
        dock = value as bool;
      case 'sensitivity':
        sensitivity = value as double;
      case 'scroll':
        scroll = value as double;
      case 'mac':
        mac = value as String;
      case 'broadcast':
        broadcast = value as String;
    }
    switch (value) {
      case DeskTheme():
        unawaited(prefs.setString(key, value.name));
      case String():
        unawaited(prefs.setString(key, value));
      case bool():
        unawaited(prefs.setBool(key, value));
      case double():
        unawaited(prefs.setDouble(key, value));
      case int():
        unawaited(prefs.setInt(key, value));
    }
    if (key != 'lastTab') notifyListeners();
  }

  Future<void> wake() async {
    final hex = mac.replaceAll(RegExp(r'[:-]'), '');
    if (!RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(hex) ||
        (broadcast != '255.255.255.255' &&
            !DeskEndpoint.isLocalAddress(broadcast))) {
      throw const FormatException();
    }
    final address = [
      for (var i = 0; i < 12; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      final packet = [
        ...List.filled(6, 255),
        for (var i = 0; i < 16; i++) ...address,
      ];
      if (socket.send(packet, InternetAddress(broadcast), 9) != packet.length) {
        throw const SocketException('Unable to send');
      }
    } finally {
      socket.close();
    }
  }
}

String tabLabel(BuildContext context, int index) => switch (index) {
  0 => tr(context, 'Home', '홈'),
  1 => tr(context, 'Remote', '리모컨'),
  2 => tr(context, 'Audio', '오디오'),
  3 => tr(context, 'Actions', '액션'),
  _ => tr(context, 'System', '시스템'),
};

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.desk, this.settings, {super.key});
  final DeskConnection desk;
  final DeskSettings settings;

  Future<void> textSetting(
    BuildContext context,
    String title,
    String initial,
    FutureOr<void> Function(String) save, {
    String? Function(String)? validate,
    String? hint,
  }) async {
    final field = GlobalKey<FormFieldState<String>>();
    try {
      final value = await showDialog<String>(
        context: context,
        builder: (context) {
          void submit() {
            final state = field.currentState;
            if (state != null && state.validate()) {
              Navigator.pop(context, state.value?.trim());
            }
          }

          return AlertDialog(
            scrollable: true,
            title: Text(title),
            content: TextFormField(
              key: field,
              initialValue: initial,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(hintText: hint, errorMaxLines: 2),
              validator: (value) => validate?.call(value?.trim() ?? ''),
              onFieldSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr(context, 'Cancel', '취소')),
              ),
              FilledButton(
                onPressed: submit,
                child: Text(tr(context, 'Save', '저장')),
              ),
            ],
          );
        },
      );
      if (value != null) await save(value);
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                context,
                'Check the address and try again.',
                '주소를 확인한 뒤 다시 시도하세요.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([settings, desk.status, desk.pc]),
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: Text(tr(context, 'Settings', '설정'))),
      body: PageList(
        children: [
          Panel(
            child: Column(
              children: [
                SectionTitle(
                  Icons.computer,
                  tr(context, 'PC connection', 'PC 연결'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.qr_code_scanner),
                  title: Text(tr(context, 'Pair a PC', 'PC 페어링')),
                  subtitle: desk.pc.value == null ? null : Text(desk.pc.value!),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => PairPage(desk)),
                  ),
                ),
                if (desk.paired) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr(context, 'Change PC address', 'PC 주소 변경')),
                    subtitle: Text(desk.endpoint!.host),
                    onTap: () => textSetting(
                      context,
                      tr(context, 'PC IPv4 address', 'PC IPv4 주소'),
                      desk.endpoint!.host,
                      desk.useAddress,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(
                            tr(context, 'Forget this PC?', '이 PC 연결을 삭제할까요?'),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text(tr(context, 'Cancel', '취소')),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text(tr(context, 'Forget', '삭제')),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) await desk.forget();
                    },
                    child: Text(tr(context, 'Forget this PC', '이 PC 연결 삭제')),
                  ),
                ],
              ],
            ),
          ),
          Panel(
            child: Column(
              children: [
                SectionTitle(
                  Icons.palette_outlined,
                  tr(context, 'Display', '화면'),
                ),
                DropdownButtonFormField<DeskTheme>(
                  initialValue: settings.theme,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Theme', '테마'),
                  ),
                  items: [
                    for (final (mode, title) in [
                      (DeskTheme.system, tr(context, 'System', '시스템')),
                      (DeskTheme.light, tr(context, 'Light', '라이트')),
                      (DeskTheme.dark, tr(context, 'Dark', '다크')),
                      (DeskTheme.oled, 'OLED Black'),
                      (DeskTheme.bedtime, tr(context, 'Bedtime', '취침 모드')),
                      (DeskTheme.artwork, tr(context, 'Album artwork', '앨범아트')),
                    ])
                      DropdownMenuItem(value: mode, child: Text(title)),
                  ],
                  onChanged: (mode) {
                    if (mode != null) settings.update('theme', mode);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: settings.remember,
                  title: Text(tr(context, 'Remember last tab', '마지막 탭 기억')),
                  onChanged: (v) => settings.update('remember', v),
                ),
                DropdownButtonFormField<int>(
                  initialValue: settings.defaultTab,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Default tab', '기본 탭'),
                  ),
                  items: [
                    for (var i = 0; i < 5; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(tabLabel(context, i)),
                      ),
                  ],
                  onChanged: settings.remember
                      ? null
                      : (v) {
                          if (v != null) settings.update('defaultTab', v);
                        },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: settings.dock,
                  title: Text(
                    tr(context, 'Keep app screen awake', '앱 화면 켜짐 유지'),
                  ),
                  onChanged: (v) => settings.update('dock', v),
                ),
              ],
            ),
          ),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionTitle(
                  Icons.touch_app_outlined,
                  tr(context, 'Trackpad', '트랙패드'),
                ),
                Text(tr(context, 'Pointer sensitivity', '포인터 감도')),
                Slider(
                  min: .4,
                  max: 3,
                  value: settings.sensitivity,
                  onChanged: (v) => settings.update('sensitivity', v),
                ),
                Text(tr(context, 'Scroll sensitivity', '스크롤 감도')),
                Slider(
                  min: .25,
                  max: 3,
                  value: settings.scroll,
                  onChanged: (v) => settings.update('scroll', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: settings.reverse,
                  title: Text(
                    tr(context, 'Reverse scroll direction', '스크롤 방향 반전'),
                  ),
                  onChanged: (v) => settings.update('reverse', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: settings.tap,
                  title: Text(tr(context, 'Tap to click', '탭하여 클릭')),
                  onChanged: (v) => settings.update('tap', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: settings.haptic,
                  title: Text(tr(context, 'Click vibration', '클릭 진동')),
                  onChanged: (v) => settings.update('haptic', v),
                ),
              ],
            ),
          ),
          Panel(
            child: Column(
              children: [
                const SectionTitle(Icons.power_outlined, 'Wake-on-LAN'),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr(context, 'PC MAC address', 'PC MAC 주소')),
                  subtitle: Text(settings.mac.isEmpty ? '—' : settings.mac),
                  onTap: () => textSetting(
                    context,
                    tr(context, 'PC MAC address', 'PC MAC 주소'),
                    settings.mac,
                    (v) => settings.update('mac', v.toUpperCase()),
                    hint: '00:1A:2B:3C:4D:5E',
                    validate: (v) => v.isEmpty || _macFormat.hasMatch(v)
                        ? null
                        : tr(
                            context,
                            'Enter a 12-digit hexadecimal MAC address.',
                            'MAC 주소를 12자리 16진수로 입력하세요.',
                          ),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr(context, 'Broadcast address', '브로드캐스트 주소')),
                  subtitle: Text(settings.broadcast),
                  onTap: () => textSetting(
                    context,
                    tr(context, 'Broadcast address', '브로드캐스트 주소'),
                    settings.broadcast,
                    (v) => settings.update('broadcast', v),
                  ),
                ),
                OutlinedButton(
                  onPressed: () async {
                    var message = tr(
                      context,
                      'Wake packet sent.',
                      '깨우기 패킷을 보냈습니다.',
                    );
                    try {
                      await settings.wake();
                    } on Exception {
                      if (context.mounted) {
                        message = tr(
                          context,
                          'Check the MAC and broadcast addresses.',
                          'MAC 및 브로드캐스트 주소를 확인하세요.',
                        );
                      }
                    }
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(message)));
                    }
                  },
                  child: Text(tr(context, 'Send wake packet', '깨우기 패킷 보내기')),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class PairPage extends StatefulWidget {
  const PairPage(this.desk, {super.key});
  final DeskConnection desk;
  @override
  State<PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<PairPage> {
  final code = TextEditingController();
  final name = TextEditingController(text: 'Android');
  bool pending = false;
  String? issue;

  Future<void> pair() async {
    setState(() {
      pending = true;
      issue = null;
    });
    try {
      final pairing = PairingCode.parse(code.text.trim());
      await widget.desk.pair(pairing, name.text.trim());
      if (mounted) Navigator.of(context).pop();
    } on DeskPairException catch (e) {
      if (mounted) {
        setState(
          () => issue = switch (e.status) {
            401 => tr(
              context,
              'The code expired or was used. Generate a new QR on the PC.',
              '코드가 만료됐거나 사용됐습니다. PC에서 새 QR을 생성하세요.',
            ),
            403 => tr(context, 'The PC declined pairing.', 'PC에서 페어링을 거부했습니다.'),
            429 => tr(
              context,
              'The PC is handling another request.',
              'PC에서 다른 요청을 처리하고 있습니다.',
            ),
            _ => tr(
              context,
              'Pairing timed out or the request was invalid.',
              '페어링 시간이 초과됐거나 요청이 잘못됐습니다.',
            ),
          },
        );
      }
    } on FormatException {
      if (mounted) {
        setState(
          () =>
              issue = tr(context, 'Check the pairing code.', '페어링 코드를 확인하세요.'),
        );
      }
    } on TypeError {
      if (mounted) {
        setState(
          () =>
              issue = tr(context, 'Check the pairing code.', '페어링 코드를 확인하세요.'),
        );
      }
    } on HandshakeException {
      if (mounted) {
        setState(
          () => issue = tr(
            context,
            'The PC certificate could not be verified.',
            'PC 인증서를 검증할 수 없습니다.',
          ),
        );
      }
    } on Exception {
      if (mounted) {
        setState(
          () => issue = tr(
            context,
            'Check the PC address, local network and firewall.',
            'PC 주소, 로컬 네트워크, 방화벽을 확인하세요.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> scan() async {
    try {
      const platform = MethodChannel('deskcontrol/platform');
      final value = await platform.invokeMethod<String>(
        'scanQr',
        tr(context, 'Scan PC pairing QR', 'PC 페어링 QR 스캔'),
      );
      if (value == null || !mounted) return;
      code.text = value;
      await pair();
    } on PlatformException {
      if (!mounted) return;
      setState(
        () => issue = tr(
          context,
          'Camera is unavailable. Paste the code from the PC instead.',
          '카메라를 사용할 수 없습니다. PC에 표시된 코드를 붙여넣으세요.',
        ),
      );
    }
  }

  @override
  void dispose() {
    code.dispose();
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !pending,
    child: Scaffold(
      appBar: AppBar(title: Text(tr(context, 'Pair a PC', 'PC 페어링'))),
      body: PageList(
        children: [
          EmptyPanel(
            Icons.link,
            tr(context, 'Connect to Windows', 'Windows에 연결'),
            tr(
              context,
              'Open Pair device in the Windows tray and scan the QR. Confirm the request on the PC.',
              'Windows 트레이에서 새 기기 페어링을 열고 QR을 스캔하세요. PC에서 요청을 승인하세요.',
            ),
          ),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  enabled: !pending,
                  maxLength: 64,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Phone name', '휴대전화 이름'),
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(tr(context, 'Scan QR', 'QR 스캔')),
                  onPressed: pending ? null : scan,
                ),
                TextField(
                  controller: code,
                  enabled: !pending,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: tr(
                      context,
                      'Or paste pairing code',
                      '또는 페어링 코드 붙여넣기',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: pending ? null : pair,
                  child: Text(
                    pending
                        ? tr(context, 'Approve on the PC…', 'PC에서 승인하세요…')
                        : tr(context, 'Connect', '연결'),
                  ),
                ),
                if (pending) const LinearProgressIndicator(),
                if (issue != null)
                  Text(
                    issue!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
