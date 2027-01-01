import 'dart:math';

import 'package:flutter/foundation.dart';

import 'bot.dart';
import 'models.dart';
import 'rules.dart';

/// sonuc: senin atışın düştü, kutu ortada bekliyor; dokununca devam.
/// hedef: silah seçildi, defterde hedef bekleniyor.
enum Phase { atis, hedef, atiliyor, sonuc, secim, botOynuyor, bitti }

/// Oyunun akışını yönetir: sıra, kibrit atışı, seçim, botlar.
typedef NetworkActionCallback = void Function(String action, int? cell, Silah? weapon);

class GameController extends ChangeNotifier {
  static const tossDuration = Duration(milliseconds: 1400);

  /// Kibrit kutusu ekranın ortasında büyük mü gösteriliyor?
  bool get bigToss =>
      humanTurn &&
      (phase == Phase.atis || phase == Phase.atiliyor || phase == Phase.sonuc);

  final List<Player> players;
  final Random rng;
  final int localPlayerId;
  final bool networkClient;
  final bool networkGame;
  final NetworkActionCallback? onNetworkAction;
  late Board board;

  int current = 0;
  int round = 1;
  Phase phase = Phase.atis;
  MatchFace? face;

  /// Her atışta artar; kibrit animasyonu bunu dinler.
  int tossId = 0;

  /// Bu turda kutu kaç kez sallandı.
  int shakes = 0;
  List<int> selection = [];
  Set<int> valid = {};
  List<int> lastDropped = [];
  String message = '';

  /// Kazanan oyuncu; -1 = insan oyuncu elendi.
  int? winner;

  /// Oyundan düşenler, düşme sırasıyla.
  final List<int> eliminated = [];

  /// Oyun bitince: 1., 2., 3. ... sırasıyla oyuncu numaraları.
  List<int> ranking = [];

  /// Senin bu oyunda kazandığın yıldız (bonus dahil).
  int stars = 0;

  /// Zor seviyede birinci olunca verilen ek yıldız.
  bool bonusStar = false;

  /// Gizli yıldızı sen buldun mu? (oyun sonunda +1 yıldız)
  bool foundHiddenStar = false;

  /// Gizli yıldız bulununca artar; ekrandaki kutlama bunu dinler.
  int starEventId = 0;
  int starFinder = -1;
  int starBonusCount = 0;

  /// Bu tur için ipucu (yoksa null).
  String? hint;

  /// Nişan alınan silah (hedef aşamasında).
  Silah? aim;

  /// Silah patlayınca artar; ekrandaki patlama bunu dinler.
  int blastEventId = 0;
  List<int> blastCells = [];
  Silah? lastWeapon;
  bool _disposed = false;

  GameController(this.players, {Random? random, this.localPlayerId = 0, this.networkClient = false, this.networkGame = false, this.onNetworkAction}) : rng = random ?? Random() {
    board = Rules.setup(players, rng);
    _startTurn();
  }

  Player get me => players[current];
  /// Kibritten gelen sayı (1–6).
  int? rolled;
  int get need => rolled ?? 0;
  bool get humanTurn => !me.isBot && current == localPlayerId;
  MoveKind? get kind => Rules.kindOf(board, selection);

  bool get canConfirm =>
      phase == Phase.secim &&
      selection.isNotEmpty &&
      (selection.length == need || valid.isEmpty);

  int countOf(int p) => board.count(p);

