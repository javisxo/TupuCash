import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/ids.dart';
import 'db.dart';
import 'repository.dart';

/// Configuración de un tipo de aviso (gastos, ingresos, transferencias, intereses o deudas).
class RemindRule {
  final bool on;
  final int before; // días antes (0 = ninguno antes)
  final bool sameDay; // también el mismo día
  final int hour, minute;
  const RemindRule({this.on = true, this.before = 0, this.sameDay = true, this.hour = 9, this.minute = 0});

  Map<String, dynamic> toJson() => {'on': on, 'before': before, 'same': sameDay, 'h': hour, 'm': minute};
  factory RemindRule.fromJson(Map<String, dynamic> j) => RemindRule(
        on: j['on'] as bool? ?? true,
        before: j['before'] as int? ?? 0,
        sameDay: j['same'] as bool? ?? true,
        hour: j['h'] as int? ?? 9,
        minute: j['m'] as int? ?? 0,
      );
  RemindRule copyWith({bool? on, int? before, bool? sameDay, int? hour, int? minute}) => RemindRule(
      on: on ?? this.on, before: before ?? this.before, sameDay: sameDay ?? this.sameDay, hour: hour ?? this.hour, minute: minute ?? this.minute);
}

/// Tipos de aviso, cada uno con su configuración (por defecto: el mismo día a las 9:00, o a la hora del programado).
const remindKinds = ['expense', 'income', 'transfer', 'interest', 'debt'];

Map<String, RemindRule> parseRemindRules(String? json) {
  Map<String, dynamic> raw = {};
  try {
    if (json != null) raw = (jsonDecode(json) as Map).cast<String, dynamic>();
  } catch (_) {}
  return {for (final k in remindKinds) k: raw[k] is Map ? RemindRule.fromJson((raw[k] as Map).cast<String, dynamic>()) : const RemindRule()};
}

String encodeRemindRules(Map<String, RemindRule> rules) => jsonEncode({for (final e in rules.entries) e.key: e.value.toJson()});

/// Un aviso concreto a programar.
class Reminder {
  final int id;
  final DateTime when;
  final String kind; // expense | income | transfer | interest | debt
  final String title;
  final String amount; // ya formateado por quien lo muestra; aquí, en unidades mínimas + moneda
  final int amountMinor;
  final String currency;
  final String dueDate;
  final String? txnId; // para «Pagado» / «Mañana»
  final String jarName;
  const Reminder({required this.id, required this.when, required this.kind, required this.title, this.amount = '', required this.amountMinor,
      required this.currency, required this.dueDate, this.txnId, required this.jarName});
}

