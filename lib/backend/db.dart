import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'errors.dart';
import 'schema.dart';
import 'util.dart';

typedef Row = Map<String, dynamic>;

/// SQL 실행 도우미 (휴대폰 안 SQLite).
///  - SQL 의 @이름 자리에 params 의 값이 들어갑니다 (SQL 문자열을 이어 붙이지 않음).
///  - true/false 는 1/0, 날짜는 'yyyy-MM-dd', 시각은 'yyyy-MM-dd HH:mm:ss.ffffff' 글자로 저장합니다.
abstract class Sqlx {
  DatabaseExecutor get executor;

  Future<List<Row>> query(String sql, [Map<String, Object?> params = const {}]) async {
    final s = bindNamed(sql, params);
    final rows = await executor.rawQuery(s.$1, s.$2);
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  Future<Row?> one(String sql, [Map<String, Object?> params = const {}]) async {
    final rows = await query(sql, params);
    return rows.isEmpty ? null : rows.first;
  }

  /// UPDATE / DELETE → 바뀐 줄 수
  Future<int> exec(String sql, [Map<String, Object?> params = const {}]) async {
    final s = bindNamed(sql, params);
    final head = s.$1.trimLeft().toUpperCase();
    if (head.startsWith('INSERT')) {
      await executor.rawInsert(s.$1, s.$2);
      return 1;
    }
    if (head.startsWith('DELETE')) return executor.rawDelete(s.$1, s.$2);
    return executor.rawUpdate(s.$1, s.$2);
  }

  /// INSERT → 새로 생긴 번호 (INTEGER PRIMARY KEY)
  Future<int> insert(String sql, [Map<String, Object?> params = const {}]) {
    final s = bindNamed(sql, params);
    return executor.rawInsert(s.$1, s.$2);
  }

  /// select count(*) 등 숫자 하나
  Future<int> count(String sql, [Map<String, Object?> params = const {}]) async {
    final rows = await query(sql, params);
    if (rows.isEmpty || rows.first.isEmpty) return 0;
    final v = rows.first.values.first;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

class Db extends Sqlx {
  Db._(this._db);

  final Database _db;

  @override
  DatabaseExecutor get executor => _db;

  static const _fileName = 'pnc.db';

  /// 휴대폰 안 DB 열기 (처음이면 테이블 만들기)
  static Future<Db> open() async {
    final dir = await getDatabasesPath();
    final db = await openDatabase(
      p.join(dir, _fileName),
      version: schemaVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        final batch = db.batch();
        for (final s in schemaStatements) {
          batch.execute(s);
        }
        await batch.commit(noResult: true);
      },
      // 이미 설치된 앱: 새 버전의 테이블만 추가 (기존 데이터 유지)
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          for (final s in favoriteStatements) {
            await db.execute(s);
          }
        }
      },
    );
    return Db._(db);
  }

  /// 트랜잭션: fn 안에서 예외가 나면 전부 되돌림.
  /// ※ fn 안에서는 반드시 받은 tx 로만 SQL 을 실행합니다 (db 를 쓰면 기다리다 멈춤).
  Future<T> tx<T>(Future<T> Function(Tx tx) fn) => _db.transaction((t) => fn(Tx(t)));

  /// 여러 줄을 한 번에 (공공데이터 저장 등) - 트랜잭션 안에서 한 번에 실행
  Future<void> batch(void Function(Batch b) fill) async {
    await _db.transaction((t) async {
      final b = t.batch();
      fill(b);
      await b.commit(noResult: true);
    });
  }
}

class Tx extends Sqlx {
  Tx(this._t);

  final Transaction _t;

  @override
  DatabaseExecutor get executor => _t;

  /// 여러 문장을 모아서 한 번에 (commit 은 호출한 쪽에서)
  Batch batch() => _t.batch();

  void addToBatch(Batch b, String sql, Map<String, Object?> params) {
    final s = bindNamed(sql, params);
    final head = s.$1.trimLeft().toUpperCase();
    if (head.startsWith('INSERT')) {
      b.rawInsert(s.$1, s.$2);
    } else if (head.startsWith('DELETE')) {
      b.rawDelete(s.$1, s.$2);
    } else {
      b.rawUpdate(s.$1, s.$2);
    }
  }
}

final _named = RegExp(r'@([A-Za-z_][A-Za-z0-9_]*)');

/// "@이름" → "?" 로 바꾸고 값 목록을 만듦 (bool 은 1/0)
(String, List<Object?>) bindNamed(String sql, Map<String, Object?> params) {
  final args = <Object?>[];
  final out = sql.replaceAllMapped(_named, (m) {
    final name = m[1]!;
    if (!params.containsKey(name)) throw ArgumentError('SQL 값이 없습니다: @$name');
    args.add(sqlValue(params[name]));
    return '?';
  });
  return (out, args);
}

Object? sqlValue(Object? v) {
  if (v is bool) return v ? 1 : 0;
  if (v is DateTime) return sqlTs(v);
  return v;
}

/// IN (...) 목록용 - 정수만 받으므로 SQL 에 바로 넣어도 안전
String idList(Iterable<int> ids) => ids.isEmpty ? 'NULL' : ids.map((e) => e.toInt().toString()).join(',');

/// LIKE 검색어 (%, _ 를 글자 그대로 찾도록). SQL 에는 ESCAPE '!' 를 함께 씁니다.
String likeContains(String s) => '%${s.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_')}%';

/// DB 오류 → 앱 오류
ApiException? mapDbError(Object e) {
  if (e is DatabaseException) {
    if (e.isUniqueConstraintError() || e.toString().contains('FOREIGN KEY') || e.isNotNullConstraintError()) {
      return ApiException(ErrorCode.DATA_INTEGRITY_VIOLATION);
    }
  }
  return null;
}

extension RowRead on Row {
  String? s(String k) {
    final v = this[k];
    return v?.toString();
  }

  int i(String k) {
    final v = this[k];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  int? iN(String k) {
    final v = this[k];
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  double d(String k) {
    final v = this[k];
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0;
  }

  bool b(String k) {
    final v = this[k];
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = v?.toString().toLowerCase();
    return s == 'true' || s == '1';
  }

  /// 시각 칸 → 로컬 시각
  DateTime? t(String k) => dbTime(this[k]);

  /// 날짜 칸 → 날짜
  DateTime? date(String k) {
    final v = dbTime(this[k]);
    return v == null ? null : dateOnly(v);
  }
}