  /// Ağa aktarılabilen tam oyun görünümü. Zar ve oyun kuralları yalnızca
  /// ev sahibi cihazda çalışır; istemciler bu görünümü salt okunur uygular.
  Map<String, Object?> exportNetworkSnapshot() => {
        'board': {
          'w': board.w,
          'h': board.h,
          'cells': board.cells,
          'hiddenStar': board.hiddenStar,
          'foundStarCell': board.foundStarCell,
          'foundStarBy': board.foundStarBy,
        },
        'players': [
          for (final p in players)
            {
              'id': p.id,
              'name': p.name,
              'bot': p.isBot,
              'level': p.level.index,
              'capital': p.capital,
              'alive': p.alive,
              'shielded': p.shielded,
              'usedWeapons': p.usedWeapons.map((w) => w.index).toList(),
            },
        ],
        'current': current,
        'round': round,
        'phase': phase.index,
        'face': face?.index,
        'rolled': rolled,
        'tossId': tossId,
        'shakes': shakes,
        'selection': selection,
        'valid': valid.toList(),
        'lastDropped': lastDropped,
        'message': message,
        'winner': winner,
        'eliminated': eliminated,
        'ranking': ranking,
        'stars': stars,
        'bonusStar': bonusStar,
        'foundHiddenStar': foundHiddenStar,
        'starEventId': starEventId,
        'starFinder': starFinder,
        'starBonusCount': starBonusCount,
        'hint': hint,
        'aim': aim?.index,
        'blastEventId': blastEventId,
        'blastCells': blastCells,
        'lastWeapon': lastWeapon?.index,
      };

  /// Ev sahibinden gelen görünümü uygular; yerel rastgelelik/oyun akışı
  /// çalıştırılmaz. İstemci sadece kendisine ait turda etkileşime girebilir.
  void applyNetworkSnapshot(Map<String, Object?> data) {
    if (!networkClient) return;
    final rawBoard = data['board'];
    if (rawBoard is! Map) return;
    final w = rawBoard['w'];
    final h = rawBoard['h'];
    final cells = rawBoard['cells'];
    if (w is! int || h is! int || w <= 0 || h <= 0 || w * h > 3000 || cells is! List || cells.length != w * h) {
      return;
    }
    if (board.w != w || board.h != h) board = Board(w, h);
    for (var i = 0; i < cells.length; i++) {
      final value = cells[i];
      if (value is! int) return;
      board.cells[i] = value;
    }
    board.hiddenStar = rawBoard['hiddenStar'] is int ? rawBoard['hiddenStar'] as int : -1;
    board.foundStarCell = rawBoard['foundStarCell'] is int ? rawBoard['foundStarCell'] as int : -1;
    board.foundStarBy = rawBoard['foundStarBy'] is int ? rawBoard['foundStarBy'] as int : -1;

    final rawPlayers = data['players'];
    if (rawPlayers is List && rawPlayers.length == players.length) {
      for (final raw in rawPlayers) {
        if (raw is! Map) continue;
        final id = raw['id'];
        if (id is! int || id < 0 || id >= players.length) continue;
        final p = players[id];
        p.alive = raw['alive'] == true;
        p.shielded = raw['shielded'] == true;
        p.capital = raw['capital'] is int ? raw['capital'] as int : p.capital;
        p.usedWeapons
          ..clear()
          ..addAll((raw['usedWeapons'] is List ? raw['usedWeapons'] as List : const [])
              .whereType<int>()
              .where((v) => v >= 0 && v < Silah.values.length)
              .map((v) => Silah.values[v]));
      }
    }
    int number(String key, int fallback) => data[key] is int ? data[key] as int : fallback;
    List<int> intList(String key) => (data[key] is List ? data[key] as List : const [])
        .whereType<int>()
        .toList();
    current = number('current', current).clamp(0, players.length - 1);
    round = number('round', round);
    final phaseIndex = number('phase', phase.index);
    if (phaseIndex >= 0 && phaseIndex < Phase.values.length) phase = Phase.values[phaseIndex];
    final faceIndex = data['face'];
    face = faceIndex is int && faceIndex >= 0 && faceIndex < MatchFace.values.length
        ? MatchFace.values[faceIndex]
        : null;
    rolled = data['rolled'] is int ? data['rolled'] as int : null;
    tossId = number('tossId', tossId);
    shakes = number('shakes', shakes);
    selection = intList('selection');
    valid = intList('valid').toSet();
    lastDropped = intList('lastDropped');
    message = data['message'] is String ? data['message'] as String : '';
    winner = data['winner'] is int ? data['winner'] as int : null;
    eliminated
      ..clear()
      ..addAll(intList('eliminated'));
    ranking = intList('ranking');
    stars = number('stars', stars);
    bonusStar = data['bonusStar'] == true;
    foundHiddenStar = networkGame ? starFinder == localPlayerId : data['foundHiddenStar'] == true;
    if (networkGame && phase == Phase.bitti) {
      stars = starsFor(myPlace, players.length) + (foundHiddenStar ? 1 : 0);
      bonusStar = false;
    }
    starEventId = number('starEventId', starEventId);
    starFinder = number('starFinder', starFinder);
    starBonusCount = number('starBonusCount', starBonusCount);
    hint = data['hint'] is String ? data['hint'] as String : null;
    final aimIndex = data['aim'];
    aim = aimIndex is int && aimIndex >= 0 && aimIndex < Silah.values.length
        ? Silah.values[aimIndex]
        : null;
    blastEventId = number('blastEventId', blastEventId);
    blastCells = intList('blastCells');
    final weaponIndex = data['lastWeapon'];
    lastWeapon = weaponIndex is int && weaponIndex >= 0 && weaponIndex < Silah.values.length
        ? Silah.values[weaponIndex]
        : null;
    _notify();
  }

