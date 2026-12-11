# PNC — Park N Checkout (Flutter 앱)

> 문장으로 주차장을 찾고, 예약하고, 나갈 때 자동으로 정산되는 주차 예약 앱

| 항목 | 내용 |
|---|---|
| 플랫폼 | Android (Flutter) |
| 패키지 이름 | `com.pnc.parkncheckout` |
| 앱 버전 | 1.0.0+1 |
| 팀 | 조우현(팀장) · 김상윤(팀원) |

---

## 1. 앱 소개

PNC는 PC 웹(Spring Boot) 버전을 **Flutter 모바일 앱**으로 옮긴 주차 예약 서비스입니다.

- **백엔드도 앱 안에 있습니다.** 예전 서버 코드를 `lib/backend`로 옮겨서 PC 서버, PostgreSQL, Docker 없이 앱 하나만 실행하면 모든 기능이 동작합니다.
- 회원, 예약, 결제, 주차장 데이터는 휴대폰(에뮬레이터) 안의 **SQLite 파일 `pnc.db`**에 저장됩니다.
- 외부 API(네이버, 토스페이먼츠, Gemini, 공공데이터)는 휴대폰이 직접 호출합니다.
- 화면은 앱 안 백엔드로 요청을 보내고, 백엔드는 예전 서버와 같은 주소와 같은 응답 모양(`{status, code, data}`)으로 답합니다.

```
화면 (lib/screens, lib/ui)
   │  lib/core/api.dart  ← 예전에는 HTTP, 지금은 앱 안으로 바로 전달
   ▼
앱 안 백엔드 (lib/backend)
   ├─ routes.dart     주소 목록 (/auth, /parking, /reservation, /payment, /favorite …)
   ├─ services/       로그인·회원 / 주차장·AI 검색 / 예약 / 결제 / 즐겨찾기 / 공공데이터 동기화
   ├─ domain.dart     요금·할인·초과 요금 계산
   ├─ clients.dart    외부 API 호출
   └─ db.dart         SQLite (pnc.db)
```

---

## 2. 핵심 기능

### 2-1. AI 맞춤 검색 (3단계)
"용산역 근처 저렴한 곳", "강남역 가까운 24시간 주차장"처럼 **문장으로 검색**합니다.

1. **조건 필터**: 문장에서 뽑은 조건으로 거릅니다. 공영/민영, 무료/유료, 요금 상한, 차종, 24시간, 노상/노외/부설, 예약 가능, 주차장 이름을 씁니다.
2. **반경 1km**: 말한 위치(역, 건물, 주소) 기준 1km 안의 주차장만 남깁니다.
3. **의도 정렬**: 결과 목록 오른쪽 위 메뉴에서 정렬을 고릅니다.
   - AI 추천순(기본): 1순위는 문장 속 의도, 2순위는 거리입니다.
   - 그 밖에 거리순, 저렴한순, 높은가격순이 있습니다.

| 문장에 들어간 말 | AI 추천순의 1순위 |
|---|---|
| 저렴한 / 싼 / 가성비 | 저렴한순 |
| 비싼 / 가격이 높은 / 고가 | 높은가격순 |
| 가까운 / 걸어서 / 도보 | 거리순 |
| 자리 많은 / 여유 / 빈자리 | 예약 가능 자리 많은 순 |
| (없음) | 요금과 거리를 함께 고려 |

- "비싼 곳 말고"처럼 부정한 말은 저렴한순으로 처리합니다.
- "…순"이라고 직접 말한 정렬이 가장 먼저 적용됩니다.
- 위치는 다음 순서로 찾습니다: 장소 목록 → 네이버 지역 검색 → 네이버 Geocoding → 주차장 이름·주소.
- Gemini를 쓸 수 없을 때는 앱 안의 규칙 기반 분석으로 자동 전환됩니다.

### 2-2. 지도 기반 주차장 탐색
- 네이버 지도에 전국 주차장(공공데이터 약 1.9만 곳)을 핀으로 표시합니다.
- [이 지역 검색]으로 지금 보이는 지역을 다시 검색합니다.
- 주차장 상세 시트는 손잡이를 끌어 높이를 바꿀 수 있습니다.
- 서울 주차장은 한국교통안전공단 데이터로 실시간 잔여면을 보여 줍니다.

### 2-3. 예약과 카드 등록
- 순서: 주차장·시간 선택 → 요금·할인 확인 → 결제 카드 등록 → 예약 확정
- 같은 시간대 예약 겹침과 남은 자리 수를 확인합니다.
- 결제는 토스페이먼츠 빌링(카드 등록 → 자동 결제)입니다. 취소하면 환불됩니다.

