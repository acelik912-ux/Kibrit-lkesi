import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';

import '../game/models.dart';
import '../game/network/bluetooth_transport.dart';
import '../game/network/protocol.dart';
import 'game_screen.dart';
import 'paper.dart';

class BluetoothLobbyScreen extends StatefulWidget {
  const BluetoothLobbyScreen({super.key});

  @override
  State<BluetoothLobbyScreen> createState() => _BluetoothLobbyScreenState();
}

class _BluetoothLobbyScreenState extends State<BluetoothLobbyScreen> {
  final BluetoothRoomTransport _transport = BluetoothRoomTransport();
  final List<BtcDevice> _devices = [];
  final Map<BtcConnection, int> _peerIds = {};
  final Map<int, String> _members = {};
  StreamSubscription<RoomTransportEvent>? _events;
  RoomRoster? _roomRoster;
  bool _busy = false;
  bool _hosting = false;
  String _status = 'Bir cihaz oda kurar, diğerleri bu odaya katılır.';
  String _matchId = '';
  int? _localPlayerId;
  int _hostSequence = 0;
  int _clientSequence = 0;
  bool _gameStarted = false;

  RoomRoster get _roster => _roomRoster!;

  @override
  void initState() {
    super.initState();
    _events = _transport.events.listen(_onEvent);
  }