  /// Host tarafından, bağlantısı doğrulanmış oyuncu adına çalıştırılan komut.
  bool applyRemoteAction(int playerId, String action, {int? cell, Silah? weapon}) {
    if (playerId != current || playerId < 0 || playerId >= players.length ||
        players[playerId].isBot || !players[playerId].alive) return false;
    switch (action) {
      case 'toss':
        if (phase != Phase.atis) return false;
        _toss(lucky: shakes == Rules.luckyShakes);
        return true;
      case 'shake':
        if (phase != Phase.atis) return false;
        shakes++;
        message = 'Oyuncu salladı: $shakes';
        _notify();
        return true;
      case 'cell':
        if (cell == null || phase != Phase.secim || !valid.contains(cell)) return false;
        _tryAdd(cell);
        return true;
      case 'undo':
        if (phase != Phase.secim || selection.isEmpty) return false;
        undo();
        return true;
      case 'confirm':
        if (!canConfirm) return false;
        confirm();
        return true;
      case 'weapon':
        if (weapon == null || phase != Phase.atis ||
            players[playerId].usedWeapons.contains(weapon)) return false;
        if (weapon == Silah.kalkan) {
          players[playerId].usedWeapons.add(weapon);
          players[playerId].shielded = true;
          message = '${players[playerId].name} kalkan açtı!';
          _notify();
          return true;
        }
        final targets = weapon == Silah.bomba
            ? Rules.bombTargets(board, players, playerId)
            : Rules.spearTargets(board, players, playerId);
        if (targets.isEmpty) return false;
        aim = weapon;
        valid = targets;
        phase = Phase.hedef;
        message = weapon.aimText;
        _notify();
        return true;
      case 'target':
        if (cell == null || phase != Phase.hedef || !valid.contains(cell)) return false;
        _fire(cell);
        return true;
      case 'cancelAim':
        if (phase != Phase.hedef) return false;
        cancelAim();
        return true;
      default:
        return false;
    }
  }


  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _wait(Duration d) => Future.delayed(d);

  void _startTurn() {
    selection = [];
    valid = {};
    face = null;
    rolled = null;
    shakes = 0;
    hint = null;
    aim = null;
    // Kalkan sahibinin sırası gelince kalkar.
    me.shielded = false;
    if (me.isBot) {
      message = '${me.name} kibrit kutusunu atıyor…';
      _botTurnStart();
    } else {
      phase = Phase.atis;
      message = 'Sıra sende: kutuyu salla, sonra at';
      // İpucu: her 3 turda bir (2., 5., 8. …) ve arada bir sürpriz.
      if (board.hiddenStar >= 0 &&
          (round % 3 == 2 || (round > 1 && rng.nextDouble() < 0.15))) {
        hint = Rules.starHint(board, current, me.capital);
      }
      _notify();
    }
  }

