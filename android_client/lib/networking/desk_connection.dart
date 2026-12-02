import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef Data = Map<String, dynamic>;

enum DeskStatus { offline, connecting, connected, reconnecting, authRequired }

final connectionProvider = Provider<DeskConnection>((ref) {
  final desk = DeskConnection();
  ref.onDispose(desk.dispose);
  return desk;
});

class DeskEndpoint {
  DeskEndpoint(this.host, this.port, this.pin) {
    if (!isLocalAddress(host) ||
        port < 1 ||
        port > 65535 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(pin)) {
      throw const FormatException('Invalid PC address or fingerprint');
    }
  }

  factory DeskEndpoint.fromJson(Data json) => DeskEndpoint(
    json['host'] as String,
    json['port'] as int,
    json['pin'] as String,
  );

  final String host;
  final int port;
  final String pin;

  Data toJson() => {'host': host, 'port': port, 'pin': pin};

  Uri uri(String path, {bool websocket = false}) => Uri(
    scheme: websocket ? 'wss' : 'https',
    host: host,
    port: port,
    path: path,
  );

  HttpClient client() {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 4)
      ..findProxy = (_) => 'DIRECT';
    client.badCertificateCallback = (cert, name, seenPort) =>
        name == host &&
        seenPort == port &&
        DateTime.now().isAfter(cert.startValidity) &&
        DateTime.now().isBefore(cert.endValidity) &&
        sha256.convert(cert.der).toString() == pin;
    return client;
  }

  static bool isLocalAddress(String host) {
    final ip = InternetAddress.tryParse(host);
    if (ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.address != host) {
      return false;
    }
    final b = ip.rawAddress;
    return b[0] == 10 ||
        b[0] == 127 ||
        b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
        b[0] == 192 && b[1] == 168 ||
        b[0] == 169 && b[1] == 254 ||
        b[0] == 100 && b[1] >= 64 && b[1] <= 127;
  }
}

class PairingCode {
  PairingCode(this.endpoint, this.code) {
    if (!RegExp(r'^[a-f0-9]{48}$').hasMatch(code)) {
      throw const FormatException('Invalid pairing code');
    }
  }

  factory PairingCode.parse(String text) {
    const prefix = 'deskcontrol:';
    if (!text.startsWith(prefix) || text.length > 2048) {
      throw const FormatException('Invalid pairing code');
    }
    final map =
        jsonDecode(utf8.decode(base64Decode(text.substring(prefix.length))))
            as Data;
    return PairingCode(DeskEndpoint.fromJson(map), map['code'] as String);
  }

  final DeskEndpoint endpoint;
  final String code;
}

class DeskConnection {
  static const _storage = FlutterSecureStorage();
  static const _peerKey = 'lan-peer-v1';
  final status = ValueNotifier(DeskStatus.offline);
  final pc = ValueNotifier<String?>(null);
  final audio = ValueNotifier<Data?>(null);
  final track = ValueNotifier<Data?>(null);
  final system = ValueNotifier<Data?>(null);
  final capabilities = ValueNotifier<Data?>(null);
  final artwork = ValueNotifier<Uint8List?>(null);
  final inputReady = ValueNotifier(false);
  final error = ValueNotifier<String?>(null);
  final _images = <String, Uint8List>{};
  DeskEndpoint? endpoint;
  Future<String?> Function(String pinPrefix)? discover;
  String? _token;
  _Channel? _control;
  _Channel? _input;
  HttpClient? _net;
  Timer? _heartbeat;
  Timer? _retry;
  Timer? _inputRetry;
  bool _active = true;
  bool _disposed = false;
  bool _openingInput = false;
  bool _connecting = false;
  int _epoch = 0;
  int _attempt = 0;
  String _view = 'home';

  bool get paired => endpoint != null && _token != null;
  bool get connected => status.value == DeskStatus.connected;
  bool allows(int permission) =>
      ((capabilities.value?['access'] as int? ?? 0) & permission) != 0;

