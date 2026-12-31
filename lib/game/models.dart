import 'package:flutter/material.dart';

/// Kibrit kutusunun düşebileceği yüzler.
enum MatchFace { yatik, yan, dik }

/// Kibrit kutusunun 6 yüzü zar gibi 1–6 verir:
/// geniş yüzler (yatık) 1–2, uzun kenarlar (yan) 3–4, kısa uçlar (dik) 5–6.
extension MatchFaceInfo on MatchFace {
  static MatchFace forNumber(int n) =>
      n <= 2 ? MatchFace.yatik : (n <= 4 ? MatchFace.yan : MatchFace.dik);

  String get label {
    switch (this) {
      case MatchFace.yatik:
        return 'Yatık';
      case MatchFace.yan:
        return 'Yan';
      case MatchFace.dik:
        return 'Dik';
    }
  }
}

enum BotLevel { kolay, orta, zor }

/// Oyun başına bir kez kullanılabilen özel silahlar.
enum Silah { bomba, mizrak, kalkan }

extension SilahInfo on Silah {
  String get label => switch (this) {
        Silah.bomba => 'Bomba',
        Silah.mizrak => 'Mızrak',
        Silah.kalkan => 'Kalkan',
      };

  String get emoji => switch (this) {
        Silah.bomba => '💣',
        Silah.mizrak => '🔱',
        Silah.kalkan => '🛡️',
      };

  String get aimText => switch (this) {
        Silah.bomba => 'Bombayı atacağın rakip kareye dokun',
        Silah.mizrak =>
          'Mızrağı saplayacağın rakip kareye dokun (ülkenden düz bir hatta)',
        Silah.kalkan => '',
      };
}

extension BotLevelInfo on BotLevel {
  String get label {
    switch (this) {
      case BotLevel.kolay:
        return 'Kolay';
      case BotLevel.orta:
        return 'Orta';
      case BotLevel.zor:
        return 'Zor';
    }
  }
}

class Player {
  final int id;
  final String name;
  final Color color;
  final bool isBot;
  final BotLevel level;
  int capital;
  bool alive = true;

  /// Bu oyunda kullanılmış silahlar (her biri bir kez).
  final Set<Silah> usedWeapons = {};

  /// Kalkan açık: bir sonraki turuna kadar kesilemez, bombalanamaz.
  bool shielded = false;

  Player({
    required this.id,
    required this.name,
    required this.color,
    required this.isBot,
    this.level = BotLevel.orta,
    this.capital = -1,
  });
}

/// Hamlenin türü: kendi ülkene ekleme ya da rakipten kesme.
enum MoveKind { ekle, kes }

/// Oyuncu renkleri: tükenmez kalem tonları.
const List<Color> kPenColors = [
  Color(0xFF1E4FA8), // mavi
  Color(0xFFC62828), // kırmızı
  Color(0xFF2E7D32), // yeşil
  Color(0xFF6A1B9A), // mor
  Color(0xFFEF6C00), // turuncu
  Color(0xFF00838F), // turkuaz
  Color(0xFFAD1457), // fuşya
];

const List<String> kBotNames = [
  'Kurşun', 'Silgi', 'Pergel', 'Cetvel', 'Kalemtıraş', 'Mürekkep',
];
