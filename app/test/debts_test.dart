import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/debts.dart';
import 'package:tupucash/data/repository.dart';

void main() {
  late AppDatabase db;
  late Repository repo;
  late Debts debts;
  late String jar;
  late Account bank;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = Repository(db);
    debts = Debts(repo);
    jar = await repo.ensureDefaultJar('es');
    bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
  });
  tearDown(() => db.close());

  Future<List<AccountBalance>> balances() => repo.watchAccounts(jar).first;
  Future<int> bal(String id) async => (await balances()).firstWhere((b) => b.account.id == id).balanceMinor;
  Future<int> netWorth() async => (await balances()).fold<int>(0, (a, b) => a + b.balanceMinor);

  test('prestar no cambia el patrimonio; devoluciones parciales; neto por persona', () async {
    final before = await netWorth();
    final juan = await debts.contactNamed(jar, 'Juan');
    expect(await debts.contactNamed(jar, ' juan '), juan, reason: 'la misma persona aunque cambie la forma de escribirla');
    await debts.lend(jarId: jar, contactId: juan, accountId: bank.id, amountMinor: 20000, date: '2026-11-03', locale: 'es', dueDate: '2026-12-31');
    expect(await netWorth(), before, reason: 'prestar no es un gasto');
    expect(await bal(bank.id), -20000);
    final r = await debts.debtAccount(jar, juan, receivable: true, locale: 'es');
    expect((r.name, r.group, r.subtype, r.dueDate), ('Por cobrar: Juan', 'asset', 'receivable', '2026-12-31'));
    expect(await bal(r.id), 20000);

    // Juan también me presta 50 € (cuenta aparte) y me devuelve 80 €.
    await debts.borrow(jarId: jar, contactId: juan, accountId: bank.id, amountMinor: 5000, date: '2026-11-10', locale: 'es');
    await debts.repay(debt: r, accountId: bank.id, amountMinor: 8000, date: '2026-11-20');
    expect(await netWorth(), before);
    final contacts = await debts.watchContacts(jar).first;
    final d = summarizeDebts(contacts, await balances()).single;
    expect((d.owedToMe, d.iOwe, d.net), (12000, 5000, 7000), reason: 'me debe 120, le debo 50: neto 70 a mi favor');
    expect(d.dueDate, '2026-12-31');
    expect(await debts.outstandingSince(r.id), '2026-11-03');
  });

  test('saldada y vuelta a prestar: «desde» cuenta solo lo nuevo', () async {
    final ana = await debts.contactNamed(jar, 'Ana');
    await debts.lend(jarId: jar, contactId: ana, accountId: bank.id, amountMinor: 1000, date: '2026-10-01', locale: 'es');
    final r = await debts.debtAccount(jar, ana, receivable: true, locale: 'es');
    await debts.repay(debt: r, accountId: bank.id, amountMinor: 1000, date: '2026-10-05');
    expect(await debts.outstandingSince(r.id), isNull);
    await debts.lend(jarId: jar, contactId: ana, accountId: bank.id, amountMinor: 3000, date: '2026-11-15', locale: 'es');
    expect(await debts.outstandingSince(r.id), '2026-11-15');
    expect(await debts.lentFrom(r.id), {bank.id: 4000});
  });

  test('condonar: lo que me debían es un gasto y lo que debía yo, un ingreso', () async {
    final luis = await debts.contactNamed(jar, 'Luis');
    await debts.lend(jarId: jar, contactId: luis, accountId: bank.id, amountMinor: 3000, date: '2026-11-01', locale: 'es');
    await debts.borrow(jarId: jar, contactId: luis, accountId: bank.id, amountMinor: 1000, date: '2026-11-01', locale: 'es');
    final r = await debts.debtAccount(jar, luis, receivable: true, locale: 'es');
    final p = await debts.debtAccount(jar, luis, receivable: false, locale: 'es');
    final before = await netWorth();
    await debts.forgive(debt: r, date: '2026-12-01', locale: 'es');
    await debts.forgive(debt: p, date: '2026-12-01', locale: 'es');
    expect(await bal(r.id), 0);
    expect(await bal(p.id), 0);
    expect(await netWorth(), before - 3000 + 1000);
    final kinds = (await (db.select(db.txns)..where((t) => t.date.equals('2026-12-01'))).get()).map((t) => t.kind).toSet();
    expect(kinds, {'expense', 'income'});
    final cats = await (db.select(db.categories)..where((c) => c.name.equals('Deudas perdonadas'))).get();
    expect(cats.map((c) => c.kind).toSet(), {'expense', 'income'});
    // Renombrar a la persona renombra sus cuentas.
    await debts.renameContact(luis, 'Luis M.', 'es');
    final names = (await balances()).map((b) => b.account.name);
    expect(names, containsAll(['Por cobrar: Luis M.', 'Por pagar: Luis M.']));
  });
}
