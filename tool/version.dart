import 'dart:convert';
import 'dart:io';

/// CLI pengelolaan versi aplikasi PrekDuaDara.
///
/// Sumber kebenaran tunggal berada pada `version.json`, lalu disinkronkan ke
/// `pubspec.yaml` dan `lib/config/app_version.dart`.
Future<void> main(List<String> args) async {
  final projectRoot = _resolveProjectRoot();
  final command = args.isEmpty ? 'status' : args.first;

  try {
    switch (command) {
      case 'status':
        _printStatus(projectRoot);
        break;
      case 'sync':
        final current = _readVersionJson(projectRoot);
        _syncTargets(projectRoot, current);
        stdout.writeln(
          'Sinkronisasi selesai: ${current.version}+${current.buildNumber}',
        );
        break;
      case 'patch':
      case 'minor':
      case 'major':
      case 'build':
        final updated = _bumpVersion(projectRoot, command);
        _syncTargets(projectRoot, updated);
        stdout.writeln(
          'Versi berhasil dinaikkan ($command): '
          '${updated.version}+${updated.buildNumber}',
        );
        break;
      case 'bump':
        if (args.length < 2) {
          _fail('Gunakan: dart run tool/version.dart bump <major|minor|patch|build>');
        }
        final part = args[1];
        final updated = _bumpVersion(projectRoot, part);
        _syncTargets(projectRoot, updated);
        stdout.writeln(
          'Versi berhasil dinaikkan ($part): '
          '${updated.version}+${updated.buildNumber}',
        );
        break;
      case 'set':
        if (args.length < 2) {
          _fail(
            'Gunakan: dart run tool/version.dart set <X.Y.Z[+N]> [--build-number <N>]',
          );
        }
        final updated = _setVersion(projectRoot, args.sublist(1));
        _syncTargets(projectRoot, updated);
        stdout.writeln(
          'Versi berhasil diatur ke: ${updated.version}+${updated.buildNumber}',
        );
        break;
      case 'check':
        await _runCheck(projectRoot, args.sublist(1));
        break;
      case '-h':
      case '--help':
      case 'help':
        _printUsage();
        break;
      default:
        _printUsage();
        _fail('Perintah tidak dikenal: $command');
    }
  } on _CliException catch (e) {
    stderr.writeln('ERROR: ${e.message}');
    exitCode = 1;
  }
}

class _VersionInfo {
  final String version;
  final int buildNumber;

  const _VersionInfo({
    required this.version,
    required this.buildNumber,
  });

  String get full => '$version+$buildNumber';
}

class _CliException implements Exception {
  final String message;
  const _CliException(this.message);
}

Never _fail(String message) => throw _CliException(message);

Directory _resolveProjectRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    final pubspec = File('${dir.path}${Platform.pathSeparator}pubspec.yaml');
    final versionJson = File(
      '${dir.path}${Platform.pathSeparator}version.json',
    );
    if (pubspec.existsSync() && versionJson.existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }

  final nested = Directory(
    '${Directory.current.path}${Platform.pathSeparator}prekduadara',
  );
  if (nested.existsSync() &&
      File('${nested.path}${Platform.pathSeparator}pubspec.yaml').existsSync()) {
    return nested.absolute;
  }

  _fail(
    'Tidak dapat menemukan root project Flutter (pubspec.yaml & version.json). '
    'Jalankan perintah dari direktori prekduadara/.',
  );
}

File _fileIn(Directory root, String relativePath) {
  final normalized = relativePath.replaceAll('/', Platform.pathSeparator);
  return File('${root.path}${Platform.pathSeparator}$normalized');
}

