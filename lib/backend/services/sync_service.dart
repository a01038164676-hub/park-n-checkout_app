import 'dart:async';
import 'dart:math' as math;

import '../app.dart';
import '../clients.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../util.dart';

Map<String, Object?> syncResult(String type, int pages, int fetched, int inserted, int updated, int skipped, int totalCount,
        String? error) =>
    {
      'type': type,
      'pages': pages,
      'fetched': fetched,
      'inserted': inserted,
      'updated': updated,
      'skipped': skipped,
      'totalCount': totalCount,
      'error': error,
    };

/// 공공데이터 → 주차장 테이블 동기화, 장소별 연관주차장 계산 (예전 ParkingDataSyncService)
class ParkingDataSyncService {
  ParkingDataSyncService(this.app);

  static const sourcePublic = 'PUBLIC_DATA';
  static const _placeLinkRadiusM = 1500;
  static const _placeLinkMax = 50;

  final App app;
  bool _running = false;
  int _progressPage = 0;
  int _progressFetched = 0;
  int _progressTotal = 0;
  DateTime? _progressStartedAt;
  Future<int>? _rebuilding;

  Db get db => app.db;

  Map<String, Object?> progress() => {
        'running': _running,
        'page': _progressPage,
        'fetched': _progressFetched,
        'totalCount': _progressTotal,
        'startedAt': fmtDateTimeN(_progressStartedAt),
      };

  bool get running => _running;

  Future<Row?> lastSync() =>
      db.one("SELECT * FROM data_sync_log WHERE sync_type = 'STANDARD' ORDER BY started_at DESC, sync_id DESC LIMIT 1");

  Future<Row?> lastCompletedSync() => db.one(
      "SELECT * FROM data_sync_log WHERE sync_type = 'STANDARD' AND completed = 1 ORDER BY started_at DESC, sync_id DESC LIMIT 1");

  /// 서버 시작 시: 끝까지 성공한 동기화가 없거나 오래됐으면 백그라운드로 받기
  Future<void> syncOnStartup() async {
    try {
      final existing = await db.count('SELECT count(*) FROM parking_lot WHERE source = @s', {'s': sourcePublic});
      final done = await lastCompletedSync();
      final resyncDays = app.cfg.resyncDays;
      if (done != null) {
        final at = done.t('started_at')!;
        final fresh = resyncDays <= 0 || at.isAfter(DateTime.now().subtract(Duration(days: resyncDays)));
        if (fresh) {
          app.info('[동기화] 공공데이터 주차장 $existing건 (마지막 전체 동기화 ${fmtDateTime(at)}) - 시작 시 동기화를 건너뜁니다.');
          return;
        }
        app.info('[동기화] 마지막 전체 동기화가 $resyncDays일보다 오래되어 다시 받습니다.');
      } else if (existing > 0) {
        app.info('[동기화] 공공데이터 $existing건이 있지만 끝까지 성공한 기록이 없어 이어서 받습니다(이미 있는 건은 갱신).');
      }
      final r = await syncStandardData(app.cfg.syncMaxPages);
      app.info('[동기화] 표준데이터 결과: $r');
      if (r['error'] == null && app.kotsa.isConfigured) {
        final k = await syncKotsa(app.cfg.kotsaDefaultSidoCd, 5);
        app.info('[동기화] 한국교통안전공단 연결 결과: $k');
      }
    } catch (e) {
      app.warn('[동기화] 시작 시 동기화 실패 (기존 데이터로 계속 동작): $e');
    }
  }

  void syncStandardDataInBackground(int maxPages) {
    unawaited(syncStandardData(maxPages).then((r) => app.info('[동기화] 수동 동기화 결과: $r')).catchError((Object e) {
      app.warn('[동기화] 수동 동기화 실패: $e');
    }));
  }