### 2-4. 할인 자동 적용
| 할인 | 공영 | 민영 |
|---|---|---|
| 경차 | 50% | 20% |
| 친환경차 | 50% | 10% |
| 주말 | 10% | 10% |
| 장시간 (4시간 이상 / 8시간 이상) | 5% / 10% | 5% / 10% |

- 같은 종류 안에서는 가장 큰 할인 하나만 적용합니다. 종류끼리는 곱해서 중복 적용합니다.
- 총 할인율은 **최대 70%**이고, 10원 단위는 버립니다.

### 2-5. 출차 자동 정산
- 예약 종료 후 **10분까지는 유예**합니다. 넘으면 주차장별 추가 단위 요금으로 초과 요금을 계산합니다.
- 출차 순간 최종 금액을 확정하고 등록한 카드로 자동 결제합니다.

### 2-6. 회원·비회원, 즐겨찾기, 사용 편의
- **회원·비회원**: 회원 가입, 비회원 로그인, 아이디·비밀번호 찾기를 지원합니다. 지금은 인증번호를 화면에 표시하는 dev-mode입니다.
- **즐겨찾기**: 한 사람당 100곳까지 저장합니다. 검색창 오른쪽 별 버튼으로 목록을 엽니다.
- **입력 편의**:
  - 차량번호를 3칸으로 나눠 입력합니다 (`12` / `가` / `3456`).
  - 전화번호에 하이픈이 자동으로 들어갑니다 (`010-1234-5678`).
  - 이메일은 아이디 @ 도메인 형식이고, 도메인을 목록에서 고를 수 있습니다.
- **나의 예약 / 과거 예약 조회**와 **설정**(차량·연락처 수정, 지도 연결 진단, 공공데이터 연결 확인) 화면이 있습니다.

---

## 3. 필요한 환경

| 구분 | 버전 / 내용 |
|---|---|
| Flutter SDK | **stable 3.50.x** (Dart SDK `>=3.5.0 <4.0.0`) |
| IDE | Android Studio + **Flutter 플러그인** (Dart 플러그인 함께 설치) |
| JDK | Java 17 이상. Android Studio 기본 JDK(jbr-21) 사용 |
| Android 빌드 | Gradle 9.5.0 · Android Gradle Plugin 9.3.1 · Kotlin 2.4.20 (`android/` 폴더에 포함) |
| Android 버전 | minSdk 24 (Android 7.0) 이상 |
| 가상 디바이스 | 예: Pixel 8, 시스템 이미지 **API 35 이상** (Google APIs/Play 포함 이미지) |
| 인터넷 | 필요 (지도, 검색, 결제, 공공데이터) |

> 내 PC의 Flutter가 3.50이 아니어서 Gradle/AGP 버전 오류가 나면 `android_rebuild.bat`를 실행하세요. 같은 작업을 하는 `dart tool/setup_android.dart --force`도 있습니다. 둘 다 `android/` 폴더를 내 Flutter 버전에 맞게 다시 만듭니다.

### 사용하는 AI 모델

| 용도 | 모델 | 설정 위치 |
|---|---|---|
| AI 문장 검색 (조건·정렬 분석) | `gemini-3.5-flash` (기본) | `application.yml` → `pnc.gemini.model` |
| 기본 모델 실패 시 예비 | `gemini-3.6-flash` | `pnc.gemini.fallback-model` |
| 응답 대기 한도 | 15초 | `pnc.gemini.timeout-ms` |

Gemini 키가 없거나 호출이 실패해도 앱은 멈추지 않습니다. 앱 안의 규칙 기반 분석으로 같은 3단계 검색을 합니다.

### 주요 패키지 (`pubspec.yaml`)

| 패키지 | 용도 |
|---|---|
| `flutter_naver_map` | 메인 지도 |
| `sqflite`, `path` | 앱 안 DB (`pnc.db`) |
| `http` | 외부 API 호출 |
| `webview_flutter` | 토스페이먼츠 카드 등록 창 |
| `shared_preferences` | 로그인 토큰, 최근 검색어 |
| `yaml` | 설정 파일 읽기 |
| `crypto` | 로그인 토큰(JWT) 서명 |
| `url_launcher` | 길찾기 등 외부 링크 |
| `flutter_localizations` | 날짜·시간 선택 창 한국어 표시 |

---

## 4. 환경 설정 (API 키)

설정 파일은 두 개이고, 둘 다 `pnc_flutter/assets/config/`에 있습니다.

| 파일 | 내용 | Git |
|---|---|---|
| `application.yml` | 일반 설정 (모델 이름, 유예 시간, 할인 한도, API 주소 등) | 올림 |
| `pnc-secret.yml` | **API 키** | **올리지 않음** (`.gitignore` 등록) |

처음 받았다면 `pnc-secret.example.yml`을 `pnc-secret.yml`로 복사한 뒤 아래 키를 채웁니다. 키는 팀 내부에서 따로 전달합니다.

