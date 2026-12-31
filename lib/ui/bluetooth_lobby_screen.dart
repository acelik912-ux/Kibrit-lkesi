import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';

import '../game/network/bluetooth_transport.dart';
import 'paper.dart';

class BluetoothLobbyScreen extends StatefulWidget {
  const BluetoothLobbyScreen({super.key});

  @override
  State<BluetoothLobbyScreen> createState() => _BluetoothLobbyScreenState();
}

class _BluetoothLobbyScreenState extends State<BluetoothLobbyScreen> {
  final BluetoothRoomTransport _transport = BluetoothRoomTransport();
  final List<BtcDevice> _devices = [];
  final List<String> _connectedNames = [];
  StreamSubscription<RoomTransportEvent>? _events;
  bool _busy = false;
  bool _hosting = false;
  String _status = 'Bir cihaz oda kurar, diğerleri bu odaya katılır.';

  @override
  void initState() {
    super.initState();
    _events = _transport.events.listen(_onEvent);
  }

  void _onEvent(RoomTransportEvent event) {
    if (!mounted) return;
    setState(() {
      switch (event.type) {
        case RoomTransportEventType.peerConnected:
          if (_connectedNames.length < BluetoothRoomTransport.maxRemotePeers) {
            _connectedNames.add('Oyuncu ' + (_connectedNames.length + 2).toString());
          }
          _status = 'Bir cihaz bağlandı.';
        case RoomTransportEventType.peerDisconnected:
          if (_connectedNames.isNotEmpty) _connectedNames.removeLast();
          _status = 'Bir cihazın bağlantısı kesildi.';
        case RoomTransportEventType.messageReceived:
          _status = 'Bluetooth mesajı alındı.';
        case RoomTransportEventType.error:
          _status = 'Bağlantı hatası: ' + (event.error?.toString() ?? 'Bilinmeyen hata');
      }
    });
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
              : _devices.length.toString() + ' cihaz bulundu. Bağlanmak istediğini seç.';
        });
      });

  Future<void> _pairAndConnect(BtcDevice device) => _run(() async {
        if (device.bondState != BtcBondState.bonded) {
          final paired = await _transport.pair(device.address);
          if (!paired) throw StateError('Eşleştirme tamamlanamadı.');
        }
        await _transport.connectToHost(device.address);
        if (!mounted) return;
        setState(() => _status = device.displayName + ' cihazına bağlandın.');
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
              Text(
                'Aynı masada, aynı oyunda',
                style: t.headlineSmall?.copyWith(
                  color: Night.gold,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Bluetooth Classic ile bir oda kurabilir veya yakındaki bir odaya katılabilirsin. Oda en fazla 7 kişiliktir.',
                style: t.bodyLarge?.copyWith(color: Night.text),
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.black.withAlpha(90),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Night.gold.withAlpha(110)),
                ),
                child: Text(_status, style: t.bodyMedium?.copyWith(color: Night.text)),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy || _hosting ? null : _host,
                icon: const Icon(Icons.cell_tower_rounded),
                label: const Text('Oda kur (bu cihaz ev sahibi)'),
                style: FilledButton.styleFrom(
                  backgroundColor: Night.gold,
                  foregroundColor: Night.deep,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _scan,
                icon: const Icon(Icons.bluetooth_searching_rounded),
                label: const Text('Yakındaki odaları / cihazları tara'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Night.gold,
                  side: const BorderSide(color: Night.gold),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 14),
                const Center(child: CircularProgressIndicator()),
              ],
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
                        onPressed: _busy ? null : () => _pairAndConnect(device),
                        icon: const Icon(Icons.link_rounded, color: Night.gold),
                      ),
                    ),
                  ),
              ],
              if (_hosting || _connectedNames.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Oda oyuncuları', style: t.titleLarge?.copyWith(color: Night.gold)),
                const SizedBox(height: 8),
                ListTile(
                  leading: const CircleAvatar(child: Text('1')),
                  title: const Text('Oda sahibi (bu cihaz)'),
                  tileColor: Night.wood,
                ),
                for (var i = 0; i < _connectedNames.length; i++)
                  ListTile(
                    leading: CircleAvatar(child: Text((i + 2).toString())),
                    title: Text(_connectedNames[i]),
                    subtitle: const Text('Bluetooth bağlantısı kuruldu'),
                    tileColor: Night.wood,
                  ),
                Text(
                  'Bağlantı ekranı hazır. Oyun başlatma ve hamle senkronizasyonu henüz bağlanmadı.',
                  style: t.bodySmall?.copyWith(color: Night.dim),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