  Future<Map<String, Object?>> syncStandardData(int maxPages) async {
    if (!app.publicData.isConfigured) {
      return syncResult('STANDARD', 0, 0, 0, 0, 0, 0, '공공데이터 serviceKey 가 설정되지 않았습니다.');
    }
    if (_running) return syncResult('STANDARD', 0, 0, 0, 0, 0, 0, '이미 동기화가 진행 중입니다.');
    _running = true;
    var pages = 0, failedPages = 0, fetched = 0, inserted = 0, updated = 0, skipped = 0, total = 0;
    String? error;
    var reachedEnd = false;
    int? logId;
    _progressPage = 0;
    _progressFetched = 0;
    _progressTotal = 0;
    _progressStartedAt = DateTime.now();
    try {
      logId = await db.insert(
        "INSERT INTO data_sync_log (sync_type, started_at) VALUES ('STANDARD', @now)",
        {'now': sqlTs(DateTime.now())},
      );
      final rows = math.max(10, math.min(1000, app.cfg.rowsPerPage));
      for (var page = 1; page <= math.max(1, maxPages); page++) {
        _progressPage = page;
        PageResult result;
        try {
          result = await _fetchWithRetry(page, rows);
        } catch (e) {
          failedPages++;
          error = '$page페이지: ${e is ApiException ? e.message : e}';
          app.warn('[동기화] 표준데이터 $page페이지를 3번 시도했지만 실패 - 다음 페이지로 넘어갑니다: $error');
          if (page == 1) break; // 첫 페이지부터 안 되면 키/네트워크 문제 → 더 시도하지 않음
          if (total > 0 && page * rows >= total) {
            reachedEnd = true;
            break;
          }
          continue;
        }
        pages++;
        total = math.max(total, result.totalCount);
        _progressTotal = total;
        if (result.items.isEmpty) {
          reachedEnd = true;
          break;
        }
        fetched += result.items.length;
        _progressFetched = fetched;
        try {
          final counts = await db.tx((tx) => _upsertPage(tx, result.items));
          inserted += counts.$1;
          updated += counts.$2;
          skipped += counts.$3;
        } catch (e) {
          // DB 저장 오류 - 이 페이지만 건너뛰고 계속
          failedPages++;
          error = '$page페이지 저장 실패: $e';
          app.warn('[동기화] 표준데이터 $page페이지 저장 실패 - 다음 페이지로 넘어갑니다: $e');
        }
        app.info('[동기화] 표준데이터 $page페이지 처리 (누적 $fetched건 / 전체 $total건)');
        if (total > 0 && page * rows >= total) {
          reachedEnd = true;
          break;
        }
      }
      if (reachedEnd && fetched == 0 && error == null) {
        error = 'API 응답에서 주차장을 0건 읽었습니다 (totalCount=$total). 응답 형식이 바뀌었는지 확인하세요.';
      }
      if (!reachedEnd && error == null) {
        error = '최대 페이지 수($maxPages)에 도달했습니다. pnc.public-data.sync-max-pages 를 늘리세요.';
      }
      if (inserted + updated > 0) await rebuildPlaceLinks();
    } catch (e) {
      error = e is ApiException ? e.message : '$e';
      app.warn('[동기화] 표준데이터 실패: $e');
    } finally {
      // 0건을 받고 "끝"으로 판단한 경우는 완료로 치지 않음 (다음 시작 때 다시 받음)
      final completed = reachedEnd && failedPages == 0 && fetched > 0;
      if (logId != null) {
        try {
          await db.exec(
            'UPDATE data_sync_log SET finished_at = @now, total_count = @total, pages = @pages, failed_pages = @failed, '
            'fetched = @fetched, inserted = @ins, updated = @upd, skipped = @skip, completed = @done, error_message = @err '
            'WHERE sync_id = @id',
            {
              'now': sqlTs(DateTime.now()),
              'total': total,
              'pages': pages,
              'failed': failedPages,
              'fetched': fetched,
              'ins': inserted,
              'upd': updated,
              'skip': skipped,
              'done': completed,
              'err': truncate(error, 500),
              'id': logId,
            },
          );
        } catch (e) {
          app.warn('[동기화] 동기화 기록 저장 실패: $e');
        }
      }
      _running = false;
    }
    return syncResult('STANDARD', pages, fetched, inserted, updated, skipped, total, error);
  }

  Future<PageResult> _fetchWithRetry(int page, int rows) async {
    Object? last;
    for (final waitMs in const [0, 3000, 8000]) {
      if (waitMs > 0) await Future<void>.delayed(Duration(milliseconds: waitMs));
      try {
        return await app.publicData.fetchPage(page, rows);
      } catch (e) {
        last = e;
        app.info('[동기화] $page페이지 요청 실패, 다시 시도합니다: ${e is ApiException ? e.message : e}');
      }
    }
    throw last!;
  }