| 키 (`pnc-secret.yml`) | 발급처 | 쓰는 곳 |
|---|---|---|
| `pnc.jwt.secret` | 직접 정한 32자 이상 임의 문자열 | 로그인 토큰 서명 |
| `pnc.naver.client-id` / `client-secret` | NCP 콘솔 > Maps Application | 네이버 지도, Geocoding(주소 → 좌표) |
| `pnc.naver-search.client-id` / `client-secret` | NAVER API HUB (지역 검색) | 장소 이름 → 좌표 (서울시청, 경복궁 …) |
| `pnc.toss.client-key` / `secret-key` / `security-key` | 토스페이먼츠 개발자센터 (API 개별 연동 키, **테스트 키**) | 카드 등록·자동 결제·환불 |
| `pnc.toss.widget-client-key` / `widget-secret-key` | 토스페이먼츠 (결제위젯 키) | 향후 일반결제 확장용 |
| `pnc.gemini.api-key` | Google AI Studio | AI 문장 검색 |
| `pnc.public-data.service-key` | 공공데이터포털 일반 인증키 | 전국주차장정보표준데이터, 한국교통안전공단 실시간 주차정보 |
| `pnc.google.maps-key` | Google Cloud (선택) | `pnc.map.provider: google`로 바꿀 때만 |

> `pnc-secret.example.yml`에는 `naver-search` 항목이 아직 없습니다. 아래 형식으로 직접 추가하세요.
> ```yaml
> pnc:
>   naver-search:
>     client-id: ""
>     client-secret: ""
> ```

### 네이버 지도 앱 등록 (필수)
네이버 지도는 Android **패키지 이름**으로 인증합니다. 등록하지 않으면 지도 자리에 "네이버 지도 인증 실패(401)"가 뜹니다.

1. NCP 콘솔 > Maps > Application > 변경으로 들어갑니다.
2. **Dynamic Map**을 체크합니다.
3. **Android 앱 패키지 이름** `com.pnc.parkncheckout`를 추가합니다.

등록 후 몇 분 뒤 앱의 **설정 > 지도 연결 진단**에서 확인하세요.

### 자주 바꾸는 설정 (`application.yml`)

| 설정 | 기본값 | 설명 |
|---|---|---|
| `pnc.gemini.model` / `fallback-model` | `gemini-3.5-flash` / `gemini-3.6-flash` | AI 검색 모델 |
| `pnc.reservation.grace-minutes` | 10 | 출차 유예 시간(분) |
| `pnc.reservation.reservable-ratio` | 0.2 | 주차장 총면수 중 앱으로 예약 가능한 비율 |
| `pnc.discount.max-rate` | 70 | 복합 할인 최대 한도(%) |
| `pnc.public-data.resync-days` | 30 | 공공데이터 자동 재수신 주기(일) |
| `pnc.ui.show-ai-note` | false | AI 검색 분석 과정 표시 (개발용) |
| `pnc.sms.dev-mode`, `pnc.mail.dev-mode` | true | 인증번호를 문자·메일 대신 화면에 표시 |
| `pnc.map.provider` | naver | 지도 제공자 (`naver` / `google`) |

`assets/config/*.yml`을 바꾸면 Hot Reload로는 반영되지 않습니다. 앱을 **멈추고(■) 다시 실행(▶)**하세요.

---

## 5. 실행 방법

### 처음 한 번 준비
1. **Android Studio**에서 Settings > Plugins로 가서 **Flutter**를 설치한 뒤 재시작합니다.
2. **Flutter SDK (stable)**를 설치합니다. Settings > Languages & Frameworks > Flutter > SDK path에 경로를 지정합니다.
3. 오른쪽 **Device Manager**에서 **+**를 눌러 가상 디바이스를 만듭니다 (Pixel 8, API 35 이상).
4. 위 **4장의 API 키**와 **네이버 지도 앱 등록**을 확인합니다.

### 실행
1. **File > Open**에서 `park-n-checkout/pnc_flutter` 폴더를 엽니다.
   - 바깥 `park-n-checkout` 폴더가 아니라, `pubspec.yaml`이 바로 보이는 폴더여야 합니다.
2. 위에 뜨는 **Pub get**을 누릅니다. 터미널에서는 `flutter pub get`입니다.
   - 이걸 건너뛰면 "Undefined name / Target of URI doesn't exist" 오류가 수십 개 생깁니다.
3. 기기 목록에서 가상 디바이스를 고르고, 실행 목록 **PNC 앱**(또는 `lib/main.dart`)을 **▶ 실행**합니다.
   - 첫 빌드는 Gradle을 받느라 5~10분 걸릴 수 있습니다.
4. 테스트 계정 `demo01` / `test1234`로 로그인합니다. 비회원 로그인도 됩니다.