  /// İnsan oyuncu kutuya dokunduğunda.
  void tossByHuman() {
    if (phase != Phase.atis || me.isBot) return;
    _toss(lucky: shakes == Rules.luckyShakes);
  }

  // ---- Silahlar ----

  bool canUse(Silah s) =>
      humanTurn && phase == Phase.atis && !me.usedWeapons.contains(s);

  /// Silah düğmesine basıldı.
  void startAim(Silah s) {
    if (!canUse(s)) return;
    if (s == Silah.kalkan) {
      me.usedWeapons.add(s);
      me.shielded = true;
      message = '🛡️ Kalkan açıldı! Bir sonraki turuna kadar güvendesin.';
      _notify();
      return;
    }
    final t = s == Silah.bomba
        ? Rules.bombTargets(board, players, current)
        : Rules.spearTargets(board, players, current);
    if (t.isEmpty) {
      message = s == Silah.mizrak
          ? 'Mızrak için rakibe en fazla 6 kare uzakta, düz hizada olmalısın'
          : 'Vurulacak rakip kare yok';
      _notify();
      return;
    }
    aim = s;
    valid = t;
    phase = Phase.hedef;
    message = s.aimText;
    _notify();
  }

  void cancelAim() {
    if (phase != Phase.hedef) return;
    aim = null;
    valid = {};
    phase = Phase.atis;
    message = 'Sıra sende: kutuyu salla, sonra at';
    _notify();
  }

  /// Silahı ateşle: kareleri sil, patlamayı göster.
  MoveResult _useWeapon(Silah s, int target) {
    final cells = s == Silah.bomba
        ? Rules.bombCells(board, players, current, target)
        : Rules.spearCells(board, players, current, target);
    me.usedWeapons.add(s);
    final res = Rules.removeCells(board, players, cells);
    lastDropped = res.dropped;
    blastCells = cells;
    lastWeapon = s;
    blastEventId++;
    final who = me.isBot ? me.name : 'Sen';
    final verb = s == Silah.bomba
        ? (me.isBot ? 'bomba attı' : 'bomba attın')
        : (me.isBot ? 'mızrak sapladı' : 'mızrak sapladın');
    message = '${s.emoji} $who $verb: ${cells.length} kare'
        '${res.dropped.isNotEmpty ? ' (+${res.dropped.length} koptu)' : ''}';
    return res;
  }

  Future<void> _fire(int target) async {
    final s = aim;
    if (s == null) return;
    _useWeapon(s, target);
    aim = null;
    valid = {};
    phase = Phase.botOynuyor; // patlama sırasında dokunma yok
    _notify();
    await _wait(const Duration(milliseconds: 1100));
    if (_disposed) return;
    phase = Phase.atis; // silah ekstra: şimdi kibriti at
    message = 'Şimdi kibriti at!';
    _notify();
  }

  Future<void> _botTurnStart() async {
    final w = Bot.chooseWeapon(board, players, current, round, rng);
    if (w != null) {
      if (w.$1 == Silah.kalkan) {
        me.usedWeapons.add(Silah.kalkan);
        me.shielded = true;
        message = '🛡️ ${me.name} kalkan açtı!';
      } else {
        _useWeapon(w.$1, w.$2);
      }
      phase = Phase.botOynuyor;
      _notify();
      await _wait(const Duration(milliseconds: 1300));
      if (_disposed) return;
      message = '${me.name} kibrit kutusunu atıyor…';
    }
    _toss();
  }

  /// Ortadaki kutuya dokununca: kutu yerine döner, kare seçimi başlar.
  void acceptResult() {
    if (phase != Phase.sonuc) return;
    _beginHumanSelection();
  }

