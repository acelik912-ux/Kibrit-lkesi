import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:kibrit_ulke/game/controller.dart';
import 'package:kibrit_ulke/game/models.dart';

List<Player> _players() => [
      Player(id: 0, name: 'Ev sahibi', color: kPenColors[0], isBot: false),
      Player(id: 1, name: 'Oyuncu 2', color: kPenColors[1], isBot: false),
    ];

void main() {
  test('ev sahibi oyun görünümünü istemciye kayıpsız aktarır', () {
    final host = GameController(_players());
    final client = GameController(
      _players(),
      localPlayerId: 1,
      networkClient: true,
    );

    host.shake();
    final snapshot = host.exportNetworkSnapshot();
    client.applyNetworkSnapshot(snapshot);

    expect(client.board.w, host.board.w);
    expect(client.board.h, host.board.h);
    expect(client.board.cells, host.board.cells);
    expect(client.current, host.current);
    expect(client.round, host.round);
    expect(client.phase, host.phase);
    expect(client.shakes, host.shakes);
    expect(client.players.map((p) => p.capital),
        host.players.map((p) => p.capital));

    host.dispose();
    client.dispose();
  });

  test('istemci yalnızca kendi sırasındaki uzaktan komutu ev sahibine uygulatır', () {
    final host = GameController(_players());
    host.current = 1;
    host.phase = Phase.atis;

    expect(host.applyRemoteAction(0, 'shake'), isFalse);
    expect(host.applyRemoteAction(1, 'shake'), isTrue);
    expect(host.shakes, 1);

    host.phase = Phase.secim;
    host.rolled = 1;
    host.valid = {host.board.cells.indexWhere((v) => v == -1)};
    final cell = host.valid.first;
    expect(host.applyRemoteAction(0, 'cell', cell: cell), isFalse);
    expect(host.applyRemoteAction(1, 'cell', cell: cell), isTrue);
    expect(host.selection, [cell]);

    host.dispose();
  });

  test('ağ istemcisi ev sahibi görünümünü uygulamadan önce değiştirmez', () {
    final client = GameController(
      _players(),
      localPlayerId: 1,
      networkClient: true,
    );
    final before = List<int>.from(client.board.cells);
    client.applyNetworkSnapshot({'board': {'w': -1, 'h': 0, 'cells': []}});
    expect(client.board.cells, before);
    client.dispose();
  });
}