터미널에서 실행하려면:
```bash
cd pnc_flutter
flutter pub get
flutter run
```

### 첫 실행 시 데이터 받기
- 앱이 공공데이터에서 전국 주차장 약 1.9만 곳을 받아 휴대폰에 저장합니다. 1~3분 걸리며 뒤에서 진행됩니다.
- 그동안 지도가 비어 있으면 잠시 뒤 **[이 지역 검색]**을 누르세요.
- 진행 상황은 **설정 > 공공데이터 연결 확인**에서 봅니다.
- 다음 실행부터는 저장된 데이터를 바로 쓰고, 30일마다 자동으로 새로 받습니다.

### API 키 연결 확인
- 실행 목록 **PNC API 키 확인**을 ▶합니다. `check_keys.bat`를 더블클릭하거나 `dart tool/check_keys.dart`를 실행해도 됩니다.
- 네이버 Geocoding, 네이버 지역 검색, 토스 시크릿 키, Gemini(기본/예비 모델), 공공데이터, 한국교통안전공단 키가 동작하는지 PC에서 확인합니다.
- 결제처럼 비용이 드는 요청은 보내지 않습니다.

### 테스트
```bash
cd pnc_flutter
flutter test
```
`test/backend_logic_test.dart`가 확인하는 항목:
- AI 검색 분석·정렬
- 요금·할인·초과 요금 계산
- 위치 해석
- 차량번호·전화번호·이메일 입력 규칙

---

## 6. 폴더 구조

```
park-n-checkout/
└─ pnc_flutter/                ★ Android Studio로 이 폴더를 엽니다
   ├─ lib/
   │  ├─ main.dart
   │  ├─ screens/              화면 (첫 화면, 로그인, 메인 지도, 예약, 나의 예약, 설정 …)
   │  ├─ ui/                   공통 위젯 (차량번호 3칸, 전화번호·이메일 입력 …)
   │  ├─ map/                  네이버 지도 연동, 주차장 핀
   │  ├─ core/                 화면 → 앱 안 백엔드 요청, 세션, 포맷
   │  └─ backend/              앱 안 백엔드 (routes, services, domain, clients, db, schema)
   ├─ assets/config/           application.yml · pnc-secret.yml(키, Git 제외) · pnc-secret.example.yml
   ├─ test/                    계산 규칙·입력 규칙 테스트
   ├─ android/                 Android 설정 (패키지 com.pnc.parkncheckout)
   ├─ tool/                    check_keys.dart (키 확인) · setup_android.dart (android 폴더 다시 만들기)
   ├─ check_keys.bat · android_rebuild.bat
   └─ .run/                    Android Studio 실행 목록 (PNC 앱 / API 키 확인 / 안드로이드 다시 만들기)
```

---

## 7. 문제 해결

| 증상 | 해결 |
|---|---|
| 실행 목록에 PNC 항목이 없음 / "No JDK for module" | 바깥 `park-n-checkout`을 열었음 → `pnc_flutter`를 다시 Open |
| Undefined name 등 빨간 오류가 많음 | **Pub get**을 실행하지 않음 → Pub get |
| "네이버 지도 인증 실패 (401)" | NCP 콘솔에 패키지 이름 `com.pnc.parkncheckout` 등록 → 몇 분 뒤 설정 > 지도 연결 진단 |
| 지도가 회색 | 가상 디바이스 > Edit > Graphics = **Hardware** |
| Gradle / AGP / Kotlin 버전 오류 | `android_rebuild.bat` 실행 (내 Flutter 버전으로 android 폴더 재생성) |
| `Unsupported class file major version` | Settings > Build Tools > Gradle > Gradle JDK = **jbr-21** |
| "인터넷에 연결하지 못했습니다" | 에뮬레이터 Chrome으로 아무 사이트나 열리는지 확인 (PC 인터넷, VPN, 보안 프로그램) |
| AI 검색이 규칙 기반으로만 동작 | Gemini 키 확인 (`PNC API 키 확인`). 키가 거부돼도 검색 자체는 동작 |
| 데이터를 처음 상태로 | 앱 정보 > 저장공간 > **데이터 삭제** |

---

## 8. 주의 사항

- **API 키가 앱 안에 들어 있습니다.** 토스 시크릿 키는 원래 서버에만 두는 키입니다. **테스트 키로 시연할 때만** 쓰고, APK나 `pnc-secret.yml`을 공개하거나 GitHub에 올리지 마세요.
- 데이터는 **휴대폰마다 따로** 저장됩니다. 다른 기기의 예약은 보이지 않습니다. 시연·개발용 구조입니다.
- 인증번호(비회원 로그인, 아이디·비밀번호 찾기)는 문자·메일 대신 화면에 표시됩니다 (`dev-mode: true`).