/// Calcula los avisos de los próximos [days] días: movimientos pendientes (programados, recibos, intereses por
/// confirmar) y deudas con fecha límite. Cada programado puede tener su propio aviso (`remind_days`).
Future<List<Reminder>> planReminders(Repository repo, Map<String, RemindRule> rules, {DateTime? now, int days = 35}) async {
  final db = repo.db;
  final t0 = now ?? DateTime.now();
  final today = dateKey(t0);
  final until = dateKey(addDays(t0, days));
  final jars = {for (final j in await (db.select(db.jars)..where((j) => j.deletedAt.isNull())).get()) j.id: j.name};
  final out = <Reminder>[];

  int idFor(String key) {
    var h = 0;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x3fffffff;
    }
    return h;
  }

  void add(String key, String kind, String due, RemindRule rule, int? customBefore,
      {required String title, required int amount, required String currency, String? txnId, required String jar, String? time}) {
    if (!rule.on || customBefore == -1) return;
    final before = customBefore ?? rule.before;
    final offsets = {if (before > 0) before, if (rule.sameDay || customBefore != null && customBefore == 0) 0};
    for (final off in offsets) {
      final d = addDays(parseDateKey(due), -off);
      // Con hora propia (programados con hora), el aviso sale a esa hora; si no, a la del tipo.
      final hm = parseTime(time);
      final when = DateTime(d.year, d.month, d.day, hm?.$1 ?? rule.hour, hm?.$2 ?? rule.minute);
      if (!when.isAfter(t0)) continue;
      out.add(Reminder(
          id: idFor('$key:$off'), when: when, kind: kind, title: title, amountMinor: amount, currency: currency, dueDate: due, txnId: txnId, jarName: jar));
    }
  }

  // Movimientos pendientes (de hoy en adelante).
  final rows = await db.customSelect(
    '''
    SELECT t.id AS id, t.jar_id AS jar, t.date AS d, t.kind AS k, t.note AS n, s.remind_days AS r, s.time AS tm,
      (SELECT c.name FROM transaction_lines cl JOIN categories c ON c.id = cl.category_id WHERE cl.transaction_id = t.id AND cl.deleted_at IS NULL LIMIT 1) AS cat,
      (SELECT ABS(al.amount_minor) FROM transaction_lines al WHERE al.transaction_id = t.id AND al.account_id IS NOT NULL AND al.deleted_at IS NULL ORDER BY al.sort LIMIT 1) AS v,
      (SELECT al.currency FROM transaction_lines al WHERE al.transaction_id = t.id AND al.account_id IS NOT NULL AND al.deleted_at IS NULL ORDER BY al.sort LIMIT 1) AS cur
    FROM transactions t LEFT JOIN schedules s ON s.id = t.schedule_id
    WHERE t.deleted_at IS NULL AND t.status = 'planned' AND t.date >= ? AND t.date <= ?
      AND t.kind IN ('expense', 'income', 'transfer', 'yield')
    ''',
    variables: [Variable.withString(today), Variable.withString(until)],
  ).get();
  for (final r in rows) {
    final kind = r.read<String>('k') == 'yield' ? 'interest' : r.read<String>('k');
    final note = r.read<String>('n');
    add('txn:${r.read<String>('id')}', kind, r.read<String>('d'), rules[kind]!, r.read<int?>('r'),
        title: note.isNotEmpty ? note : (r.read<String?>('cat') ?? ''), amount: r.read<int?>('v') ?? 0, currency: r.read<String?>('cur') ?? 'EUR',
        txnId: r.read<String>('id'), jar: jars[r.read<String>('jar')] ?? '', time: r.read<String?>('tm'));
  }

  // Deudas con fecha límite y algo pendiente.
  final debts = await db.customSelect(
    '''
    SELECT a.id AS id, a.jar_id AS jar, a.due_date AS d, a.subtype AS st, c.name AS person, a.currency AS cur,
      (SELECT COALESCE(SUM(l.amount_minor), 0) FROM transaction_lines l JOIN transactions t ON t.id = l.transaction_id
       WHERE l.account_id = a.id AND l.deleted_at IS NULL AND t.deleted_at IS NULL AND t.status = 'paid') AS v
    FROM accounts a LEFT JOIN contacts c ON c.id = a.counterparty_id
    WHERE a.deleted_at IS NULL AND a.due_date IS NOT NULL AND a.due_date >= ? AND a.due_date <= ? AND a.subtype IN ('receivable', 'payable')
    ''',
    variables: [Variable.withString(today), Variable.withString(until)],
  ).get();
  for (final r in debts) {
    final v = r.read<int>('v');
    if (v == 0) continue;
    add('debt:${r.read<String>('id')}', 'debt', r.read<String>('d'), rules['debt']!, null,
        title: '${r.read<String>('st') == 'receivable' ? '→' : '←'} ${r.read<String?>('person') ?? ''}', amount: v.abs(), currency: r.read<String>('cur'),
        jar: jars[r.read<String>('jar')] ?? '');
  }
  out.sort((a, b) => a.when.compareTo(b.when));
  return out.take(400).toList(); // Android admite unos 500 avisos programados por app
}

/// «HH:mm» → (hora, minuto). null si no hay hora o no es válida.
(int, int)? parseTime(String? t) {
  if (t == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
  return h < 24 && min < 60 ? (h, min) : null;
}

String formatTime(int hour, int minute) => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

extension RemindersRepo on Repository {
  Future<Map<String, RemindRule>> remindRules() async {
    final prefs = await readPrefs();
    final rules = parseRemindRules(prefs['notify']);
    // 0.8.4: por defecto ya no se avisa el día antes. Los ajustes guardados con el «1 día antes» de antes se pasan
    // a «solo el mismo día» una vez.
    if (prefs['notifyV'] != '2') {
      if (prefs['notify'] != null) {
        for (final k in rules.keys.toList()) {
          if (rules[k]!.before == 1) rules[k] = rules[k]!.copyWith(before: 0);
        }
        await setRemindRules(rules);
      }
      await setPref('notifyV', '2');
    }
    return rules;
  }
  Future<void> setRemindRules(Map<String, RemindRule> rules) => setPref('notify', encodeRemindRules(rules));

  /// Aviso propio de un programado: null = el de su tipo; -1 = ninguno; N = N días antes.
  Future<void> setScheduleRemind(String scheduleId, int? days) => (db.update(db.schedules)..where((s) => s.id.equals(scheduleId)))
      .write(SchedulesCompanion(remindDays: Value(days), updatedAt: Value(nowMs())));

  /// Hora de un programado («HH:mm») o null para quitarla.
  Future<void> setScheduleTime(String scheduleId, String? time) => (db.update(db.schedules)..where((s) => s.id.equals(scheduleId)))
      .write(SchedulesCompanion(time: Value(time), updatedAt: Value(nowMs())));
}
