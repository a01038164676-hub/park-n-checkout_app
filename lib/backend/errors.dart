// ignore_for_file: constant_identifier_names
/// 오류 코드 - 예전 Spring 서버의 ErrorCode 와 같은 이름·상태코드·문구.
/// 앱은 응답의 data.code / data.ko / data.detail 을 보고 안내 문구를 띄웁니다.
enum ErrorCode {
  // ── 공통 ──
  INVALID_REQUEST(400, '입력값이 올바르지 않습니다.', 'Invalid request.'),
  NOT_FOUND_ENDPOINT(404, '요청한 주소를 찾을 수 없습니다.', 'Endpoint not found.'),
  METHOD_NOT_ALLOWED(405, '허용되지 않은 메서드입니다.', 'Method not allowed.'),
  DATA_INTEGRITY_VIOLATION(409, '이미 등록된 정보와 충돌합니다. 입력값을 확인하고 다시 시도해 주세요.', 'Data integrity violation.'),
  FAILURE_EXTERNAL_API(502, '외부 API 호출에 실패했습니다.', 'External API call failed.'),
  SERVER_ERROR(500, '앱 내부 오류가 발생했습니다.', 'Server error.'),
  // ── 인증·권한 (JWT) ──
  FAILURE_JWT_VERIFIED(401, '로그인이 필요합니다.', 'Authentication required.'),
  INVALID_JWT(401, '유효하지 않은 토큰입니다.', 'Invalid token.'),
  JWT_EXPIRED(401, '토큰이 만료되었습니다. 다시 로그인해 주세요.', 'Token expired.'),
  SESSION_EXPIRED(401, '로그인 세션이 만료되었습니다. 다시 로그인해 주세요.', 'Login session expired.'),
  PERMISSION_DENIED(403, '권한이 없습니다.', 'Permission denied.'),
  FORBIDDEN_ACCESS(403, '접근 권한이 없습니다.', 'Forbidden access.'),
  FAILURE_LOGIN(401, '아이디 또는 비밀번호가 틀리거나 등록되지 않았습니다.', 'Invalid user ID or password.'),
  INVALID_SMS_CODE(400, '인증번호가 올바르지 않거나 만료되었습니다.', 'Invalid or expired verification code.'),
  NOT_MATCHED_ACCOUNT(404, '정보가 일치하지 않습니다. 다시 작성해주세요', 'Account information does not match.'),
  VERIFY_REQUIRED(400, '이메일 인증이 완료되지 않았거나 인증 시간이 지났습니다. 처음부터 다시 진행해 주세요.', 'Email verification required.'),
  FAILURE_MAIL_SEND(502, '인증코드 메일을 보내지 못했습니다. 잠시 후 다시 시도해 주세요.', 'Failed to send verification mail.'),
  // ── 회원 ──
  NOT_FOUND_USER(404, '회원 정보를 찾을 수 없습니다.', 'User not found.'),
  DUPLICATED_USER_ID(409, '이미 사용 중인 아이디입니다.', 'User ID already exists.'),
  DUPLICATED_PHONE(409, '이미 가입된 전화번호입니다.', 'Phone number already exists.'),
  DUPLICATED_EMAIL(409, '이미 가입된 이메일입니다.', 'Email already exists.'),
  DUPLICATED_DATA(409, '중복되는 내용이 있습니다. 다시 작성해주세요', 'Duplicated data.'),
  PASSWORD_MISMATCH(400, '일치하지 않습니다. 다시 작성해주세요', 'Passwords do not match.'),
  INVALID_PASSWORD(400, '비밀번호는 영문과 숫자를 포함해 8~20자로 입력해 주세요.', 'Password must be 8-20 characters with letters and digits.'),
  PASSWORD_SAME_AS_OLD(400, '지금 쓰고 있는 비밀번호와 같습니다. 다른 비밀번호를 입력해 주세요.', 'New password is the same as the current one.'),
  FAILURE_CURRENT_PASSWORD(400, '현재 비밀번호가 올바르지 않습니다.', 'Current password is incorrect.'),
  // ── 주차장 ──
  NOT_FOUND_LOT(404, '주차장을 찾을 수 없습니다.', 'Parking lot not found.'),
  NOT_FOUND_LOCATION(404, '검색한 위치를 찾을 수 없습니다.', 'Location not found.'),
  // ── 예약 ──
  INVALID_RESERVATION_TIME(400, '예약 시간이 올바르지 않습니다.', 'Invalid reservation time.'),
  PARKING_FULL(409, '선택한 시간대의 예약 가능 자리가 모두 찼습니다.', 'No reservable space for the selected time.'),
  DUPLICATED_RESERVATION(409, '같은 차량으로 시간이 겹치는 예약이 이미 있습니다.', 'The same car already has an overlapping reservation.'),
  PARKING_FULL_REALTIME(409, '현재 실시간 잔여면이 없어 예약할 수 없습니다.', 'No space available right now.'),
  LOCK_TIMEOUT(409, '예약 요청이 몰려 처리하지 못했습니다. 잠시 후 다시 시도해 주세요.', 'Too many requests. Try again later.'),
  NOT_FOUND_RESERVATION(404, '예약 내역을 찾을 수 없습니다.', 'Reservation not found.'),
  RESERVATION_NOT_ACTIVE(400, '진행 중인 예약이 아닙니다.', 'Reservation is not active.'),
  CANCEL_NOT_ALLOWED(400, '이용 시작 시각이 지난 예약은 취소할 수 없습니다.', 'Reservation already started.'),
  ALREADY_CHECKED_OUT(409, '이미 출차 정산이 완료된 예약입니다.', 'Already checked out.'),
  // ── 결제 ──
  PAYMENT_METHOD_REQUIRED(400, '등록된 결제수단이 없습니다. 카드를 먼저 등록해 주세요.', 'Payment method required.'),
  NOT_FOUND_PAYMENT_METHOD(404, '결제수단을 찾을 수 없습니다.', 'Payment method not found.'),
  FAILURE_PAYMENT(402, '결제에 실패했습니다.', 'Payment failed.'),
  CUSTOMER_KEY_MISMATCH(400, '결제수단 등록 정보가 로그인 사용자와 일치하지 않습니다.', 'Customer key mismatch.');

  const ErrorCode(this.status, this.ko, this.en);

  final int status;
  final String ko;
  final String en;
}

/// 서비스 코드에서 던지는 예외. 라우터가 잡아서 {status:"ERROR", code, data:{code,ko,en,detail}} 로 응답합니다.
class ApiException implements Exception {
  ApiException(this.code, [this.detail]);

  final ErrorCode code;
  final String? detail;

  /// 예전 서버의 getMessage() 와 같은 값 (detail 이 있으면 detail, 없으면 한국어 문구)
  String get message => detail ?? code.ko;

  Map<String, Object?> toJson() => {
        'code': code.name,
        'ko': code.ko,
        'en': code.en,
        'detail': detail,
      };

  @override
  String toString() => 'ApiException(${code.name}${detail == null ? '' : ': $detail'})';
}
