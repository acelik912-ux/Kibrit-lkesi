import 'dart:async';

import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';

import 'protocol.dart';

enum RoomTransportEventType {
  peerConnected,
  peerDisconnected,
  messageReceived,
  error,
}

class RoomTransportEvent {
  final RoomTransportEventType type;
  final BtcConnection? connection;
  final GameMessage? message;
  final Object? error;

  const RoomTransportEvent({
    required this.type,
    this.connection,
    this.message,
    this.error,
  });
}

/// Android Bluetooth Classic transport. One device hosts the room and accepts
/// at most six remote peers (seven players including the host).
///
/// This class deliberately transports messages only. The game controller must
/// validate every command with HostCommandGate and remain authoritative.
class BluetoothRoomTransport {
  BluetoothRoomTransport({FlutterClassicBluetooth? bluetooth})
      : _bluetooth = bluetooth ?? FlutterClassicBluetooth();

  static const int maxPlayersIncludingHost = 7;
  static const int maxRemotePeers = maxPlayersIncludingHost - 1;
  static const String serviceUuid = BtcUuid.spp;

  final FlutterClassicBluetooth _bluetooth;
  final StreamController<RoomTransportEvent> _events =
      StreamController<RoomTransportEvent>.broadcast();
  final Map<BtcConnection, StreamSubscription<List<int>>> _subscriptions = {};
  BtcServerSocket? _server;
  BtcConnection? _clientConnection;
  bool _closed = false;

  Stream<RoomTransportEvent> get events => _events.stream;
  int get connectedPeers => _subscriptions.length;
  bool get isHosting => _server != null;
  bool get isConnectedAsClient => _clientConnection?.isConnected ?? false;

  Future<List<BtcDevice>> discover({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _ensureOpen();
    await _requestPermissions({BtcPermission.scan, BtcPermission.connect});
    if (await _bluetooth.isLocationServiceRequired() &&
        !await _bluetooth.isLocationServiceEnabled()) {
      throw StateError('Bluetooth araması için telefonun konum ayarını aç.');
    }
    return _bluetooth.scan(timeout: timeout);
  }

  Future<bool> pair(String address) async {
    _ensureOpen();
    await _requestPermissions({BtcPermission.connect});
    return _bluetooth.bondDevice(address);
  }

  Future<void> startHost({String serviceName = 'Kibrit Ülkesi'}) async {
    _ensureOpen();
    if (_server != null) return;
    if (!await _bluetooth.isSupported()) {
      throw UnsupportedError('Bu cihaz Bluetooth Classic desteklemiyor.');
    }
    if (!await _bluetooth.isEnabled()) {
      throw StateError('Devam etmek için Bluetooth ayarını aç.');
    }
    await _requestPermissions({
      BtcPermission.connect,
      BtcPermission.advertise,
    });
    final caps = await _bluetooth.getPlatformCapabilities();
    if (!caps.canCreateServer) {
      throw UnsupportedError('Bu cihaz Bluetooth oda sunucusu olamıyor.');
    }
    _server = await _bluetooth.startServer(
      serviceName: serviceName,
      uuid: serviceUuid,
      secure: true,
    );
    if (caps.canSetDiscoverable) {
      await _bluetooth.setDiscoverable(300);
    }
    _server!.connections.listen(
      _acceptPeer,
      onError: (Object error) => _emitError(error),
    );
  }

  Future<void> connectToHost(String address) async {
    _ensureOpen();
    if (_clientConnection != null) {
      throw StateError('Önce mevcut Bluetooth bağlantısını kapat.');
    }
    await _requestPermissions({BtcPermission.connect});
    final connection = await _bluetooth.connect(
      address: address,
      uuid: serviceUuid,
      secure: true,
      timeout: const Duration(seconds: 15),
    );
    _clientConnection = connection;
    _watchConnection(connection);
    _events.add(RoomTransportEvent(
      type: RoomTransportEventType.peerConnected,
      connection: connection,
    ));
  }

  Future<void> sendToHost(GameMessage message) async {
    _ensureOpen();
    final connection = _clientConnection;
    if (connection == null || !_subscriptions.containsKey(connection)) {
      throw StateError('Henüz bir Bluetooth odasına bağlı değilsin.');
    }
    await connection.output.writeString(message.toWire());
  }

  Future<void> send(
    BtcConnection connection,
    GameMessage message,
  ) async {
    _ensureOpen();
    if (!_subscriptions.containsKey(connection)) {
      throw StateError('Bu bağlantı artık etkin değil.');
    }
    await connection.output.writeString(message.toWire());
  }

  Future<void> broadcast(GameMessage message) async {
    _ensureOpen();
    final peers = _subscriptions.keys.toList(growable: false);
    for (final peer in peers) {
      if (peer.isConnected) {
        await peer.output.writeString(message.toWire());
      }
    }
  }

  void _acceptPeer(BtcConnection connection) {
    if (_closed || _subscriptions.length >= maxRemotePeers) {
      connection.close();
      connection.dispose();
      return;
    }
    _watchConnection(connection);
    _events.add(RoomTransportEvent(
      type: RoomTransportEventType.peerConnected,
      connection: connection,
    ));
  }

  void _watchConnection(BtcConnection connection) {
    final decoder = JsonLineFrameDecoder();
    final subscription = connection.input.listen(
      (bytes) {
        try {
          for (final message in decoder.add(bytes)) {
            _events.add(RoomTransportEvent(
              type: RoomTransportEventType.messageReceived,
              connection: connection,
              message: message,
            ));
          }
        } catch (error) {
          _emitError(error, connection: connection);
          connection.close();
        }
      },
      onError: (Object error) => _emitError(error, connection: connection),
      onDone: () => _removeConnection(connection),
      cancelOnError: true,
    );
    _subscriptions[connection] = subscription;
  }

  void _removeConnection(BtcConnection connection) {
    _subscriptions.remove(connection)?.cancel();
    if (identical(_clientConnection, connection)) {
      _clientConnection = null;
    }
    _events.add(RoomTransportEvent(
      type: RoomTransportEventType.peerDisconnected,
      connection: connection,
    ));
    connection.dispose();
  }

  void _emitError(Object error, {BtcConnection? connection}) {
    if (!_events.isClosed) {
      _events.add(RoomTransportEvent(
        type: RoomTransportEventType.error,
        connection: connection,
        error: error,
      ));
    }
  }

  Future<void> _requestPermissions(Set<BtcPermission> permissions) async {
    final status = await _bluetooth.requestPermissions(permissions: permissions);
    if (status != BtcPermissionStatus.granted &&
        status != BtcPermissionStatus.notRequired) {
      throw StateError('Bluetooth izni verilmedi: ${status.name}');
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Bluetooth bağlantı servisi kapatılmış.');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server?.close();
    _server = null;
    final peers = _subscriptions.keys.toList(growable: false);
    for (final peer in peers) {
      await _subscriptions.remove(peer)?.cancel();
      await peer.close();
      peer.dispose();
    }
    _clientConnection = null;
    await _events.close();
  }
}
