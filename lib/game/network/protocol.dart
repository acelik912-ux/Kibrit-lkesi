import 'dart:convert';

/// Wire format shared by every device in a Bluetooth match.
class GameMessage {
  static const int currentVersion = 1;

  final int version;
  final String matchId;
  final int playerId;
  final int sequence;
  final String type;
  final Map<String, Object?> payload;

  const GameMessage({
    this.version = currentVersion,
    required this.matchId,
    required this.playerId,
    required this.sequence,
    required this.type,
    this.payload = const {},
  });

  Map<String, Object?> toJson() => {
        'v': version,
        'match': matchId,
        'player': playerId,
        'seq': sequence,
        'type': type,
        'payload': payload,
      };

  String toWire() => '${jsonEncode(toJson())}\n';

  static GameMessage fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Mesaj nesne olmalı.');
    final map = Map<String, Object?>.from(value);
    final version = map['v'];
    final match = map['match'];
    final player = map['player'];
    final sequence = map['seq'];
    final type = map['type'];
    final payload = map['payload'];
    if (version is! int ||
        match is! String ||
        match.isEmpty ||
        player is! int ||
        sequence is! int ||
        sequence < 1 ||
        type is! String ||
        type.isEmpty ||
        payload is! Map) {
      throw const FormatException('Mesaj alanları geçersiz.');
    }
    return GameMessage(
      version: version,
      matchId: match,
      playerId: player,
      sequence: sequence,
      type: type,
      payload: Map<String, Object?>.from(payload),
    );
  }
}

/// RFCOMM is a byte stream: one read may contain half a message or many.
/// This decoder buffers chunks and emits only complete newline-delimited JSON.
class JsonLineFrameDecoder {
  JsonLineFrameDecoder({this.maxFrameBytes = 65536});

  final int maxFrameBytes;
  final List<int> _pending = [];

  List<GameMessage> add(List<int> bytes) {
    final messages = <GameMessage>[];
    for (final byte in bytes) {
      if (byte == 10) {
        if (_pending.isEmpty) continue;
        if (_pending.last == 13) _pending.removeLast();
        final line = utf8.decode(_pending, allowMalformed: false);
        _pending.clear();
        messages.add(GameMessage.fromJson(jsonDecode(line)));
      } else {
        _pending.add(byte);
        if (_pending.length > maxFrameBytes) {
          _pending.clear();
          throw const FormatException('Bluetooth mesajı izin verilen boyutu aştı.');
        }
      }
    }
    return messages;
  }

  void reset() => _pending.clear();
}

/// Minimal host-side gate. The host remains authoritative: clients cannot
/// submit commands for another player, replay old sequences, or play out of turn.
class HostCommandGate {
  HostCommandGate({required this.matchId});

  static const int maxPlayers = 7;
  static const Set<String> _allowedTypes = {
    'ready',
    'sync_request',
    'toss',
    'move',
    'weapon',
  };

  final String matchId;
  final Set<int> _players = {};
  final Map<int, int> _lastSequence = {};

  int get playerCount => _players.length;

  bool registerPlayer(int playerId) {
    if (playerId < 0 || _players.contains(playerId) || _players.length >= maxPlayers) {
      return false;
    }
    _players.add(playerId);
    _lastSequence[playerId] = 0;
    return true;
  }

  bool removePlayer(int playerId) {
    _lastSequence.remove(playerId);
    return _players.remove(playerId);
  }

  bool accept(
    GameMessage message, {
    required int activePlayerId,
    required int connectionPlayerId,
  }) {
    if (message.version != GameMessage.currentVersion ||
        message.matchId != matchId ||
        message.playerId != connectionPlayerId ||
        !_players.contains(message.playerId) ||
        !_allowedTypes.contains(message.type)) {
      return false;
    }

    final last = _lastSequence[message.playerId] ?? 0;
    if (message.sequence != last + 1) return false;

    final isTurnAction = const {'toss', 'move', 'weapon'}.contains(message.type);
    if (isTurnAction && message.playerId != activePlayerId) return false;

    _lastSequence[message.playerId] = message.sequence;
    return true;
  }
}


/// Host-side room roster. Player 0 is always the host; remote IDs are assigned
/// by the host and never accepted from a joining device.
class RoomRoster {
  RoomRoster({required String hostName}) {
    _members[0] = _cleanName(hostName);
  }

  static const int maxPlayers = 7;
  final Map<int, String> _members = {};

  int get length => _members.length;
  List<Map<String, Object>> get snapshot => [
        for (final entry in _members.entries)
          {'id': entry.key, 'name': entry.value},
      ];

  int? add(String requestedName) {
    if (_members.length >= maxPlayers) return null;
    final name = _cleanName(requestedName);
    if (name.isEmpty) return null;
    for (var id = 1; id < maxPlayers; id++) {
      if (!_members.containsKey(id)) {
        _members[id] = name;
        return id;
      }
    }
    return null;
  }

  bool remove(int playerId) {
    if (playerId == 0) return false;
    return _members.remove(playerId) != null;
  }

  String? nameOf(int playerId) => _members[playerId];

  static String _cleanName(String value) {
    final clean = value.trim().replaceAll(RegExp(r'[\r\n]'), '');
    return clean.length > 20 ? clean.substring(0, 20) : clean;
  }
}