_VersionInfo _parseVersionJsonContent(String raw, String sourceLabel) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic>) {
    _fail('$sourceLabel harus berupa objek JSON.');
  }

  final rawVersion = decoded['version']?.toString().trim() ?? '';
  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(rawVersion)) {
    _fail(
      'Field "version" di $sourceLabel tidak valid ("$rawVersion"). '
      'Gunakan format semver X.Y.Z.',
    );
  }

  final rawBuild = decoded['build_number'];
  final buildNumber = rawBuild is int
      ? rawBuild
      : int.tryParse(rawBuild?.toString() ?? '');
  if (buildNumber == null || buildNumber < 1) {
    _fail(
      'Field "build_number" di $sourceLabel harus bilangan bulat >= 1.',
    );
  }

  return _VersionInfo(version: rawVersion, buildNumber: buildNumber);
}

_VersionInfo _readVersionJson(Directory root) {
  final file = _fileIn(root, 'version.json');
  if (!file.existsSync()) {
    _fail('File version.json tidak ditemukan di ${root.path}.');
  }
  return _parseVersionJsonContent(file.readAsStringSync(), 'version.json');
}

void _writeVersionJson(Directory root, _VersionInfo info) {
  final file = _fileIn(root, 'version.json');
  const encoder = JsonEncoder.withIndent('  ');
  final content = '${encoder.convert({
        'version': info.version,
        'build_number': info.buildNumber,
      })}\n';
  file.writeAsStringSync(content);
}

_VersionInfo _bumpVersion(Directory root, String part) {
  final current = _readVersionJson(root);
  final segments = current.version.split('.').map(int.parse).toList();
  var major = segments[0];
  var minor = segments[1];
  var patch = segments[2];
  final nextBuild = current.buildNumber + 1;

  switch (part) {
    case 'major':
      major += 1;
      minor = 0;
      patch = 0;
      break;
    case 'minor':
      minor += 1;
      patch = 0;
      break;
    case 'patch':
      patch += 1;
      break;
    case 'build':
      break;
    default:
      _fail('Mode bump tidak valid "$part". Pilih: major, minor, patch, atau build.');
  }

  final updated = _VersionInfo(
    version: '$major.$minor.$patch',
    buildNumber: nextBuild,
  );
  _writeVersionJson(root, updated);
  return updated;
}

_VersionInfo _setVersion(Directory root, List<String> args) {
  final current = _readVersionJson(root);
  final rawInput = args.first.trim();
  int? explicitBuild;

  for (var i = 1; i < args.length; i++) {
    if (args[i] == '--build-number' && i + 1 < args.length) {
      explicitBuild = int.tryParse(args[i + 1]);
      if (explicitBuild == null || explicitBuild < 1) {
        _fail('--build-number harus bilangan bulat >= 1.');
      }
      i++;
    } else {
      _fail('Argumen tidak dikenal pada set: ${args[i]}');
    }
  }

  var versionPart = rawInput;
  if (rawInput.contains('+')) {
    final parts = rawInput.split('+');
    if (parts.length != 2) {
      _fail('Format versi tidak valid: $rawInput');
    }
    versionPart = parts[0];
    final parsedBuild = int.tryParse(parts[1]);
    if (parsedBuild == null || parsedBuild < 1) {
      _fail('Build number pada "$rawInput" harus bilangan bulat >= 1.');
    }
    explicitBuild ??= parsedBuild;
  }

  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(versionPart)) {
    _fail('Format versi "$versionPart" tidak valid. Gunakan X.Y.Z.');
  }

  final nextBuild = explicitBuild ?? (current.buildNumber + 1);
  final updated = _VersionInfo(version: versionPart, buildNumber: nextBuild);
  _writeVersionJson(root, updated);
  return updated;
}

