import 'dart:convert';

import 'hlc.dart';

/// Una fila sincronizada: sus datos (columna → valor) y el reloj de cada campo (columna → HLC en texto).
class SyncRow {
  final Map<String, Object?> data;
  final Map<String, String> clock;
  const SyncRow(this.data, this.clock);

  Map<String, Object?> toJson() => {'data': data, 'clock': clock};
  factory SyncRow.fromJson(Map<String, dynamic> j) =>
      SyncRow(Map<String, Object?>.from(j['data'] as Map), Map<String, String>.from(j['clock'] as Map? ?? const {}));
}

/// Resultado de fusionar: la fila resultante y los campos en los que la versión entrante perdió (para el registro de
/// conflictos) o ganó.
class MergeResult {
  final SyncRow row;
  final List<String> incomingLost;
  final List<String> incomingWon;
  const MergeResult(this.row, this.incomingLost, this.incomingWon);
  bool get changed => incomingWon.isNotEmpty;
}

/// Fusión **campo a campo, gana el reloj mayor** (last-writer-wins por campo). Los campos que solo trae una de las
/// versiones se conservan (así conviven versiones de la app con columnas distintas). Con relojes iguales gana la
/// versión existente (fusionar dos veces lo mismo no cambia nada).
MergeResult mergeRows(SyncRow? existing, SyncRow incoming) {
  if (existing == null) return MergeResult(incoming, const [], incoming.data.keys.toList());
  final data = Map<String, Object?>.from(existing.data);
  final clock = Map<String, String>.from(existing.clock);
  final lost = <String>[], won = <String>[];
  for (final e in incoming.data.entries) {
    final inClock = Hlc.parse(incoming.clock[e.key] ?? '');
    final exClock = Hlc.parse(existing.clock[e.key] ?? '');
    final known = existing.data.containsKey(e.key);
    if (!known || inClock.compareTo(exClock) > 0) {
      if (!known || data[e.key] != e.value || clock[e.key] != incoming.clock[e.key]) won.add(e.key);
      data[e.key] = e.value;
      if (incoming.clock[e.key] != null) clock[e.key] = incoming.clock[e.key]!;
    } else if (inClock.compareTo(exClock) < 0 && data[e.key] != e.value) {
      lost.add(e.key);
    }
  }
  return MergeResult(SyncRow(data, clock), lost, won);
}

/// Campos que cambiaron entre la última versión sincronizada ([before]) y la actual ([after]).
List<String> changedFields(Map<String, Object?>? before, Map<String, Object?> after) => [
      for (final e in after.entries)
        if (before == null || !before.containsKey(e.key) || before[e.key] != e.value) e.key,
    ];

/// Relojes de una fila en forma compacta para guardarlos: el más repetido va como `*` y solo se apuntan los campos con
/// otro reloj (casi todos los campos de una fila comparten el de su creación). [unpackClock] lo deshace.
String packClock(Map<String, String> clock) {
  if (clock.isEmpty) return '{}';
  final counts = <String, int>{};
  for (final v in clock.values) {
    counts[v] = (counts[v] ?? 0) + 1;
  }
  final base = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  return jsonEncode({'*': base, for (final e in clock.entries) if (e.value != base) e.key: e.value});
}

Map<String, String> unpackClock(String packed, Iterable<String> fields) {
  final m = (jsonDecode(packed) as Map).cast<String, String>();
  final base = m.remove('*');
  if (base == null) return m;
  return {for (final f in fields) f: m[f] ?? base, ...m};
}
