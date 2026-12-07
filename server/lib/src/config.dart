import 'dart:io';

import 'log.dart';
import 'tls.dart';

/// Configuración del servidor: argumentos de la línea de órdenes y, si no, variables de entorno `TUPUCASH_*`.
class ServerConfig {
  final String bind;
  final int port;
  final String dataDir;
  final TlsMode tls;
  final String? certFile, keyFile;

  /// Nombres o IPs que se ponen en el certificado propio (solo informativos: la app comprueba la huella).
  final List<String> tlsNames;
  final bool openRegistration;
  final int backupKeep;
  final LogLevel logLevel;

  const ServerConfig({
    this.bind = '0.0.0.0',
    this.port = 8443,
    this.dataDir = './data',
    this.tls = TlsMode.selfSigned,
    this.certFile,
    this.keyFile,
    this.tlsNames = const ['localhost'],
    this.openRegistration = false,
    this.backupKeep = 14,
    this.logLevel = LogLevel.info,
  });

  static String? env(String k) {
    final v = Platform.environment['TUPUCASH_$k'];
    return v == null || v.isEmpty ? null : v;
  }

  static bool envBool(String k, bool def) => switch (env(k)?.toLowerCase()) {
        null => def,
        '1' || 'true' || 'yes' || 'si' || 'sí' || 'on' => true,
        _ => false,
      };

  String get dbPath => '$dataDir/tupucash.sqlite';
  String get backupDir => '$dataDir/backups';
}