  /// Kutu parmakla bir kez sağa sola sallandı.
  void shake() {
    if (phase != Phase.atis || me.isBot) return;
    shakes++;
    message = 'Salladın: $shakes';
    _notify();
  }

  Future<void> _toss({bool lucky = false}) async {
    rolled = Rules.roll(rng, lucky: lucky);
    face = MatchFaceInfo.forNumber(rolled!);
    phase = Phase.atiliyor;
    tossId++;
    _notify();
    await _wait(tossDuration);
    if (_disposed) return;
    if (me.isBot) {
      await _botPlay();
    } else {
      // Kutu geldiği yüzde ortada kalır; sen dokununca devam edilir.
      phase = Phase.sonuc;
      message = '${face!.label} geldi: $need kare! Devam için dokun';
      _notify();
    }
  }

  void _beginHumanSelection() {
    phase = Phase.secim;
    valid = Rules.validNext(board, players, current, selection);
    if (valid.isEmpty) {
      message = 'Oynayacak kare yok, sıra geçiyor';
      _notify();
      _passAfterDelay();
      return;
    }
    message = '${face!.label} geldi: $need kare. '
        'Boş kare → ekle, rakip kare → kes';
    _notify();
  }

  Future<void> _passAfterDelay() async {
    await _wait(const Duration(milliseconds: 1200));
    if (_disposed) return;
    _next();
  }

  // ---- İnsan oyuncunun seçimleri ----

  void tapCell(int i) {
    if (phase == Phase.hedef) {
      if (valid.contains(i)) _fire(i);
      return;
    }
    if (phase != Phase.secim) return;
    if (selection.isNotEmpty && selection.last == i) {
      undo();
      return;
    }
    _tryAdd(i);
  }

  void dragCell(int i) {
    if (phase != Phase.secim) return;
    _tryAdd(i);
  }

  void _tryAdd(int i) {
    if (selection.contains(i) || selection.length >= need) return;
    if (!valid.contains(i)) return;
    selection.add(i);
    _refreshValid();
  }

  void undo() {
    if (phase != Phase.secim || selection.isEmpty) return;
    selection.removeLast();
    _refreshValid();
  }

  void _refreshValid() {
    valid = selection.length < need
        ? Rules.validNext(board, players, current, selection)
        : <int>{};
    final left = need - selection.length;
    if (selection.isEmpty) {
      message = '$need kare: boş kare → ekle, rakip kare → kes';
    } else if (left > 0 && valid.isNotEmpty) {
      message = kind == MoveKind.ekle
          ? '$left kare daha ekle'
          : '$left kare daha kes';
    } else {
      message = 'Hazır! Onayla';
    }
    _notify();
  }

  void confirm() {
    if (!canConfirm) return;
    _commit();
  }

  // ---- Botlar ----

  Future<void> _botPlay() async {
    phase = Phase.botOynuyor;
    message = '${me.name}: ${face!.label} geldi, $need kare';
    _notify();
    await _wait(const Duration(milliseconds: 350));
    final move = Bot.chooseMove(board, players, current, need, rng);
    if (move.isEmpty) {
      message = '${me.name} oynayamadı, pas';
      _notify();
      _passAfterDelay();
      return;
    }
    for (final c in move) {
      if (_disposed) return;
      selection.add(c);
      _notify();
      await _wait(const Duration(milliseconds: 220));
    }
    await _wait(const Duration(milliseconds: 350));
    if (_disposed) return;
    _commit();
  }

  // ---- Ortak ----