  /// 한 페이지 저장 (새 주차장 추가 / 있던 주차장 갱신). 반환: (추가, 갱신, 건너뜀)
  Future<(int, int, int)> _upsertPage(Tx tx, List<Object?> items) async {
    var ins = 0, upd = 0, skip = 0;
    final prepared = <(String?, Map<String, Object?>)>[];
    final ratio = app.cfg.reservableRatio;
    final now = sqlTs(DateTime.now());
    for (final n in items) {
      final lat = jDouble(n, ['latitude']);
      final lng = jDouble(n, ['longitude']);
      final name = jText(n, ['prkplceNm']);
      final externalId = jText(n, ['prkplceNo']);
      if (lat == null || lng == null || name == null || lat < 33 || lat > 39 || lng < 124 || lng > 132) {
        skip++;
        continue;
      }
      final address = jText(n, ['rdnmadr', 'lnmadr']);
      final category = jText(n, ['prkplceSe']);
      final type = jText(n, ['prkplceType']);
      final total = jInt(n, 0, ['prkcmprt']);
      final reservable = math.max(1, (total * ratio).floor());
      final chargeInfo = jText(n, ['parkingchrgeInfo']);
      final basicTime = jInt(n, 0, ['basicTime']);
      final basicCharge = jInt(n, 0, ['basicCharge']);
      final addUnitTime = jInt(n, 0, ['addUnitTime']);
      final addUnitCharge = jInt(n, 0, ['addUnitCharge']);
      final dayTicket = jInt(n, 0, ['dayCmmtkt']);
      final free = chargeInfo == '무료' || (basicCharge <= 0 && addUnitCharge <= 0 && dayTicket <= 0);
      final hourly = free ? 0 : hourlyFee(basicTime, basicCharge, addUnitTime, addUnitCharge);
      final daily = free ? 0 : math.max(0, dayTicket);
      final special = jText(n, ['spcmnt']);
      final nameAndNote = '$name ${special ?? ''}';
      final suvAllowed = !(nameAndNote.contains('기계식') || nameAndNote.contains('타워'));
      final oper = _operInfo(n);
      final phone = jText(n, ['phoneNumber']);
      // 초과 요금 기준 (주차장별, 0 이하 값은 "정보 없음")
      final validRule = !free && addUnitTime > 0 && addUnitCharge > 0;

      final params = <String, Object?>{
        'name': truncate(name, 100),
        'address': truncate(address, 200),
        'lat': lat,
        'lng': lng,
        'category': truncate(category, 10),
        'type': truncate(type, 10),
        'total': math.max(0, total),
        'reservable': math.max(1, reservable),
        'hourly': math.max(0, hourly),
        'daily': math.max(0, daily),
        'free': free,
        'suv': suvAllowed,
        'oper': truncate(oper, 200),
        'phone': truncate(phone, 30),
        'source': sourcePublic,
        'ext': truncate(externalId, 50),
        'unitMin': validRule ? addUnitTime : null,
        'unitFee': validRule ? addUnitCharge : null,
        'now': now,
      };
      prepared.add((externalId, params));
    }

    // 이 페이지에 이미 있는 주차장 번호를 한 번에 찾기 (500개씩 - SQLite 변수 개수 제한)
    final existingIds = <String, int>{};
    final extIds = [for (final e in prepared) if (e.$1 != null) e.$1!];
    for (var i = 0; i < extIds.length; i += 500) {
      final chunk = extIds.sublist(i, math.min(extIds.length, i + 500));
      final names = {for (var k = 0; k < chunk.length; k++) 'e$k': chunk[k]};
      final rows = await tx.query(
        'SELECT lot_id, external_id FROM parking_lot WHERE external_id IN (${names.keys.map((k) => '@$k').join(', ')}) '
        'ORDER BY lot_id',
        names,
      );
      for (final r in rows) {
        existingIds.putIfAbsent(r.s('external_id')!, () => r.i('lot_id'));
      }
    }

    // 저장은 한 번에 (Batch) - 휴대폰에서 1000건을 하나씩 저장하면 느림
    final batch = tx.batch();
    final insertedExt = <String>{};
    for (final e in prepared) {
      final id = e.$1 == null ? null : existingIds[e.$1];
      if (id == null) {
        // 같은 페이지 안에 같은 관리번호가 두 번 나오면 한 번만
        if (e.$1 != null && !insertedExt.add(e.$1!)) {
          skip++;
          continue;
        }
        tx.addToBatch(
          batch,
          'INSERT INTO parking_lot (name, address, latitude, longitude, lot_category, lot_type, total_spaces, reservable_spaces, '
          'base_hourly_fee, base_daily_fee, is_free, suv_allowed, oper_info, phone, source, external_id, add_unit_minutes, '
          'add_unit_fee, created_at, updated_at) VALUES (@name, @address, @lat, @lng, @category, @type, @total, @reservable, '
          '@hourly, @daily, @free, @suv, @oper, @phone, @source, @ext, @unitMin, @unitFee, @now, @now)',
          e.$2,
        );
        ins++;
      } else {
        tx.addToBatch(
          batch,
          'UPDATE parking_lot SET name = @name, address = @address, latitude = @lat, longitude = @lng, lot_category = @category, '
          'lot_type = @type, total_spaces = @total, reservable_spaces = @reservable, base_hourly_fee = @hourly, '
          'base_daily_fee = @daily, is_free = @free, suv_allowed = @suv, oper_info = @oper, phone = @phone, source = @source, '
          'external_id = @ext, add_unit_minutes = @unitMin, add_unit_fee = @unitFee, updated_at = @now '
          'WHERE lot_id = @id',
          {...e.$2, 'id': id},
        );
        upd++;
      }
    }
    await batch.commit(noResult: true);
    return (ins, upd, skip);
  }

