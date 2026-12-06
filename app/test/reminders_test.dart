import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/core/ids.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/debts.dart';
import 'package:tupucash/data/reminders.dart';
import 'package:tupucash/data/repository.dart';

void main() {
  late AppDatabase db;
  late Repository repo;
  late String jar;
  late Account bank;
  late Category home, salary;
  final now = DateTime(2026, 12, 6, 12);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = Repository(db);
    jar = await repo.ensureDefaultJar('es');
    bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
    home = await (db.select(db.categories)..where((c) => c.name.equals('Casa') & c.parentId.isNull())).getSingle();
    salary = await (db.select(db.categories)..where((c) => c.name.equals('Salario'))).getSingle();
  });
  tearDown(() => db.close());

  Future<String> planned(String kind, String catId, String date, {String note = ''}) async {
    final id = await repo.addIncomeExpense(jarId: jar, kind: kind, accountId: bank.id, currency: 'EUR', split: [(catId, 5000)], date: date, note: note, status: 'planned');
    return id;
  }

  test('por defecto: solo el mismo día a las 9:00; cada tipo con lo suyo', () async {
    await planned('expense', home.id, '2026-12-10', note: 'Alquiler');
    await planned('income', salary.id, '2026-12-08');
    var rules = parseRemindRules(null);
    var r = await planReminders(repo, rules, now: now);
    expect(r.where((x) => x.kind == 'expense').map((x) => x.when), [DateTime(2026, 12, 10, 9)]);
    expect(r.firstWhere((x) => x.kind == 'expense').title, 'Alquiler');
    expect(r.where((x) => x.kind == 'income').length, 1);
    // Ingresos sin aviso; gastos 3 días antes a las 20:30 y no el mismo día.
    rules = {...rules, 'income': rules['income']!.copyWith(on: false), 'expense': const RemindRule(before: 3, sameDay: false, hour: 20, minute: 30)};
    await repo.setRemindRules(rules);
    r = await planReminders(repo, await repo.remindRules(), now: now);
    expect(r.map((x) => (x.kind, x.when)), [('expense', DateTime(2026, 12, 7, 20, 30))]);
  });

  test('aviso propio de un programado y deudas con fecha límite; nada en el pasado', () async {
    final sid = await repo.createSchedule(jarId: jar, kind: 'expense', accountId: bank.id, categoryId: home.id, amountMinor: 3000, startDate: '2026-12-20');
    await db.customStatement("UPDATE transactions SET status = 'planned' WHERE schedule_id = ?", [sid]);
    var r = await planReminders(repo, parseRemindRules(null), now: now);
    expect(r.where((x) => x.dueDate == '2026-12-20').length, 1);
    await repo.setScheduleRemind(sid, -1);
    r = await planReminders(repo, parseRemindRules(null), now: now);
    expect(r.where((x) => x.dueDate == '2026-12-20'), isEmpty, reason: 'ese programado, sin aviso');
    await repo.setScheduleRemind(sid, 5);
    r = await planReminders(repo, parseRemindRules(null), now: now);
    expect(r.where((x) => x.dueDate == '2026-12-20').map((x) => x.when.day).toList()..sort(), [15, 20]);
    // Deuda que vence pronto.
    final debts = Debts(repo);
    final ana = await debts.contactNamed(jar, 'Ana');
    await debts.lend(jarId: jar, contactId: ana, accountId: bank.id, amountMinor: 1000, date: '2026-12-01', locale: 'es', dueDate: '2026-12-07');
    r = await planReminders(repo, parseRemindRules(null), now: now);
    final d = r.where((x) => x.kind == 'debt').toList();
    expect(d.map((x) => x.when), [DateTime(2026, 12, 7, 9)], reason: 'el día antes (hoy a las 9) ya pasó');
    expect(d.single.title, contains('Ana'));
    expect(dateKey(now), '2026-12-06');
  });

  test('programado con hora: el aviso sale a esa hora (también el de días antes)', () async {
    final sid = await repo.createSchedule(
        jarId: jar, kind: 'expense', accountId: bank.id, categoryId: home.id, amountMinor: 3000, startDate: '2026-12-20', time: '14:35');
    await db.customStatement("UPDATE transactions SET status = 'planned' WHERE schedule_id = ?", [sid]);
    var r = await planReminders(repo, parseRemindRules(null), now: now);
    expect(r.where((x) => x.dueDate == '2026-12-20').map((x) => x.when), [DateTime(2026, 12, 20, 14, 35)]);
    await repo.setScheduleRemind(sid, 2);
    r = await planReminders(repo, parseRemindRules(null), now: now);
    expect(r.where((x) => x.dueDate == '2026-12-20').map((x) => x.when).toList()..sort(),
        [DateTime(2026, 12, 18, 14, 35), DateTime(2026, 12, 20, 14, 35)]);
    await repo.setScheduleTime(sid, null);
    await repo.setScheduleRemind(sid, null);
    r = await planReminders(repo, parseRemindRules(null), now: now);
    expect(r.where((x) => x.dueDate == '2026-12-20').map((x) => x.when), [DateTime(2026, 12, 20, 9)]);
  });

  test('hoy, con hora ya pasada, no se avisa; con hora por venir, sí', () async {
    final sid = await repo.createSchedule(
        jarId: jar, kind: 'expense', accountId: bank.id, categoryId: home.id, amountMinor: 3000, startDate: '2026-12-06', time: '11:00');
    await db.customStatement("UPDATE transactions SET status = 'planned' WHERE schedule_id = ?", [sid]);
    expect((await planReminders(repo, parseRemindRules(null), now: now)).where((x) => x.dueDate == '2026-12-06'), isEmpty);
    await repo.setScheduleTime(sid, '18:00');
    expect((await planReminders(repo, parseRemindRules(null), now: now)).where((x) => x.dueDate == '2026-12-06').map((x) => x.when),
        [DateTime(2026, 12, 6, 18)]);
  });

  test('ajustes guardados con «1 día antes» (0.8.3) pasan una vez a solo el mismo día', () async {
    await repo.setPref('notify', encodeRemindRules({for (final k in remindKinds) k: const RemindRule(before: 1)}..['debt'] = const RemindRule(before: 3)));
    final rules = await repo.remindRules();
    expect(rules['expense']!.before, 0);
    expect(rules['debt']!.before, 3, reason: 'lo que el usuario cambió, se respeta');
    // Una vez migrado, si vuelve a poner 1 día, se queda.
    await repo.setRemindRules({...rules, 'expense': rules['expense']!.copyWith(before: 1)});
    expect((await repo.remindRules())['expense']!.before, 1);
  });

  test('parseTime', () {
    expect(parseTime('9:05'), (9, 5));
    expect(parseTime('23:59'), (23, 59));
    expect(parseTime('24:00'), isNull);
    expect(parseTime(null), isNull);
    expect(formatTime(7, 3), '07:03');
  });
}
