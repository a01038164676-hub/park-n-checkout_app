import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../jwt.dart';

/// 즐겨찾기 주차장 (PC 버전 FavoriteService). 회원·비회원 모두 로그인해야 사용
class FavoriteService {
  FavoriteService(this.app);

  /// 한 사람당 최대 개수 (목록이 너무 길어지지 않게)
  static const maxFavorites = 100;

  final App app;

  Db get db => app.db;

  /// U:회원아이디 / G:비회원번호
  static String ownerKey(Principal p) => p.isUser ? 'U:${p.id}' : 'G:${p.id}';

  /// 저장한 순서대로. 그 사이 지워진 주차장은 건너뜀
  Future<List<Map<String, Object?>>> list(Principal p) async {
    final favs = await db.query(
      'SELECT favorite_id, lot_id, created_at FROM favorite WHERE owner_key = @k ORDER BY created_at ASC, favorite_id ASC',
      {'k': ownerKey(p)},
    );
    if (favs.isEmpty) return [];
    final ids = favs.map((f) => f.i('lot_id')).toList();
    final rows = await db.query('SELECT $lotColumns FROM parking_lot WHERE lot_id IN (${ids.join(',')})');
    final lots = rows.map(Lot.new).toList();
    final summaries = await app.parking.summaries(lots);
    final result = <Map<String, Object?>>[];
    var order = 1;
    for (final f in favs) {
      final s = summaries[f.i('lot_id')];
      if (s == null) continue;
      result.add({'favoriteId': f.i('favorite_id'), 'order': order++, 'savedAt': f.s('created_at'), 'lot': s.toJson()});
    }
    return result;
  }

  /// 즐겨찾기에 추가 (이미 있으면 그대로 - 저장 순서도 바뀌지 않음)
  Future<Map<String, Object?>> add(Principal p, int lotId) async {
    final row = await db.one('SELECT $lotColumns FROM parking_lot WHERE lot_id = @id', {'id': lotId});
    if (row == null) throw ApiException(ErrorCode.NOT_FOUND_LOT);
    final key = ownerKey(p);
    var fav = await _find(key, lotId);
    if (fav == null) {
      if (await db.count('SELECT count(*) FROM favorite WHERE owner_key = @k', {'k': key}) >= maxFavorites) {
        throw ApiException(ErrorCode.INVALID_REQUEST, '즐겨찾기는 $maxFavorites곳까지 저장할 수 있습니다. 쓰지 않는 즐겨찾기를 지워 주세요.');
      }
      // 두 번 빠르게 눌러도 한 번만 저장 (UNIQUE(owner_key, lot_id))
      await db.exec(
        'INSERT OR IGNORE INTO favorite (owner_key, user_id, guest_id, lot_id, created_at) VALUES (@k, @u, @g, @lot, @at)',
        {'k': key, 'u': p.userId, 'g': p.guestId, 'lot': lotId, 'at': DateTime.now().toIso8601String()},
      );
      fav = await _find(key, lotId);
    }
    final lot = Lot(row);
    final summary = (await app.parking.summaries([lot]))[lotId]!;
    return {'favoriteId': fav?.i('favorite_id'), 'order': 0, 'savedAt': fav?.s('created_at'), 'lot': summary.toJson()};
  }

  /// 즐겨찾기에서 빼기 (없어도 오류 아님)
  Future<bool> remove(Principal p, int lotId) async =>
      await db.exec('DELETE FROM favorite WHERE owner_key = @k AND lot_id = @lot', {'k': ownerKey(p), 'lot': lotId}) > 0;

  Future<Row?> _find(String key, int lotId) =>
      db.one('SELECT favorite_id, created_at FROM favorite WHERE owner_key = @k AND lot_id = @lot', {'k': key, 'lot': lotId});
}
