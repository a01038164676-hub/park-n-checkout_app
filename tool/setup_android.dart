// ignore_for_file: avoid_print
// PNC 안드로이드 다시 만들기 - android 폴더를 "내 PC 에 설치된 Flutter" 로 새로 만들고 PNC 설정을 넣습니다.
//
// android 폴더는 압축 파일에 이미 들어 있습니다 (Flutter 3.50.1 공식 템플릿 + PNC 설정).
// 내 PC 의 Flutter 버전이 달라 "Gradle 오류"가 날 때만 이 도구로 내 Flutter 에 맞게 다시 만듭니다.
//
// 실행: Android Studio 실행 목록의 "PNC 안드로이드 다시 만들기 (Gradle 오류 시)"
//       또는 pnc_flutter 폴더의 android_rebuild.bat 더블클릭
//       또는 터미널:  dart tool/setup_android.dart --force
//       (기존 android 폴더는 android_backup_날짜 폴더로 옮겨 둡니다)
//
// 넣는 설정:
//   - 앱 ID com.pnc.parkncheckout (네이버 지도 NCP 콘솔에 등록한 Android 패키지 이름)
//   - 인터넷 권한 (네이버 지도·토스·Gemini·공공데이터 호출), 외부 링크/전화 열기
//   - minSdk 24 (토스 카드 등록 창 webview_flutter)
//   - MainActivity.kt (카드사 앱 열기 채널 "pnc/intent"), 앱 아이콘
import 'dart:io';

const appId = 'com.pnc.parkncheckout';
const projectName = 'pnc_app';
const markerName = '.pnc_android_ready';

final sep = Platform.pathSeparator;

Future<void> main(List<String> args) async {
  final root = _projectRoot();
  final force = args.contains('--force');
  final android = Directory('${root.path}${sep}android');
  final marker = File('${android.path}$sep$markerName');

  if (android.existsSync() && marker.existsSync() && !force) {
    print('[PNC] android 폴더가 이미 있습니다. 새로 만들려면 "PNC 안드로이드 다시 만들기" 또는 dart tool/setup_android.dart --force');
    return;
  }

  if (force && android.existsSync()) {
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '').substring(0, 14);
    final backup = Directory('${root.path}${sep}android_backup_$stamp');
    print('[PNC] 기존 android 폴더를 ${backup.path} 로 옮깁니다.');
    android.renameSync(backup.path);
  }

  final widgetTest = File('${root.path}${sep}test${sep}widget_test.dart');
  final hadWidgetTest = widgetTest.existsSync();
  if (!android.existsSync()) {
    final flutter = _flutterCommand();
    print('[PNC] 내 PC 의 Flutter 로 android 폴더를 만듭니다: $flutter create --platforms=android ...');
    final r = await Process.run(
      flutter,
      ['create', '--platforms=android', '--org', 'com.pnc', '--project-name', projectName, '.'],
      workingDirectory: root.path,
      runInShell: true,
    );
    stdout.write(r.stdout);
    stderr.write(r.stderr);
    if (r.exitCode != 0 || !android.existsSync()) {
      print('');
      print('[PNC] flutter create 가 실패했습니다 (종료 코드 ${r.exitCode}).');
      print('      Android Studio 아래 Terminal 탭에서 아래 명령을 직접 실행해 보고, 나온 오류 문구를 알려 주세요.');
      print('      flutter create --platforms=android --org com.pnc --project-name $projectName .');
      exit(1);
    }
  }

  // flutter create 가 덧붙인 기본 예제 테스트(MyApp)는 이 앱과 맞지 않아 Dart Analysis 오류가 나므로 지움
  if (!hadWidgetTest && widgetTest.existsSync() && widgetTest.readAsStringSync().contains('MyApp')) {
    widgetTest.deleteSync();
  }

  _patchManifest(root);
  _patchGradle(root);
  _writeMainActivity(root);
  _copyIcons(root);
  marker.writeAsStringSync('PNC 설정 적용: ${DateTime.now()}\n이 파일을 지우면 다음 실행 때 설정을 다시 확인합니다.\n');
  print('[PNC] android 폴더 준비 완료 (앱 ID $appId).');
}

Directory _projectRoot() {
  // tool/setup_android.dart 의 위 폴더
  try {
    final script = File.fromUri(Platform.script);
    final dir = script.parent.parent;
    if (File('${dir.path}${sep}pubspec.yaml').existsSync()) return dir;
  } catch (_) {}
  return Directory.current;
}

/// 지금 이 스크립트를 돌리는 Dart 가 Flutter 안에 있으면 그 Flutter 를 사용 (PATH 설정이 없어도 동작)
String _flutterCommand() {
  final exe = Platform.isWindows ? 'flutter.bat' : 'flutter';
  final candidates = <String>[];
  final envRoot = Platform.environment['FLUTTER_ROOT'];
  if (envRoot != null && envRoot.isNotEmpty) candidates.add('$envRoot${sep}bin$sep$exe');
  // .../flutter/bin/cache/dart-sdk/bin/dart(.exe)
  final dart = File(Platform.resolvedExecutable);
  final flutterRoot = dart.parent.parent.parent.parent.parent;
  candidates.add('${flutterRoot.path}${sep}bin$sep$exe');
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  return exe; // PATH 에 있는 flutter
}