  void _onEvent(RoomTransportEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case RoomTransportEventType.peerConnected:
        if (_hosting) {
          setState(() => _status = 'Cihaz bağlandı; oyuncu kaydı bekleniyor.');
        }
        break;
      case RoomTransportEventType.peerDisconnected:
        final connection = event.connection;
        final id = connection == null ? null : _peerIds.remove(connection);
        if (id != null) {
          _roomRoster?.remove(id);
          _members.remove(id);
          _publishRoster();
        }
        setState(() => _status = 'Bir cihazın bağlantısı kesildi.');
        break;
      case RoomTransportEventType.messageReceived:
        final connection = event.connection;
        final message = event.message;
        if (connection != null && message != null) {
          _handleMessage(connection, message);
        }
        break;
      case RoomTransportEventType.error:
        setState(() => _status = 'Bağlantı hatası: ${event.error ?? 'Bilinmeyen hata'}');
        break;
    }
  }

  void _handleMessage(BtcConnection connection, GameMessage message) {
    if (_hosting) {
      if (message.type != 'join_request' || _peerIds.containsKey(connection)) return;
      final requestedName = message.payload['name'];
      if (requestedName is! String) return;
      final roster = _roomRoster;
      if (roster == null) return;
      final id = roster.add(requestedName);
      if (id == null) {
        _transport.send(connection, GameMessage(
          matchId: _matchId,
          playerId: 0,
          sequence: ++_hostSequence,
          type: 'join_rejected',
          payload: {'reason': 'Oda dolu veya oyuncu adı geçersiz.'},
        ));
        return;
      }
      _peerIds[connection] = id;
      _members[id] = roster.nameOf(id)!;
      _transport.send(connection, GameMessage(
        matchId: _matchId,
        playerId: 0,
        sequence: ++_hostSequence,
        type: 'join_accepted',
        payload: {'playerId': id, 'players': roster.snapshot},
      ));
      _publishRoster();
      setState(() => _status = '${_members[id]} odaya katıldı.');
      return;
    }

    if (message.type == 'join_accepted' && _localPlayerId == null) {
      final id = message.payload['playerId'];
      final players = message.payload['players'];
      if (id is! int || id < 1 || id > 6 || players is! List) return;
      _matchId = message.matchId;
      _localPlayerId = id;
      _applyRoster(players);
      setState(() => _status = 'Odaya katıldın. Oyuncu numaran: $id');
    } else if (message.type == 'join_rejected') {
      setState(() => _status = (message.payload['reason'] as String?) ?? 'Odaya katılım reddedildi.');
    } else if (message.type == 'game_start' && !_gameStarted) {
      final rawPlayers = message.payload['players'];
      if (rawPlayers is List) {
        final players = _playersFromPayload(rawPlayers);
        if (players.length >= 2 && _localPlayerId != null) {
          _gameStarted = true;
          _openGame(players, host: false, localPlayerId: _localPlayerId!, initialHostSequence: message.sequence);
        }
      }
    } else if (message.type == 'roster') {
      final players = message.payload['players'];
      if (players is List) {
        _applyRoster(players);
        setState(() => _status = 'Oyuncu listesi güncellendi.');
      }
    }
  }

  void _applyRoster(List<dynamic> players) {
    final next = <int, String>{};
    for (final item in players) {
      if (item is Map && item['id'] is int && item['name'] is String) {
        next[item['id'] as int] = item['name'] as String;
      }
    }
    if (next.length <= RoomRoster.maxPlayers) {
      _members
        ..clear()
        ..addAll(next);
    }
  }

  void _publishRoster() {
    if (!_hosting) return;
    _transport.broadcast(GameMessage(
      matchId: _matchId,
      playerId: 0,
      sequence: ++_hostSequence,
      type: 'roster',
      payload: {'players': _roomRoster!.snapshot},
    ));
    if (mounted) setState(() {});
  }


  List<Player> _playersFromPayload(List<dynamic> rawPlayers) {
    final entries = <Map<String, Object?>>[];
    for (final item in rawPlayers) {
      if (item is Map && item['id'] is int && item['name'] is String) {
        entries.add({
          'id': item['id'] as int,
          'name': item['name'] as String,
        });
      }
    }
    entries.sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
    return [
      for (final item in entries)
        Player(
          id: item['id'] as int,
          name: item['name'] as String,
          color: kPenColors[item['id'] as int],
          isBot: false,
        ),
    ];
  }

  Future<void> _startGame() async {
    if (!_hosting || _gameStarted || _members.length < 2) return;
    final players = _playersFromPayload(_roster.snapshot);
    if (players.length < 2) return;
    _gameStarted = true;
    await _transport.broadcast(GameMessage(
      matchId: _matchId,
      playerId: 0,
      sequence: ++_hostSequence,
      type: 'game_start',
      payload: {'players': _roster.snapshot},
    ));
    if (!mounted) return;
    _openGame(players, host: true, localPlayerId: 0, initialHostSequence: _hostSequence);
  }

  void _openGame(
    List<Player> players, {
    required bool host,
    required int localPlayerId,
    required int initialHostSequence,
  }) {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GameScreen(
          players: players,
          transport: _transport,
          networkHost: host,
          localPlayerId: localPlayerId,
          matchId: _matchId,
          initialHostSequence: initialHostSequence,
          peerIds: Map<BtcConnection, int>.from(_peerIds),
        ),
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _status = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _host() => _run(() async {
        _matchId = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
        _roomRoster = RoomRoster(hostName: 'Ev sahibi');
        _members
          ..clear()
          ..addAll({0: 'Ev sahibi'});
        _peerIds.clear();
        _hostSequence = 0;
        await _transport.startHost();
        if (!mounted) return;
        setState(() {
          _hosting = true;
          _status = 'Oda açıldı. Diğer oyuncular bu cihazı bulup bağlanabilir.';
        });
      });

  Future<void> _scan() => _run(() async {
        setState(() {
          _devices.clear();
          _status = 'Yakındaki Bluetooth cihazları aranıyor…';
        });
        final found = await _transport.discover();
        if (!mounted) return;
        setState(() {
          _devices
            ..clear()
            ..addAll(found.where((d) => d.type != BtcDeviceType.le));
          _status = _devices.isEmpty
              ? 'Cihaz bulunamadı. Diğer telefonda Bluetooth’u ve görünürlüğü aç.'
              : '${_devices.length} cihaz bulundu. Bağlanmak istediğini seç.';
        });
      });

  Future<void> _pairAndConnect(BtcDevice device) => _run(() async {
        if (device.bondState != BtcBondState.bonded) {
          final paired = await _transport.pair(device.address);
          if (!paired) throw StateError('Eşleştirme tamamlanamadı.');
        }
        await _transport.connectToHost(device.address);
        await _transport.sendToHost(GameMessage(
          matchId: 'lobby',
          playerId: -1,
          sequence: ++_clientSequence,
          type: 'join_request',
          payload: {'name': 'Oyuncu'},
        ));
        if (!mounted) return;
        setState(() => _status = 'Bağlantı kuruldu; oda sahibi onayı bekleniyor.');
      });

  @override
  void dispose() {
    _events?.cancel();
    _transport.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bluetooth Çok Oyunculu'),
        backgroundColor: Night.deep,
        foregroundColor: Night.gold,
      ),
      body: NotebookBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text('Aynı masada, aynı oyunda',
                style: t.headlineSmall?.copyWith(color: Night.gold, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text('Bluetooth Classic ile bir oda kurabilir veya yakındaki bir odaya katılabilirsin. Oda en fazla 7 kişiliktir.',
                style: t.bodyLarge?.copyWith(color: Night.text)),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.black.withAlpha(90), borderRadius: BorderRadius.circular(14), border: Border.all(color: Night.gold.withAlpha(110))),
                child: Text(_status, style: t.bodyMedium?.copyWith(color: Night.text)),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy || _hosting ? null : _host,
                icon: const Icon(Icons.cell_tower_rounded),
                label: const Text('Oda kur (bu cihaz ev sahibi)'),
                style: FilledButton.styleFrom(backgroundColor: Night.gold, foregroundColor: Night.deep, padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy || _localPlayerId != null ? null : _scan,
                icon: const Icon(Icons.bluetooth_searching_rounded),
                label: const Text('Yakındaki cihazları tara'),
                style: OutlinedButton.styleFrom(foregroundColor: Night.gold, side: const BorderSide(color: Night.gold), padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
              if (_busy) ...[const SizedBox(height: 14), const Center(child: CircularProgressIndicator())],
              if (_devices.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Bulunan cihazlar', style: t.titleLarge?.copyWith(color: Night.gold)),
                const SizedBox(height: 8),
                for (final device in _devices)
                  Card(
                    color: Night.wood,
                    child: ListTile(
                      leading: const Icon(Icons.bluetooth, color: Night.gold),
                      title: Text(device.displayName, style: const TextStyle(color: Night.text)),
                      subtitle: Text(device.address, style: TextStyle(color: Night.dim)),
                      trailing: IconButton(
                        tooltip: 'Eşleştir ve bağlan',
                        onPressed: _busy || _localPlayerId != null ? null : () => _pairAndConnect(device),
                        icon: const Icon(Icons.link_rounded, color: Night.gold),
                      ),
                    ),
                  ),
              ],
              if (_hosting && _members.length >= 2) ...[
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _gameStarted ? null : _startGame,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Oyunu başlat'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Night.gold,
                    foregroundColor: Night.deep,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
              if (_hosting || _members.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Oda oyuncuları (${_members.length}/7)', style: t.titleLarge?.copyWith(color: Night.gold)),
                const SizedBox(height: 8),
                for (final entry in _members.entries)
                  ListTile(
                    leading: CircleAvatar(child: Text('${entry.key + 1}')),
                    title: Text(entry.value, style: const TextStyle(color: Night.text)),
                    subtitle: Text(entry.key == 0 ? 'Oda sahibi' : 'Bağlı oyuncu', style: TextStyle(color: Night.dim)),
                    tileColor: Night.wood,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