  /// 1시간 요금 = 기본요금 + (60분 - 기본시간)을 추가단위로 올림 x 추가요금
  static int hourlyFee(int basicTime, int basicCharge, int addUnitTime, int addUnitCharge) {
    if (basicTime <= 0) {
      if (addUnitTime > 0 && addUnitCharge > 0) return (60.0 / addUnitTime).ceil() * addUnitCharge;
      return math.max(0, basicCharge);
    }
    if (basicTime >= 60 || addUnitTime <= 0) return math.max(0, basicCharge);
    final remain = 60 - basicTime;
    final units = (remain / addUnitTime).ceil();
    return math.max(0, basicCharge + units * math.max(0, addUnitCharge));
  }

  static String? _operInfo(Object? n) {
    final sb = StringBuffer();
    void appendTime(String label, String? open, String? close) {
      if (open == null && close == null) return;
      if (sb.isNotEmpty) sb.write(' / ');
      sb.write('$label ${open ?? '?'}~${close ?? '?'}');
    }

    appendTime('평일', jText(n, ['weekdayOperOpenHhmm']), jText(n, ['weekdayOperColseHhmm', 'weekdayOperCloseHhmm']));
    appendTime('토', jText(n, ['satOperOperOpenHhmm', 'satOperOpenHhmm']), jText(n, ['satOperCloseHhmm']));
    appendTime('공휴일', jText(n, ['holidayOperOpenHhmm']), jText(n, ['holidayCloseOpenHhmm', 'holidayOperCloseHhmm']));
    final days = jText(n, ['operDay']);
    if (days != null) sb.write('${sb.isEmpty ? '' : ' / '}운영요일: $days');
    return sb.isEmpty ? null : sb.toString();
  }

  // ------------------------------------------------------------------ 한국교통안전공단 실시간 연동 대상 연결

  Future<Map<String, Object?>> syncKotsa(String? sidoParam, int maxPages) async {
    final sidoCd = isBlank(sidoParam) ? app.cfg.kotsaDefaultSidoCd : sidoParam!;
    if (!app.kotsa.isConfigured) {
      return syncResult('KOTSA', 0, 0, 0, 0, 0, 0, '공공데이터 serviceKey 가 설정되지 않았습니다.');
    }
    var pages = 0, fetched = 0, linked = 0, skipped = 0, total = 0;
    String? error;
    try {
      for (var page = 1; page <= math.max(1, maxPages); page++) {
        final fp = await app.kotsa.fetchFacilities(sidoCd, page, 1000);
        pages++;
        total = math.max(total, fp.totalCount);
        if (fp.items.isEmpty) break;
        fetched += fp.items.length;
        final c = await db.tx((tx) => _linkKotsa(tx, fp.items));
        linked += c.$1;
        skipped += c.$2;
        if (total > 0 && page * 1000 >= total) break;
      }
    } catch (e) {
      error = e is ApiException ? e.message : '$e';
      app.warn('[동기화] 한국교통안전공단 실패: $error');
    }
    return syncResult('KOTSA', pages, fetched, 0, linked, skipped, total, error);
  }

  Future<(int, int)> _linkKotsa(Tx tx, List<Facility> items) async {
    var linked = 0, skipped = 0;
    for (final f in items) {
      final dLat = latDelta(40);
      final dLng = lngDelta(f.lat, 40);
      final near = await findLotsInBounds(tx, f.lat - dLat, f.lng - dLng, f.lat + dLat, f.lng + dLng, 20);
      Lot? best;
      var bestDist = double.infinity;
      for (final l in near) {
        final d = distanceMeters(f.lat, f.lng, l.lat, l.lng);
        if (d < bestDist) {
          bestDist = d;
          best = l;
        }
      }
      if (best == null) {
        skipped++;
        continue;
      }
      await tx.exec('UPDATE parking_lot SET kotsa_center_id = @c WHERE lot_id = @id', {'c': truncate(f.centerId, 40), 'id': best.lotId});
      linked++;
    }
    return (linked, skipped);
  }

  // ------------------------------------------------------------------ 장소 → 연관주차장 (반경 1.5km, 최대 50곳)

