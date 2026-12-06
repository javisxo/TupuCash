import 'dart:convert';
import 'dart:io';

import 'repository.dart';

/// Versión de esta compilación (la misma que `pubspec.yaml`; un test comprueba que coinciden).
const appVersion = '0.8.7';

/// Repositorio público donde se publican las versiones (GitHub Releases con las APK).
const updateRepo = 'v4lv3rd3/TupuCash';

/// Una versión publicada.
class AppRelease {
  final String version; // «0.8.8» (sin la «v» de la etiqueta)
  final String notes;
  final String pageUrl;
  final List<({String name, String url, int size})> apks;
  const AppRelease({required this.version, required this.notes, required this.pageUrl, required this.apks});

  /// La APK para este móvil: la de arm64 si el procesador lo es; si no, la universal.
  ({String name, String url, int size})? apkFor(List<String> abis) {
    final arm64 = abis.any((a) => a.contains('arm64'));
    return apks.where((a) => arm64 && a.name.contains('arm64')).firstOrNull ??
        apks.where((a) => a.name.contains('universal')).firstOrNull ??
        apks.firstOrNull;
  }

  static AppRelease? fromGitHub(Map<String, dynamic> j) {
    final tag = (j['tag_name'] as String?)?.trim();
    if (tag == null || tag.isEmpty || j['draft'] == true || j['prerelease'] == true) return null;
    return AppRelease(
      version: tag.startsWith('v') ? tag.substring(1) : tag,
      notes: (j['body'] as String?) ?? '',
      pageUrl: (j['html_url'] as String?) ?? 'https://github.com/$updateRepo/releases',
      apks: [
        for (final a in (j['assets'] as List? ?? const []).cast<Map>())
          if ((a['name'] as String? ?? '').endsWith('.apk'))
            (name: a['name'] as String, url: a['browser_download_url'] as String, size: (a['size'] as num?)?.toInt() ?? 0),
      ],
    );
  }
}

/// Compara versiones «1.2.3» (y «1.2.3+4»): negativo si a < b.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v.split('+').first.split('.').map((x) => int.tryParse(x.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Cada cuánto se busca sola una versión nueva (en Ajustes). Valor guardado en `updateEvery`.
enum UpdateEvery { open, day, week, month, never }

UpdateEvery updateEveryOf(String? v) => UpdateEvery.values.where((e) => e.name == v).firstOrNull ?? UpdateEvery.day;

/// Busca versiones nuevas en GitHub. Solo consulta la lista pública de versiones: no envía nada del usuario.
class Updates {
  final Repository repo;

  /// Para tests: devuelve el JSON de la última versión (o null sin red).
  final Future<Map<String, dynamic>?> Function()? fetchLatest;
  final String current;
  Updates(this.repo, {this.fetchLatest, this.current = appVersion});

  Future<Map<String, dynamic>?> _fetch() async {
    if (fetchLatest != null) return fetchLatest!();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest'));
      req.headers.set(HttpHeaders.userAgentHeader, 'TupuCash');
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      return (jsonDecode(await res.transform(utf8.decoder).join()) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Comprueba si hay una versión más nueva que esta. [force]: aunque no toque o esté desactivado (botón «Buscar ahora»).
  /// Devuelve la versión nueva (si la hay), salvo que el usuario la descartara con «Ahora no» y no sea [force].
  Future<({AppRelease? release, bool checked})> check({bool force = false, DateTime? now}) async {
    final p = await repo.readPrefs();
    final every = updateEveryOf(p['updateEvery']);
    final t = now ?? DateTime.now();
    if (!force) {
      if (every == UpdateEvery.never) return (release: null, checked: false);
      final last = int.tryParse(p['lastUpdateCheck'] ?? '');
      final gap = switch (every) {
        UpdateEvery.open => Duration.zero,
        UpdateEvery.day => const Duration(hours: 20),
        UpdateEvery.week => const Duration(days: 7),
        _ => const Duration(days: 30),
      };
      if (last != null && t.difference(DateTime.fromMillisecondsSinceEpoch(last)) < gap) {
        // Aún no toca: se usa lo último encontrado (si sigue siendo más nuevo y no se descartó).
        final known = p['updateLatest'];
        if (known == null || known.isEmpty) return (release: null, checked: false);
        final r = AppRelease.fromGitHub((jsonDecode(known) as Map).cast<String, dynamic>());
        return (release: _relevant(r, p['updateSkip'], force), checked: false);
      }
    }
    final j = await _fetch();
    if (j == null) return (release: null, checked: false);
    await repo.setPref('lastUpdateCheck', '${t.millisecondsSinceEpoch}');
    await repo.setPref('updateLatest', jsonEncode(j));
    final r = AppRelease.fromGitHub(j);
    return (release: _relevant(r, p['updateSkip'], force), checked: true);
  }

  AppRelease? _relevant(AppRelease? r, String? skipped, bool force) {
    if (r == null || compareVersions(r.version, current) <= 0) return null;
    if (!force && skipped == r.version) return null;
    return r;
  }

  /// «Ahora no»: no volver a avisar de esta versión (sí de la siguiente).
  Future<void> skip(String version) => repo.setPref('updateSkip', version);

  /// Descarga la APK en [dir] avisando del progreso (0-1). Comprueba el tamaño. Devuelve el fichero.
  static Future<File> download(({String name, String url, int size}) apk, Directory dir, {void Function(double)? onProgress}) async {
    await dir.create(recursive: true);
    final file = File('${dir.path}/${apk.name}');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(apk.url));
      req.headers.set(HttpHeaders.userAgentHeader, 'TupuCash');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = apk.size > 0 ? apk.size : res.contentLength;
      final sink = file.openWrite();
      var got = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      if (apk.size > 0 && await file.length() != apk.size) throw const FileSystemException('descarga incompleta');
      return file;
    } finally {
      client.close(force: true);
    }
  }
}
