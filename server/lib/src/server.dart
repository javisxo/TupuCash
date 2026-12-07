import 'dart:io';

import 'package:shelf/shelf_io.dart' as io;

import 'api.dart';
import 'backup.dart';
import 'config.dart';
import 'log.dart';
import 'store.dart';
import 'tls.dart';
import 'version.dart';

/// Arranca el servidor con [cfg]. Devuelve el `HttpServer` (para pararlo) y la huella del certificado, si lo hay.
Future<({HttpServer http, String? fingerprint, Store store, Backups backups})> startServer(ServerConfig cfg) async {
  Directory(cfg.dataDir).createSync(recursive: true);
  final store = Store.open(cfg.dbPath);
  final api = Api(store, openRegistration: cfg.openRegistration, log: ServerLog(level: cfg.logLevel));
  final material = switch (cfg.tls) {
    TlsMode.selfSigned => loadOrCreateSelfSigned(cfg.dataDir, names: cfg.tlsNames),
    TlsMode.files => loadFiles(cfg.certFile ?? (throw ArgumentError('Falta --cert')), cfg.keyFile ?? (throw ArgumentError('Falta --key'))),
    TlsMode.off => null,
  };
  final http = material == null
      ? await io.serve(api.handler, cfg.bind, cfg.port)
      : await io.serve(api.handler, cfg.bind, cfg.port, securityContext: material.context());
  http.autoCompress = true;
  http.idleTimeout = const Duration(seconds: 60);
  final backups = Backups(store, cfg.backupDir, keep: cfg.backupKeep)..schedule();
  final scheme = material == null ? 'http' : 'https';
  stdout.writeln('TupuCash server $serverVersion escuchando en $scheme://${cfg.bind}:${http.port} (datos: ${cfg.dataDir})');
  if (material != null) stdout.writeln('Huella del certificado (SHA-256): ${material.fingerprint}');
  stdout.writeln('Registro: ${cfg.logLevel.name} (sin contraseñas, tokens, nombres ni contenido de las filas)');
  if (cfg.tls == TlsMode.off) stdout.writeln('AVISO: sin cifrar. Úsalo solo detrás de un proxy con HTTPS o en una red de confianza.');
  if (store.userCount() == 0) {
    stdout.writeln('Aún no hay usuarios: la primera persona que se conecte desde la app creará la cuenta de administrador '
        '(o créala ya con «tupucash-server user add <nombre> --admin»).');
  }
  return (http: http, fingerprint: material?.fingerprint, store: store, backups: backups);
}