  /// 동시에 여러 번 부르면 하나만 실행
  Future<int> rebuildPlaceLinks() {
    final running = _rebuilding;
    if (running != null) return running;
    final f = _rebuildPlaceLinks().whenComplete(() => _rebuilding = null);
    _rebuilding = f;
    return f;
  }

  Future<int> _rebuildPlaceLinks() async {
    final places = await db.query('SELECT place_id, latitude, longitude FROM place ORDER BY place_id');
    var count = 0;
    for (final place in places) {
      count += await db.tx((tx) => _rebuildPlace(tx, place));
    }
    app.info('[동기화] 연관주차장(PLACE_LOT) $count건 생성');
    return count;
  }

  Future<int> _rebuildPlace(Tx tx, Row place) async {
    final placeId = place.i('place_id');
    await tx.exec('DELETE FROM place_lot WHERE place_id = @id', {'id': placeId});
    final lat = place.d('latitude'), lng = place.d('longitude');
    final dLat = latDelta(_placeLinkRadiusM.toDouble());
    final dLng = lngDelta(lat, _placeLinkRadiusM.toDouble());
    final lots = await findLotsInBounds(tx, lat - dLat, lng - dLng, lat + dLat, lng + dLng, 2000);
    final withDist = <(Lot, double)>[];
    for (final l in lots) {
      final d = distanceMeters(lat, lng, l.lat, l.lng);
      if (d <= _placeLinkRadiusM) withDist.add((l, d));
    }
    final sorted = stableSorted(withDist, (a, b) => a.$2.compareTo(b.$2));
    final picked = sorted.take(_placeLinkMax).toList();
    if (picked.isEmpty) return 0;
    // 정수만 들어가므로 SQL 에 바로 넣어도 안전
    final values = picked.map((e) => '($placeId, ${e.$1.lotId}, ${javaRound(e.$2)})').join(', ');
    await tx.exec('INSERT INTO place_lot (place_id, lot_id, distance_m) VALUES $values');
    return picked.length;
  }
}

/// 공공데이터 상태 화면 (data-check) 용 (예전 DataStatusService)
class DataStatusService {
  DataStatusService(this.app);

  static const _checkCacheMs = 60000;
  final App app;
  Map<String, Object?>? _cachedCheck;
  int _cachedAt = 0;

  Future<Map<String, Object?>> status(bool check) async {
    final sync = app.sync;
    final m = <String, Object?>{};
    m['keyConfigured'] = app.publicData.isConfigured;
    m['syncOnStartup'] = app.cfg.syncOnStartup;
    m['db'] = {
      'publicData': await app.db.count('SELECT count(*) FROM parking_lot WHERE source = @s', {'s': ParkingDataSyncService.sourcePublic}),
      'total': await app.db.count('SELECT count(*) FROM parking_lot'),
    };
    m['progress'] = sync.progress();
    final last = await sync.lastSync();
    final lastDone = await sync.lastCompletedSync();
    m['lastSync'] = last == null ? null : _logMap(last);
    m['lastCompletedSync'] = lastDone == null ? null : _logMap(lastDone);
    if (check) {
      final now = DateTime.now().millisecondsSinceEpoch;
      var c = _cachedCheck;
      if (c == null || now - _cachedAt > _checkCacheMs) {
        c = {
          'standard': (await app.publicData.check()).toJson(),
          'kotsa': (await app.kotsa.check(app.cfg.kotsaDefaultSidoCd)).toJson(),
          'checkedAt': DateTime.now().toUtc().toIso8601String(),
        };
        _cachedCheck = c;
        _cachedAt = now;
      }
      m['apiCheck'] = c;
    }
    return m;
  }

  Map<String, Object?> startSync(int maxPages) {
    if (app.sync.running) return {'started': false, 'message': '이미 동기화가 진행 중입니다.'};
    final pages = maxPages > 0 ? math.min(100, maxPages) : app.cfg.syncMaxPages;
    app.sync.syncStandardDataInBackground(pages);
    return {'started': true, 'message': '공공데이터를 백그라운드에서 받기 시작했습니다.'};
  }

  static Map<String, Object?> _logMap(Row l) => {
        'startedAt': fmtDateTimeN(l.t('started_at')),
        'finishedAt': fmtDateTimeN(l.t('finished_at')),
        'completed': l.b('completed'),
        'totalCount': l.i('total_count'),
        'fetched': l.i('fetched'),
        'inserted': l.i('inserted'),
        'updated': l.i('updated'),
        'skipped': l.i('skipped'),
        'failedPages': l.i('failed_pages'),
        'error': l.s('error_message'),
      };
}