  void _commit() {
    final mover = me;
    final res = Rules.apply(board, players, current, selection);
    lastDropped = res.dropped;
    if (res.starFound) {
      starFinder = mover.id;
      starBonusCount = res.bonus.length;
      starEventId++;
      if (!mover.isBot && mover.id == localPlayerId) foundHiddenStar = true;
    }
    final verb = res.kind == MoveKind.ekle ? 'ekledi' : 'kesti';
    final who = mover.isBot ? mover.name : 'Sen';
    final verbYou = res.kind == MoveKind.ekle ? 'ekledin' : 'kestin';
    message = mover.isBot
        ? '$who ${selection.length} kare $verb'
        : '$who ${selection.length} kare $verbYou';
    if (res.victim != null) {
      final v = players[res.victim!];
      if (res.victimEliminated) {
        v.alive = false;
        eliminated.add(v.id);
        message = v.isBot
            ? '${v.name} başkentini kaybetti, oyundan çıktı!'
            : 'Başkentin düştü!';
      } else if (res.dropped.isNotEmpty) {
        message += ' · ${v.isBot ? v.name : "senin"} '
            '${res.dropped.length} karen koptu';
        if (v.isBot) {
          message = message.replaceFirst('karen koptu', 'karesi koptu');
        }
      }
    }
    if (res.starFound) {
      message = mover.isBot
          ? '${mover.name} gizli yıldızı buldu! +${res.bonus.length} kare'
          : 'Gizli yıldızı buldun! +${res.bonus.length} kare, +1 yıldız';
    }
    selection = [];
    valid = {};
    phase = Phase.botOynuyor; // geçiş anında dokunmayı kapat
    _notify();
    _afterMove(extra: res.starFound ? 1700 : 0);
  }

  Future<void> _afterMove({int extra = 0}) async {
    await _wait(Duration(milliseconds: 900 + extra));
    if (_disposed) return;
    _next();
  }

  void _next() {
    final alive = players.where((p) => p.alive).toList();
    final human = players.firstWhere((p) => !p.isBot);
    if (!networkGame && !human.alive) {
      _finish(-1);
      return;
    }
    if (alive.length == 1) {
      _finish(alive.first.id);
      return;
    }
    var n = current;
    do {
      n = (n + 1) % players.length;
      if (n == 0) round++;
    } while (!players[n].alive);
    if (round > Rules.maxRounds) {
      round = Rules.maxRounds;
      // Tur sınırı: en büyük ülke kazanır.
      alive.sort((a, b) => countOf(b.id).compareTo(countOf(a.id)));
      _finish(alive.first.id);
      return;
    }
    current = n;
    _startTurn();
  }

  /// Sıralama: ayakta kalanlar büyüklüğe göre, sonra en son düşenden
  /// ilk düşene doğru.
  List<int> _computeRanking() {
    final alive = players.where((p) => p.alive).map((p) => p.id).toList()
      ..sort((a, b) => countOf(b).compareTo(countOf(a)));
    return [...alive, ...eliminated.reversed];
  }

  /// 1. → 3 yıldız, 2. → 2, 3. → 1; sonuncu yıldız alamaz.
  static int starsFor(int place, int playerCount) {
    if (place >= playerCount) return 0;
    return (4 - place).clamp(0, 3);
  }

  int get myPlace => ranking.indexOf(localPlayerId) + 1;

  void _finish(int w) {
    final human = players.firstWhere((p) => !p.isBot);
    if (!human.alive && !eliminated.contains(human.id)) {
      eliminated.add(human.id);
    }
    ranking = _computeRanking();
    if (w >= 0 && ranking.isNotEmpty && ranking.first != w) {
      ranking
        ..remove(w)
        ..insert(0, w);
    }
    stars = starsFor(myPlace, players.length);
    bonusStar = !networkGame && myPlace == 1 &&
        players.where((p) => p.isBot).every((p) => p.level == BotLevel.zor);
    if (bonusStar) stars++;
    if (foundHiddenStar) stars++;
    winner = w;
    phase = Phase.bitti;
    if (w == -1) {
      message = 'Ülken haritadan silindi';
    } else if (players[w].isBot) {
      message = '${players[w].name} kazandı';
    } else {
      message = 'Kazandın!';
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