String? _readPubspecVersion(Directory root) {
  final file = _fileIn(root, 'pubspec.yaml');
  if (!file.existsSync()) return null;
  final match = RegExp(
    r'^version:\s*([^\s#]+)',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  return match?.group(1)?.trim();
}

_VersionInfo? _readAppVersionDart(Directory root) {
  final file = _fileIn(root, 'lib/config/app_version.dart');
  if (!file.existsSync()) return null;
  final content = file.readAsStringSync();
  final verMatch = RegExp(
    r"_defaultVersion\s*=\s*'([^']+)'",
  ).firstMatch(content);
  final buildMatch = RegExp(
    r'_defaultBuildNumber\s*=\s*(\d+)',
  ).firstMatch(content);
  if (verMatch == null || buildMatch == null) return null;
  final build = int.tryParse(buildMatch.group(1)!);
  if (build == null) return null;
  return _VersionInfo(version: verMatch.group(1)!, buildNumber: build);
}

void _syncTargets(Directory root, _VersionInfo info) {
  // 1. Update pubspec.yaml
  final pubspecFile = _fileIn(root, 'pubspec.yaml');
  if (!pubspecFile.existsSync()) {
    _fail('pubspec.yaml tidak ditemukan.');
  }
  final pubspecContent = pubspecFile.readAsStringSync();
  final versionLinePattern = RegExp(r'^version:\s*.*$', multiLine: true);
  if (!versionLinePattern.hasMatch(pubspecContent)) {
    _fail('Baris "version:" tidak ditemukan di pubspec.yaml.');
  }
  final updatedPubspec = pubspecContent.replaceFirst(
    versionLinePattern,
    'version: ${info.full}',
  );
  pubspecFile.writeAsStringSync(updatedPubspec);

  // 2. Generate lib/config/app_version.dart
  final dartFile = _fileIn(root, 'lib/config/app_version.dart');
  dartFile.parent.createSync(recursive: true);
  final lineEnding = pubspecContent.contains('\r\n') ? '\r\n' : '\n';
  final dartContent = [
    '// GENERATED FILE - DO NOT EDIT BY HAND.',
    '// Jalankan `dart run tool/version.dart` untuk memperbarui versi aplikasi.',
    '',
    '/// Menyimpan informasi versi resmi aplikasi PrekDuaDara.',
    'class AppVersion {',
    '  AppVersion._();',
    '',
    "  static const String _defaultVersion = '${info.version}';",
    '  static const int _defaultBuildNumber = ${info.buildNumber};',
    '',
    "  static const String _envVersion = String.fromEnvironment('APP_VERSION');",
    '  static const int _envBuildNumber = int.fromEnvironment(',
    "    'APP_BUILD_NUMBER',",
    '    defaultValue: _defaultBuildNumber,',
    '  );',
    '',
    '  /// Versi semantik aktif (contoh: `1.0.0`).',
    '  static String get version =>',
    '      _envVersion.isNotEmpty ? _envVersion : _defaultVersion;',
    '',
    '  /// Nomor build aktif (contoh: `1`).',
    '  static int get buildNumber => _envBuildNumber;',
    '',
    '  /// Format lengkap versi dan nomor build (contoh: `1.0.0+1`).',
    "  static String get full => '\$version+\$buildNumber';",
    '',
    '  /// Format label untuk UI (contoh: `v1.0.0 (Build 1)`).',
    "  static String get display => 'v\$version (Build \$buildNumber)';",
    '}',
    '',
  ].join(lineEnding);
  dartFile.writeAsStringSync(dartContent);
}

void _printStatus(Directory root) {
  final current = _readVersionJson(root);
  final pubspecVer = _readPubspecVersion(root);
  final dartVer = _readAppVersionDart(root);

  stdout.writeln('version.json             : ${current.full}');
  stdout.writeln('pubspec.yaml             : ${pubspecVer ?? '(tidak ada)'}');
  stdout.writeln(
    'lib/config/app_version   : ${dartVer?.full ?? '(tidak ada)'}',
  );

  final inSync = pubspecVer == current.full && dartVer?.full == current.full;
  stdout.writeln(
    inSync
        ? 'Status                   : SINKRON'
        : 'Status                   : TIDAK SINKRON (jalankan: dart run tool/version.dart sync)',
  );
}

Future<void> _runCheck(Directory root, List<String> args) async {
  String? baseRef;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--base-ref' && i + 1 < args.length) {
      baseRef = args[i + 1].trim();
      i++;
    } else {
      _fail('Argumen tidak dikenal pada check: ${args[i]}');
    }
  }

  final current = _readVersionJson(root);
  final pubspecVer = _readPubspecVersion(root);
  final dartVer = _readAppVersionDart(root);

  if (pubspecVer != current.full) {
    _fail(
      'pubspec.yaml ($pubspecVer) tidak sinkron dengan version.json (${current.full}). '
      'Jalankan `dart run tool/version.dart sync`.',
    );
  }
  if (dartVer == null || dartVer.full != current.full) {
    _fail(
      'lib/config/app_version.dart (${dartVer?.full}) tidak sinkron dengan version.json (${current.full}). '
      'Jalankan `dart run tool/version.dart sync`.',
    );
  }

  stdout.writeln('OK: File versi sinkron (${current.full}).');

  if (baseRef == null || baseRef.isEmpty) {
    return;
  }

  final refCheck = await Process.run(
    'git',
    ['rev-parse', '--verify', baseRef],
    workingDirectory: root.path,
  );
  if (refCheck.exitCode != 0) {
    stdout.writeln(
      'Info: Base ref "$baseRef" belum tersedia di history git; validasi kenaikan versi dilewati.',
    );
    return;
  }

  final baseVersionCheck = await Process.run(
    'git',
    ['cat-file', '-e', '$baseRef:version.json'],
    workingDirectory: root.path,
  );
  if (baseVersionCheck.exitCode != 0) {
    stdout.writeln(
      'Info: $baseRef belum memiliki version.json (inisialisasi awal sistem versi).',
    );
    return;
  }

  final baseContentRes = await Process.run(
    'git',
    ['show', '$baseRef:version.json'],
    workingDirectory: root.path,
  );
  if (baseContentRes.exitCode != 0) {
    _fail('Gagal membaca $baseRef:version.json: ${baseContentRes.stderr}');
  }

  final baseInfo = _parseVersionJsonContent(
    baseContentRes.stdout.toString(),
    '$baseRef:version.json',
  );

  final semverCmp = _compareSemver(current.version, baseInfo.version);
  if (semverCmp < 0) {
    _fail(
      'Versi tidak boleh turun! Saat ini ${current.full}, '
      'sedangkan $baseRef menggunakan ${baseInfo.full}.',
    );
  }
  if (current.buildNumber < baseInfo.buildNumber) {
    _fail(
      'build_number tidak boleh turun! Saat ini ${current.buildNumber}, '
      'sedangkan $baseRef menggunakan ${baseInfo.buildNumber}.',
    );
  }

  final isVersionBumped =
      semverCmp > 0 || current.buildNumber > baseInfo.buildNumber;
  if (!isVersionBumped) {
    _fail(
      'Versi belum dinaikkan dibanding $baseRef (${baseInfo.full})! '
      'Sebelum push/build main, jalankan: dart run tool/version.dart patch '
      '(atau minor/major/build).',
    );
  }

  if (current.buildNumber == baseInfo.buildNumber) {
    _fail(
      'build_number masih sama dengan $baseRef (${baseInfo.buildNumber}). '
      'Android membutuhkan build_number (versionCode) yang lebih besar agar rilis dapat di-update.',
    );
  }

  stdout.writeln(
    'OK: Versi naik dari ${baseInfo.full} ($baseRef) -> ${current.full}.',
  );
}

int _compareSemver(String a, String b) {
  final pa = a.split('.').map(int.parse).toList();
  final pb = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}

void _printUsage() {
  stdout.writeln('''
Pengelolaan Versi PrekDuaDara:
  dart run tool/version.dart status
  dart run tool/version.dart sync
  dart run tool/version.dart <patch|minor|major|build>
  dart run tool/version.dart set <X.Y.Z[+N]> [--build-number <N>]
  dart run tool/version.dart check [--base-ref <git-ref>]
''');
}
