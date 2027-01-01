import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kibrit_ulke/game/network/protocol.dart';

void main() {
  test('mesaj JSON satırı olarak kodlanıp geri okunur', () {
    const original = GameMessage(
      matchId: 'oda-123',
      playerId: 2,
      sequence: 4,
      type: 'move',
      payload: {'cells': [10, 11], 'kind': 'add'},
    );
    final decoded = GameMessage.fromJson(jsonDecode(original.toWire().trim()));
    expect(decoded.matchId, original.matchId);
    expect(decoded.playerId, original.playerId);
    expect(decoded.sequence, original.sequence);
    expect(decoded.payload['cells'], [10, 11]);
  });

  test('parçalı ve birleşik byte akışlarını doğru çerçeveler', () {
    const a = GameMessage(matchId: 'm', playerId: 1, sequence: 1, type: 'ready');
    const b = GameMessage(matchId: 'm', playerId: 2, sequence: 1, type: 'ready');
    final bytes = utf8.encode(a.toWire() + b.toWire());
    final decoder = JsonLineFrameDecoder();
    expect(decoder.add(bytes.sublist(0, 9)), isEmpty);
    final result = decoder.add(bytes.sublist(9));
    expect(result.map((m) => m.playerId), [1, 2]);
  });

  test('tamamlanmamış satır sonraki paketi bekler', () {
    const message = GameMessage(
      matchId: 'm',
      playerId: 1,
      sequence: 1,
      type: 'ready',
    );
    final bytes = utf8.encode(message.toWire());
    final decoder = JsonLineFrameDecoder();
    expect(decoder.add(bytes.sublist(0, bytes.length - 1)), isEmpty);
    expect(decoder.add(bytes.sublist(bytes.length - 1)).single.type, 'ready');
  });

  test('host en fazla 7 oyuncu alır ve fazlasını reddeder', () {
    final gate = HostCommandGate(matchId: 'm');
    for (var i = 0; i < 7; i++) {
      expect(gate.registerPlayer(i), isTrue);
    }
    expect(gate.playerCount, 7);
    expect(gate.registerPlayer(7), isFalse);
  });

  test('host yanlış sıra, tekrar ve sıra atlamasını reddeder', () {
    final gate = HostCommandGate(matchId: 'm');
    gate.registerPlayer(0);
    gate.registerPlayer(1);

    GameMessage command(int player, int seq) => GameMessage(
          matchId: 'm',
          playerId: player,
          sequence: seq,
          type: 'move',
        );

    expect(
      gate.accept(command(1, 1), activePlayerId: 0, connectionPlayerId: 1),
      isFalse,
    );
    expect(
      gate.accept(command(0, 2), activePlayerId: 0, connectionPlayerId: 0),
      isFalse,
    );
    expect(
      gate.accept(command(0, 1), activePlayerId: 0, connectionPlayerId: 0),
      isTrue,
    );
    expect(
      gate.accept(command(0, 1), activePlayerId: 0, connectionPlayerId: 0),
      isFalse,
    );
    expect(
      gate.accept(command(0, 2), activePlayerId: 0, connectionPlayerId: 0),
      isTrue,
    );
  });

  test('host bağlantısı başka oyuncunun kimliğini taklit edemez', () {
    final gate = HostCommandGate(matchId: 'm');
    gate.registerPlayer(0);
    gate.registerPlayer(1);
    final spoofed = GameMessage(
      matchId: 'm',
      playerId: 1,
      sequence: 1,
      type: 'ready',
    );
    expect(
      gate.accept(spoofed, activePlayerId: 1, connectionPlayerId: 0),
      isFalse,
    );
  });

  test('host farklı oda ve bilinmeyen oyuncu mesajını reddeder', () {
    final gate = HostCommandGate(matchId: 'oda-a');
    gate.registerPlayer(0);
    final wrongRoom = GameMessage(
      matchId: 'oda-b',
      playerId: 0,
      sequence: 1,
      type: 'ready',
    );
    final unknownPlayer = GameMessage(
      matchId: 'oda-a',
      playerId: 9,
      sequence: 1,
      type: 'ready',
    );
    expect(
      gate.accept(wrongRoom, activePlayerId: 0, connectionPlayerId: 0),
      isFalse,
    );
    expect(
      gate.accept(unknownPlayer, activePlayerId: 0, connectionPlayerId: 9),
      isFalse,
    );
  });

  test('oda listesi oyuncu kimliğini ev sahibi atayacak şekilde yönetir', () {
    final roster = RoomRoster(hostName: 'Ev sahibi');
    expect(roster.add('  Ada  '), 1);
    expect(roster.add('Bora'), 2);
    expect(roster.nameOf(1), 'Ada');
    expect(roster.remove(1), isTrue);
    expect(roster.add('Cem'), 1);
    expect(roster.length, 3);
  });

  test('oda listesi 7 kişiyi aşmaz ve adları sınırlar', () {
    final roster = RoomRoster(hostName: 'Ev sahibi');
    for (var i = 1; i <= 6; i++) {
      expect(roster.add('Oyuncu $i'), i);
    }
    expect(roster.add('Fazla'), isNull);
    expect(roster.add('   '), isNull);
    expect(roster.nameOf(1)!.length, lessThanOrEqualTo(20));
  });

}
