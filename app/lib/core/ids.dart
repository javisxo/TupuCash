import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Espacio de nombres fijo de TupuCash para IDs deterministas (UUIDv5).
const _namespace = '6f1c9a52-3b7e-4d0a-9c11-7a1f0b6e2d44';

/// ID nuevo, ordenable por tiempo (UUIDv7). Se genera en el cliente.
String newId() => _uuid.v7();

/// ID determinista para filas generadas automáticamente (recurrentes, rendimientos):
/// el mismo origen y la misma fecha dan siempre el mismo ID, en cualquier dispositivo.
String deterministicId(String origin, String date) => _uuid.v5(_namespace, '$origin:$date');

int nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

/// Fecha contable local sin hora: `YYYY-MM-DD`.
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime parseDateKey(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

/// Suma días de calendario (no horas): inmune al cambio de hora.
DateTime addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);