String _read(File f) => f.readAsStringSync();

void _write(File f, String s) {
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(s);
}

void _patchManifest(Directory root) {
  final f = File('${root.path}${sep}android${sep}app${sep}src${sep}main${sep}AndroidManifest.xml');
  if (!f.existsSync()) {
    print('[PNC] AndroidManifest.xml 이 없습니다: ${f.path}');
    return;
  }
  var s = _read(f);

  // 1) 인터넷 권한
  if (!s.contains('android.permission.INTERNET')) {
    s = s.replaceFirstMapped(RegExp(r'<manifest[^>]*>'),
        (m) => '${m[0]}\n    <!-- 네이버 지도·토스·Gemini·공공데이터 API 호출 -->\n    <uses-permission android:name="android.permission.INTERNET"/>');
  }

  // 2) <application> : 앱 이름
  s = s.replaceFirstMapped(RegExp(r'<application\b[^>]*>', dotAll: true), (m) {
    var tag = m[0]!;
    if (tag.contains('android:label=')) {
      tag = tag.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="Park N Checkout"');
    } else {
      tag = tag.replaceFirst('<application', '<application\n        android:label="Park N Checkout"');
    }
    return tag;
  });

  // 3) 외부 앱 열기 (url_launcher: https 링크, 전화)
  const extra = '''
        <!-- 카카오맵 길찾기 등 https 링크를 브라우저/지도 앱으로 열기 (url_launcher) -->
        <intent>
            <action android:name="android.intent.action.VIEW" />
            <data android:scheme="https" />
        </intent>
        <!-- 전화번호 누르면 전화 앱 -->
        <intent>
            <action android:name="android.intent.action.DIAL" />
            <data android:scheme="tel" />
        </intent>''';
  if (!s.contains('android.intent.action.DIAL')) {
    if (s.contains('</queries>')) {
      s = s.replaceFirst('</queries>', '$extra\n    </queries>');
    } else {
      s = s.replaceFirst('</manifest>', '    <queries>$extra\n    </queries>\n</manifest>');
    }
  }
  _write(f, s);
  print('[PNC] AndroidManifest.xml 설정 완료');
}

void _patchGradle(Directory root) {
  final dir = '${root.path}${sep}android${sep}app$sep';
  final kts = File('${dir}build.gradle.kts');
  final groovy = File('${dir}build.gradle');
  final f = kts.existsSync() ? kts : groovy;
  if (!f.existsSync()) {
    print('[PNC] app/build.gradle(.kts) 이 없습니다.');
    return;
  }
  final isKts = f.path.endsWith('.kts');
  var s = _read(f);

  // 앱 ID / namespace
  s = s.replaceAllMapped(RegExp(r'''(namespace\s*=?\s*)["'][^"']*["']'''), (m) => '${m[1]}"$appId"');
  s = s.replaceAllMapped(RegExp(r'''(applicationId\s*=?\s*)["'][^"']*["']'''), (m) => '${m[1]}"$appId"');

  // minSdk 24 이상 (네이버 지도 23, 토스 카드 등록 창 webview_flutter 24)
  if (!s.contains('maxOf(24') && !s.contains('Math.max(24')) {
    final expr = isKts ? 'maxOf(24, flutter.minSdkVersion)' : 'Math.max(24, flutter.minSdkVersion)';
    if (s.contains('flutter.minSdkVersion')) {
      s = s.replaceFirst('flutter.minSdkVersion', expr);
    } else {
      s = s.replaceFirstMapped(RegExp(r'(minSdk(?:Version)?\s*=?\s*)(\d+)'), (m) {
        final v = int.parse(m[2]!);
        return v < 24 ? '${m[1]}24' : m[0]!;
      });
    }
  }
  _write(f, s);
  print('[PNC] ${f.uri.pathSegments.last} 설정 완료 (applicationId $appId, minSdk 24 이상)');
}

void _writeMainActivity(Directory root) {
  final main = Directory('${root.path}${sep}android${sep}app${sep}src${sep}main');
  // flutter create 가 만든 기본 MainActivity 는 지우고 PNC 것으로
  for (final lang in ['kotlin', 'java']) {
    final d = Directory('${main.path}$sep$lang');
    if (!d.existsSync()) continue;
    for (final e in d.listSync(recursive: true)) {
      if (e is File && (e.path.endsWith('MainActivity.kt') || e.path.endsWith('MainActivity.java'))) e.deleteSync();
    }
  }
  final template = File('${root.path}${sep}tool${sep}android_template${sep}MainActivity.kt');
  final target = File('${main.path}${sep}kotlin${sep}com${sep}pnc${sep}parkncheckout${sep}MainActivity.kt');
  _write(target, _read(template));
  print('[PNC] MainActivity.kt 설정 완료');
}

void _copyIcons(Directory root) {
  final from = Directory('${root.path}${sep}tool${sep}android_template${sep}res');
  if (!from.existsSync()) return;
  final res = '${root.path}${sep}android${sep}app${sep}src${sep}main${sep}res';
  for (final e in from.listSync(recursive: true)) {
    if (e is! File) continue;
    final rel = e.path.substring(from.path.length + 1);
    final target = File('$res$sep$rel');
    target.parent.createSync(recursive: true);
    e.copySync(target.path);
  }
  print('[PNC] 앱 아이콘 복사 완료');
}