  Future<void> restore() async {
    final generation = _epoch;
    try {
      final raw = await _storage.read(key: _peerKey);
      if (raw == null || _disposed || generation != _epoch) return;
      final json = jsonDecode(raw) as Data;
      endpoint = DeskEndpoint.fromJson(json);
      _token = json['token'] as String;
      pc.value = json['pc'] as String;
      await connect();
    } on Exception {
      if (!_disposed) status.value = DeskStatus.authRequired;
    } on TypeError {
      if (!_disposed) status.value = DeskStatus.authRequired;
    }
  }

  Future<void> pair(PairingCode pairing, String name) async {
    final client = pairing.endpoint.client();
    try {
      final request = await client.postUrl(pairing.endpoint.uri('/pair'));
      request
        ..followRedirects = false
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'code': pairing.code, 'name': name}));
      final response = await request.close().timeout(
        const Duration(seconds: 68),
      );
      if (response.statusCode != 200) {
        throw DeskPairException(response.statusCode);
      }
      final raw = await response.transform(utf8.decoder).join();
      final result = jsonDecode(raw) as Data;
      final token = result['token'] as String;
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) {
        throw const FormatException();
      }
      final pcName = result['pc'] as String;
      if (_disposed) return;
      await _storage.write(
        key: _peerKey,
        value: jsonEncode({
          ...pairing.endpoint.toJson(),
          'token': token,
          'pc': pcName,
        }),
      );
      if (_disposed) return;
      _close();
      _images.clear();
      endpoint = pairing.endpoint;
      _token = token;
      pc.value = pcName;
      status.value = DeskStatus.offline;
      unawaited(connect());
    } finally {
      client.close(force: true);
    }
  }

  Future<void> forget() async {
    _close();
    endpoint = null;
    _token = null;
    pc.value = null;
    _images.clear();
    status.value = DeskStatus.offline;
    await _storage.delete(key: _peerKey);
  }

  void setActive(bool value) {
    if (_active == value || _disposed) return;
    _active = value;
    if (value) {
      unawaited(connect());
    } else {
      _close();
      if (status.value != DeskStatus.authRequired) {
        status.value = DeskStatus.offline;
      }
    }
  }

  void setView(String view) {
    if (_view == view) return;
    _view = view;
    send('connection.subscribe', {'view': view});
    if (_needsInput) {
      unawaited(_openInput(_epoch));
    } else {
      _closeInput();
    }
  }

  bool get _needsInput =>
      _view == 'remote' || _view == 'actions' || _view == 'home';

  Future<void> useAddress(String host) async {
    if (endpoint == null || _token == null) throw const FormatException();
    final updated = DeskEndpoint(host, endpoint!.port, endpoint!.pin);
    await _storage.write(
      key: _peerKey,
      value: jsonEncode({...updated.toJson(), 'token': _token, 'pc': pc.value}),
    );
    _close();
    endpoint = updated;
    status.value = DeskStatus.offline;
    unawaited(connect());
  }

  Future<void> connect() async {
    if (_disposed ||
        !_active ||
        !paired ||
        _connecting ||
        _control != null ||
        status.value == DeskStatus.authRequired) {
      return;
    }
    _connecting = true;
    _retry?.cancel();
    final ticket = ++_epoch;
    final known = endpoint!;
    status.value = _attempt == 0
        ? DeskStatus.connecting
        : DeskStatus.reconnecting;
    try {
      var peer = known;
      if (_attempt > 0 &&
          _attempt % 3 == 1 &&
          discover != null &&
          !known.host.startsWith('127.')) {
        final address = await discover!(known.pin.substring(0, 12));
        if (ticket != _epoch) return;
        if (address != null && DeskEndpoint.isLocalAddress(address)) {
          peer = DeskEndpoint(address, known.port, known.pin);
        }
      }
      final net = _net = peer.client();
      final socket = await _upgrade(peer, net, 'control');
      if (ticket != _epoch || !_active) {
        unawaited(socket.close());
        return;
      }
      if (peer.host != known.host) {
        endpoint = peer;
        unawaited(
          _storage
              .write(
                key: _peerKey,
                value: jsonEncode({
                  ...peer.toJson(),
                  'token': _token,
                  'pc': pc.value,
                }),
              )
              .catchError((Object _) {}),
        );
      }
      final channel = _control = _Channel(socket);
      channel.socket.listen(
        (event) => _receive(event, ticket),
        onDone: () => _lost(ticket),
        onError: (Object _) => _lost(ticket),
        cancelOnError: true,
      );
      status.value = DeskStatus.connected;
      _attempt = 0;
      send('connection.subscribe', {'view': _view});
      _heartbeat = Timer.periodic(const Duration(seconds: 2), (_) {
        if (DateTime.now().difference(channel.lastSeen) >
            const Duration(seconds: 8)) {
          _lost(ticket);
          return;
        }
        send('connection.heartbeat', const {});
        send('connection.heartbeat', const {}, input: true);
      });
    } on DeskPairException catch (e) {
      if (_epoch != ticket) return;
      if (e.status == 401) {
        _close();
        status.value = DeskStatus.authRequired;
      } else {
        _lost(ticket);
      }
    } on Exception {
      _lost(ticket);
    } finally {
      if (_epoch == ticket) _connecting = false;
    }
  }

  Future<WebSocket> _upgrade(
    DeskEndpoint peer,
    HttpClient client,
    String lane,
  ) async {
    final socket = await client.getUrl(peer.uri('/ws/$lane'));
    final nonce = base64Encode(
      List<int>.generate(16, (_) => Random.secure().nextInt(256)),
    );
    socket
      ..followRedirects = false
      ..headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token')
      ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
      ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
      ..headers.set('Sec-WebSocket-Key', nonce)
      ..headers.set('Sec-WebSocket-Version', '13');
    final response = await socket.close().timeout(const Duration(seconds: 5));
    if (response.statusCode != 101) {
      unawaited(response.drain<void>().catchError((Object _) {}));
      throw DeskPairException(response.statusCode);
    }
    final expected = base64Encode(
      sha1
          .convert(
            ascii.encode(
              '$nonce'
              '258EAFA5-E914-47DA-95CA-C5AB0DC85B11',
            ),
          )
          .bytes,
    );
    if (response.headers.value('Sec-WebSocket-Accept') != expected ||
        response.headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() !=
            'websocket') {
      (await response.detachSocket()).destroy();
      throw const FormatException('Invalid WebSocket handshake');
    }
    return WebSocket.fromUpgradedSocket(
      await response.detachSocket(),
      serverSide: false,
    )..pingInterval = const Duration(seconds: 6);
  }

  Future<void> _openInput(int ticket) async {
    if (!_needsInput ||
        (!allows(4) && !allows(8)) ||
        _input != null ||
        _openingInput ||
        _net == null ||
        _control == null ||
        _epoch != ticket) {
      return;
    }
    _openingInput = true;
    try {
      final socket = await _upgrade(endpoint!, _net!, 'input');
      if (!_needsInput || _epoch != ticket || _control == null) {
        unawaited(socket.close());
        return;
      }
      final channel = _input = _Channel(socket);
      void gone() {
        if (_input != channel) return;
        _input = null;
        inputReady.value = false;
        _scheduleInput(ticket);
      }

      socket.listen(
        (message) => _receive(message, ticket, channel: channel),
        onDone: gone,
        onError: (Object _) => gone(),
        cancelOnError: true,
      );
      inputReady.value = true;
    } on Exception {
      _scheduleInput(ticket);
    } finally {
      if (_epoch == ticket) _openingInput = false;
    }
  }

  void _scheduleInput(int ticket) {
    if (_epoch != ticket || !_needsInput || _disposed) return;
    _inputRetry?.cancel();
    _inputRetry = Timer(
      const Duration(seconds: 3),
      () => unawaited(_openInput(ticket)),
    );
  }

  void _lost(int ticket) {
    if (_epoch != ticket || _disposed) return;
    _close();
    if (!_active || !paired) return;
    status.value = DeskStatus.reconnecting;
    final seconds = min(30, 1 << min(_attempt++, 5));
    _retry = Timer(Duration(seconds: seconds), () => unawaited(connect()));
  }

  bool send(String kind, Data payload, {bool input = false}) {
    final channel = input ? _input : _control;
    if (channel == null) return false;
    try {
      final sequence = ++channel.sequence;
      channel.socket.add(
        jsonEncode({
          'protocolVersion': 1,
          'messageType': kind,
          'messageId': '$sequence',
          'sequence': sequence,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'payload': payload,
        }),
      );
      return true;
    } on StateError {
      return false;
    }
  }

  void _receive(dynamic raw, int ticket, {_Channel? channel}) {
    if (_disposed ||
        ticket != _epoch ||
        raw is! String ||
        raw.length > 524288 ||
        (channel != null && _input != channel)) {
      return;
    }
    try {
      final frame = jsonDecode(raw) as Data;
      if (frame['protocolVersion'] != 1) return;
      (channel ?? _control)?.lastSeen = DateTime.now();
      final payload = frame['payload'] as Data;
      switch (frame['messageType']) {
        case 'connection.hello':
          pc.value = payload['pc'] as String;
        case 'connection.capabilities':
          capabilities.value = payload;
          unawaited(_openInput(ticket));
        case 'connection.heartbeat':
          break;
        case 'audio.state':
          audio.value = payload['audio'] as Data?;
        case 'media.state':
          final next = payload['track'] as Data?;
          final hash = next?['art'] as String?;
          if (track.value?['art'] != hash) {
            artwork.value = hash == null ? null : _images[hash];
          }
          track.value = next == null ? null : {...next, 'seen': DateTime.now()};
          if (hash != null && artwork.value == null) {
            unawaited(_fetchArtwork(hash, ticket));
          }
        case 'system.metrics':
          system.value = payload;
        case 'connection.error':
          error.value = payload['code'] as String?;
      }
    } on FormatException {
      _lost(ticket);
    } on TypeError {
      _lost(ticket);
    }
  }

  final _pendingImages = <String>{};
  Future<void> _fetchArtwork(String hash, int ticket) async {
    final key = '$ticket/$hash';
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) || !_pendingImages.add(key)) {
      return;
    }
    try {
      final request = await _net!.getUrl(endpoint!.uri('/art/$hash'));
      request
        ..followRedirects = false
        ..headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      final response = await request.close().timeout(
        const Duration(seconds: 4),
      );
      if (response.statusCode != 200 || response.contentLength > 512000) {
        unawaited(response.drain<void>().catchError((Object _) {}));
        return;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 4))) {
        if (bytes.length + chunk.length > 512000) return;
        bytes.add(chunk);
      }
      final image = bytes.takeBytes();
      if (ticket != _epoch || sha256.convert(image).toString() != hash) return;
      if (_images.length >= 12) _images.remove(_images.keys.first);
      _images[hash] = image;
      if (track.value?['art'] == hash) artwork.value = image;
    } on Exception {
      // Artwork is optional and the next state can trigger another fetch.
    } finally {
      _pendingImages.remove(key);
    }
  }

  void _closeInput() {
    _inputRetry?.cancel();
    final lane = _input;
    if (lane != null) {
      send('input.release_all', const {}, input: true);
      _input = null;
      unawaited(lane.socket.close().catchError((Object _) {}));
    }
    inputReady.value = false;
  }

  void _close() {
    _epoch++;
    _connecting = false;
    _openingInput = false;
    _retry?.cancel();
    _heartbeat?.cancel();
    _closeInput();
    final control = _control;
    _control = null;
    if (control != null) {
      unawaited(control.socket.close().catchError((Object _) {}));
    }
    _net?.close(force: true);
    _net = null;
    audio.value = null;
    track.value = null;
    system.value = null;
    capabilities.value = null;
    artwork.value = null;
  }

  void dispose() {
    _disposed = true;
    _close();
    for (final value in [
      status,
      pc,
      audio,
      track,
      system,
      capabilities,
      artwork,
      inputReady,
      error,
    ]) {
      value.dispose();
    }
  }
}

class _Channel {
  _Channel(this.socket);
  final WebSocket socket;
  int sequence = 0;
  DateTime lastSeen = DateTime.now();
}

class DeskPairException implements Exception {
  DeskPairException(this.status);
  final int status;
}
