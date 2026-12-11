/// 휴대폰 안 SQLite 테이블 (예전 PostgreSQL database/01_schema.sql 과 같은 칸 이름).
/// 칸을 바꾸면 [schemaVersion] 을 올리고 db.dart 의 onUpgrade 를 추가하세요.
/// (개발 중에는 앱을 지우고 다시 설치하거나, 에뮬레이터 설정 > 앱 > 저장공간 지우기 로 처음 상태가 됩니다)
const schemaVersion = 2;

/// 버전 2: 즐겨찾기 주차장 (PC 버전 favorite 테이블). 주차장이 지워져도 실패하지 않도록 외래키 없음
const favoriteStatements = <String>[
  '''
CREATE TABLE IF NOT EXISTS favorite (
    favorite_id INTEGER PRIMARY KEY AUTOINCREMENT,
    owner_key   TEXT    NOT NULL,
    user_id     TEXT,
    guest_id    INTEGER,
    lot_id      INTEGER NOT NULL,
    created_at  TEXT    NOT NULL,
    UNIQUE (owner_key, lot_id)
)''',
  'CREATE INDEX IF NOT EXISTS idx_favorite_owner ON favorite (owner_key, created_at)',
];

const schemaStatements = <String>[
  ...favoriteStatements,
  '''
CREATE TABLE common_code (
    code_id      INTEGER PRIMARY KEY AUTOINCREMENT,
    comm_typ_cd  TEXT    NOT NULL,
    code         TEXT    NOT NULL,
    code_name    TEXT    NOT NULL,
    sort_order   INTEGER NOT NULL,
    use_yn       TEXT    NOT NULL DEFAULT 'Y' CHECK (use_yn IN ('Y', 'N')),
    UNIQUE (comm_typ_cd, code)
)''',
  '''
CREATE TABLE users (
    user_id      TEXT PRIMARY KEY,
    password     TEXT NOT NULL,
    name         TEXT NOT NULL,
    birth_date   TEXT,
    phone        TEXT NOT NULL UNIQUE,
    email        TEXT NOT NULL UNIQUE,
    address      TEXT,
    car_type     TEXT,
    car_number   TEXT,
    customer_key TEXT,
    created_at   TEXT,
    updated_at   TEXT
)''',
  '''
CREATE TABLE guest (
    guest_id     INTEGER PRIMARY KEY AUTOINCREMENT,
    phone        TEXT    NOT NULL,
    car_number   TEXT,
    car_type     TEXT,
    is_verified  INTEGER NOT NULL,
    customer_key TEXT,
    created_at   TEXT,
    updated_at   TEXT
)''',
  '''
CREATE TABLE login_session (
    session_id   TEXT PRIMARY KEY,
    user_id      TEXT    REFERENCES users (user_id),
    guest_id     INTEGER REFERENCES guest (guest_id),
    login_type   TEXT    NOT NULL CHECK (login_type IN ('USER', 'GUEST')),
    expires_at   TEXT    NOT NULL,
    is_active    INTEGER NOT NULL,
    created_at   TEXT,
    updated_at   TEXT
)''',
  '''
CREATE TABLE parking_lot (
    lot_id            INTEGER PRIMARY KEY AUTOINCREMENT,
    name              TEXT    NOT NULL,
    address           TEXT,
    latitude          REAL    NOT NULL,
    longitude         REAL    NOT NULL,
    lot_category      TEXT,
    lot_type          TEXT,
    total_spaces      INTEGER NOT NULL,
    reservable_spaces INTEGER NOT NULL,
    base_hourly_fee   INTEGER NOT NULL,
    base_daily_fee    INTEGER NOT NULL,
    is_free           INTEGER NOT NULL,
    suv_allowed       INTEGER NOT NULL,
    oper_info         TEXT,
    phone             TEXT,
    source            TEXT    NOT NULL,
    external_id       TEXT,
    kotsa_center_id   TEXT,
    add_unit_minutes  INTEGER,
    add_unit_fee      INTEGER,
    created_at        TEXT,
    updated_at        TEXT
)''',
  'CREATE INDEX idx_lot_lat_lng ON parking_lot (latitude, longitude)',
  'CREATE INDEX idx_lot_external ON parking_lot (external_id)',
  'CREATE INDEX idx_lot_kotsa ON parking_lot (kotsa_center_id)',
  '''
CREATE TABLE data_sync_log (
    sync_id        INTEGER PRIMARY KEY AUTOINCREMENT,
    sync_type      TEXT    NOT NULL,
    started_at     TEXT    NOT NULL,
    finished_at    TEXT,
    total_count    INTEGER NOT NULL DEFAULT 0,
    pages          INTEGER NOT NULL DEFAULT 0,
    failed_pages   INTEGER NOT NULL DEFAULT 0,
    fetched        INTEGER NOT NULL DEFAULT 0,
    inserted       INTEGER NOT NULL DEFAULT 0,
    updated        INTEGER NOT NULL DEFAULT 0,
    skipped        INTEGER NOT NULL DEFAULT 0,
    completed      INTEGER NOT NULL DEFAULT 0,
    error_message  TEXT
)''',
  'CREATE INDEX idx_sync_type_started ON data_sync_log (sync_type, started_at)',
  '''
CREATE TABLE place (
    place_id     INTEGER PRIMARY KEY AUTOINCREMENT,
    name         TEXT NOT NULL,
    place_type   TEXT NOT NULL,
    address      TEXT,
    latitude     REAL NOT NULL,
    longitude    REAL NOT NULL
)''',
  '''
CREATE TABLE place_lot (
    place_id     INTEGER NOT NULL REFERENCES place (place_id),
    lot_id       INTEGER NOT NULL REFERENCES parking_lot (lot_id),
    distance_m   INTEGER NOT NULL,
    PRIMARY KEY (place_id, lot_id)
)''',
  '''
CREATE TABLE parking_fee (
    fee_id       INTEGER PRIMARY KEY AUTOINCREMENT,
    lot_id       INTEGER NOT NULL REFERENCES parking_lot (lot_id),
    apply_date   TEXT    NOT NULL,
    hourly_fee   INTEGER NOT NULL,
    daily_fee    INTEGER NOT NULL,
    UNIQUE (lot_id, apply_date)
)''',
  '''
CREATE TABLE reservation (
    reservation_id   INTEGER PRIMARY KEY AUTOINCREMENT,
    lot_id           INTEGER NOT NULL REFERENCES parking_lot (lot_id),
    user_id          TEXT    REFERENCES users (user_id),
    guest_id         INTEGER REFERENCES guest (guest_id),
    visit_date       TEXT    NOT NULL,
    start_hour       INTEGER NOT NULL CHECK (start_hour BETWEEN 0 AND 23),
    usage_hours      INTEGER NOT NULL CHECK (usage_hours BETWEEN 1 AND 24),
    car_number       TEXT    NOT NULL,
    car_type         TEXT    NOT NULL,
    pay_timing       TEXT    NOT NULL CHECK (pay_timing IN ('PREPAY', 'POSTPAY')),
    pay_method       TEXT    NOT NULL CHECK (pay_method IN ('CARD', 'ONSITE')),
    method_id        INTEGER,
    base_fee         INTEGER NOT NULL,
    discount_amount  INTEGER NOT NULL,
    discount_rate    REAL    NOT NULL,
    discount_detail  TEXT,
    total_fee        INTEGER NOT NULL,
    status           TEXT    NOT NULL
                     CHECK (status IN ('PENDING_PAYMENT', 'CONFIRMED', 'PAYMENT_FAILED', 'CHECKED_OUT', 'CANCELLED')),
    overtime_minutes INTEGER NOT NULL,
    overtime_fee     INTEGER NOT NULL,
    checkout_at      TEXT,
    cancelled_at     TEXT,
    hidden_at        TEXT,
    created_by       TEXT,
    created_at       TEXT,
    updated_by       TEXT,
    updated_at       TEXT
)''',
  'CREATE INDEX idx_resv_lot_date ON reservation (lot_id, visit_date)',
  'CREATE INDEX idx_resv_user ON reservation (user_id)',
  'CREATE INDEX idx_resv_guest ON reservation (guest_id)',
  '''
CREATE TABLE payment_method (
    method_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id      TEXT    REFERENCES users (user_id),
    guest_id     INTEGER REFERENCES guest (guest_id),
    customer_key TEXT    NOT NULL,
    billing_key  TEXT    NOT NULL,
    card_company TEXT,
    card_number  TEXT,
    is_active    INTEGER NOT NULL,
    created_by   TEXT,
    created_at   TEXT,
    updated_by   TEXT,
    updated_at   TEXT
)''',
  '''
CREATE TABLE payment (
    pay_id         INTEGER PRIMARY KEY AUTOINCREMENT,
    reservation_id INTEGER NOT NULL REFERENCES reservation (reservation_id),
    method_id      INTEGER REFERENCES payment_method (method_id),
    pay_type       TEXT    NOT NULL,
    pay_category   TEXT    NOT NULL,
    amount         INTEGER NOT NULL,
    status         TEXT    NOT NULL,
    error_reason   TEXT,
    order_id       TEXT,
    payment_key    TEXT,
    paid_at        TEXT,
    canceled_at    TEXT,
    created_by     TEXT,
    created_at     TEXT,
    updated_by     TEXT,
    updated_at     TEXT
)''',
  // 테스트 계정 2명 (비밀번호 test1234) - 예전 database/02_seed.sql 과 같음
  r"INSERT INTO users (user_id, password, name, birth_date, phone, email, car_type, car_number, created_at, updated_at) VALUES "
      r"('demo01', '$2a$10$bYrpVYjvhp6akqPj0gtJ6upl/ptG5Jw8k/xTF3CPFNi2fPHCxN59u', '김데모', '2001-03-15', '01011112222', "
      r"'demo01@pnc.test', 'COMPACT', '12가3456', datetime('now', 'localtime'), datetime('now', 'localtime')), "
      r"('demo02', '$2a$10$bYrpVYjvhp6akqPj0gtJ6upl/ptG5Jw8k/xTF3CPFNi2fPHCxN59u', '이데모', '1999-07-02', '01033334444', "
      r"'demo02@pnc.test', 'EV', '34나5678', datetime('now', 'localtime'), datetime('now', 'localtime'))",
];
