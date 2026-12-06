import 'package:drift/drift.dart';

import '../core/ids.dart';
import 'db.dart';
import 'repository.dart';

/// Deudas y préstamos personales (SPEC §12).
///
/// Prestar no es un gasto y pedir prestado no es un ingreso: son transferencias.
/// - Prestar 200 € a Juan: Banco −200 → «Por cobrar: Juan» +200 (activo; el patrimonio no cambia).
/// - Juan me presta 50 €: «Por pagar: Juan» −50 → Banco +50 (pasivo).
/// - Devolver: la transferencia al revés, por el importe que sea (parcial o total).
/// - Condonar el resto: gasto (lo que me debían) o ingreso (lo que debía yo) en «Deudas perdonadas».
class Debts {
  final Repository repo;
  Debts(this.repo);
  AppDatabase get db => repo.db;

  static bool isDebt(Account a) => a.subtype == 'receivable' || a.subtype == 'payable';

  Stream<List<Contact>> watchContacts(String jarId) => (db.select(db.contacts)
        ..where((c) => c.jarId.equals(jarId) & c.deletedAt.isNull())
        ..orderBy([(c) => OrderingTerm.asc(c.name)]))
      .watch();

  /// La persona con ese nombre (sin distinguir mayúsculas), o una nueva.
  Future<String> contactNamed(String jarId, String name) async {
    final n = name.trim();
    final all = await (db.select(db.contacts)..where((c) => c.jarId.equals(jarId) & c.deletedAt.isNull())).get();
    final found = all.where((c) => c.name.toLowerCase() == n.toLowerCase()).firstOrNull;
    if (found != null) return found.id;
    final id = newId();
    final now = nowMs();
    await db.into(db.contacts).insert(ContactsCompanion.insert(id: id, createdAt: now, updatedAt: now, jarId: jarId, name: n));
    return id;
  }

  static String accountName(String person, bool receivable, String locale) => locale == 'en'
      ? '${receivable ? 'Receivable' : 'Payable'}: $person'
      : '${receivable ? 'Por cobrar' : 'Por pagar'}: $person';

  /// Cuenta «Por cobrar» o «Por pagar» de la persona (se crea la primera vez).
  Future<Account> debtAccount(String jarId, String contactId, {required bool receivable, required String locale}) async {
    final subtype = receivable ? 'receivable' : 'payable';
    final existing = await (db.select(db.accounts)
          ..where((a) => a.jarId.equals(jarId) & a.counterpartyId.equals(contactId) & a.subtype.equals(subtype) & a.deletedAt.isNull()))
        .getSingleOrNull();
    if (existing != null) return existing;
    final contact = await (db.select(db.contacts)..where((c) => c.id.equals(contactId))).getSingle();
    final jar = await (db.select(db.jars)..where((j) => j.id.equals(jarId))).getSingle();
    final id = await repo.createAccount(
      jarId: jarId,
      name: accountName(contact.name, receivable, locale),
      group: receivable ? 'asset' : 'liability',
      currency: jar.baseCurrency,
      icon: 'handshake',
      locale: locale,
    );
    await (db.update(db.accounts)..where((a) => a.id.equals(id)))
        .write(AccountsCompanion(subtype: Value(subtype), counterpartyId: Value(contactId)));
    return (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
  }

  /// Le presto [amountMinor] a la persona desde [accountId].
  Future<String> lend({
    required String jarId,
    required String contactId,
    required String accountId,
    required int amountMinor,
    required String date,
    required String locale,
    String note = '',
    String? dueDate,
  }) async {
    final debt = await debtAccount(jarId, contactId, receivable: true, locale: locale);
    if (dueDate != null) await setDueDate(debt.id, dueDate);
    return repo.addTransfer(jarId: jarId, fromAccountId: accountId, toAccountId: debt.id, amountMinor: amountMinor,
        currency: debt.currency, date: date, note: note);
  }

  /// La persona me presta [amountMinor], que llega a [accountId].
  Future<String> borrow({
    required String jarId,
    required String contactId,
    required String accountId,
    required int amountMinor,
    required String date,
    required String locale,
    String note = '',
    String? dueDate,
  }) async {
    final debt = await debtAccount(jarId, contactId, receivable: false, locale: locale);
    if (dueDate != null) await setDueDate(debt.id, dueDate);
    return repo.addTransfer(jarId: jarId, fromAccountId: debt.id, toAccountId: accountId, amountMinor: amountMinor,
        currency: debt.currency, date: date, note: note);
  }

  /// Devolución (parcial o total): me devuelven a [accountId] o devuelvo desde [accountId].
  Future<String> repay({required Account debt, required String accountId, required int amountMinor, required String date, String note = ''}) =>
      debt.subtype == 'receivable'
          ? repo.addTransfer(jarId: debt.jarId, fromAccountId: debt.id, toAccountId: accountId, amountMinor: amountMinor,
              currency: debt.currency, date: date, note: note)
          : repo.addTransfer(jarId: debt.jarId, fromAccountId: accountId, toAccountId: debt.id, amountMinor: amountMinor,
              currency: debt.currency, date: date, note: note);

  /// Saldo de una cuenta (movimientos pagados).
  Future<int> balance(String accountId) async {
    final r = await db.customSelect(
      '''
      SELECT COALESCE(SUM(l.amount_minor), 0) AS v FROM transaction_lines l JOIN transactions t ON t.id = l.transaction_id
      WHERE l.account_id = ? AND t.deleted_at IS NULL AND l.deleted_at IS NULL AND t.status = 'paid'
      ''',
      variables: [Variable.withString(accountId)],
    ).getSingle();
    return r.read<int>('v');
  }

  /// Condonar lo que queda: si me lo debían, es un gasto; si lo debía yo, un ingreso. La deuda queda a cero.
  Future<void> forgive({required Account debt, required String date, required String locale}) async {
    final rest = await balance(debt.id);
    if (rest == 0) return;
    final receivable = debt.subtype == 'receivable';
    final kind = receivable ? 'expense' : 'income';
    final cat = await _forgivenCategory(debt.jarId, kind, locale);
    await repo.addIncomeExpense(jarId: debt.jarId, kind: kind, accountId: debt.id, currency: debt.currency,
        split: [(cat, rest.abs())], date: date, note: locale == 'en' ? 'Forgiven' : 'Condonado');
  }

  Future<String> _forgivenCategory(String jarId, String kind, String locale) async {
    final name = locale == 'en' ? 'Forgiven debts' : 'Deudas perdonadas';
    final found = await (db.select(db.categories)
          ..where((c) => c.jarId.equals(jarId) & c.kind.equals(kind) & c.name.equals(name) & c.parentId.isNull() & c.deletedAt.isNull()))
        .getSingleOrNull();
    return found?.id ?? await repo.createCategory(jarId: jarId, kind: kind, name: name, icon: 'handshake', color: 2);
  }

  Future<void> setDueDate(String accountId, String? date) => (db.update(db.accounts)..where((a) => a.id.equals(accountId)))
      .write(AccountsCompanion(dueDate: Value(date), updatedAt: Value(nowMs())));

  /// Cambia el nombre de la persona y el de sus cuentas.
  Future<void> renameContact(String contactId, String name, String locale) async {
    final now = nowMs();
    await db.transaction(() async {
      await (db.update(db.contacts)..where((c) => c.id.equals(contactId))).write(ContactsCompanion(name: Value(name.trim()), updatedAt: Value(now)));
      final accs = await (db.select(db.accounts)..where((a) => a.counterpartyId.equals(contactId))).get();
      for (final a in accs) {
        await (db.update(db.accounts)..where((x) => x.id.equals(a.id))).write(
            AccountsCompanion(name: Value(accountName(name.trim(), a.subtype == 'receivable', locale)), updatedAt: Value(now)));
      }
    });
  }

  /// Fecha desde la que se debe lo pendiente: el primer movimiento después de la última vez que estuvo a cero.
  Future<String?> outstandingSince(String accountId) async {
    final rows = await db.customSelect(
      '''
      SELECT t.date AS d, SUM(l.amount_minor) AS v FROM transaction_lines l JOIN transactions t ON t.id = l.transaction_id
      WHERE l.account_id = ? AND t.deleted_at IS NULL AND l.deleted_at IS NULL AND t.status = 'paid'
      GROUP BY t.date ORDER BY t.date
      ''',
      variables: [Variable.withString(accountId)],
    ).get();
    var running = 0;
    String? since;
    for (final r in rows) {
      final before = running;
      running += r.read<int>('v');
      if (before == 0 && running != 0) since = r.read<String>('d');
      if (running == 0) since = null;
    }
    return since;
  }

  /// Coste de oportunidad: la cuenta de la que salió la mayor parte de lo prestado y su TAE, si es remunerada.
  Future<(String accountName, double apy)?> opportunitySource(String receivableId) async {
    final from = await lentFrom(receivableId);
    if (from.isEmpty) return null;
    final main = (from.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final rules = await (db.select(db.interestRules)
          ..where((r) => r.accountId.equals(main) & r.deletedAt.isNull())
          ..orderBy([(r) => OrderingTerm.desc(r.validFrom)]))
        .get();
    final rule = rules.firstOrNull;
    if (rule == null || rule.rateType != 'apy') return null;
    final rate = double.tryParse(rule.rate.replaceAll(',', '.'));
    if (rate == null || rate <= 0) return null;
    final acc = await (db.select(db.accounts)..where((a) => a.id.equals(main))).getSingle();
    return (acc.name, rate);
  }

  /// Desde qué cuentas salió lo prestado (para el coste de oportunidad).
  Future<Map<String, int>> lentFrom(String receivableId) async {
    final rows = await db.customSelect(
      '''
      SELECT o.account_id AS a, SUM(-o.amount_minor) AS v FROM transaction_lines l
      JOIN transactions t ON t.id = l.transaction_id
      JOIN transaction_lines o ON o.transaction_id = t.id AND o.id <> l.id AND o.account_id IS NOT NULL AND o.deleted_at IS NULL
      WHERE l.account_id = ? AND l.amount_minor > 0 AND t.deleted_at IS NULL AND l.deleted_at IS NULL AND t.status = 'paid'
      GROUP BY o.account_id
      ''',
      variables: [Variable.withString(receivableId)],
    ).get();
    return {for (final r in rows) r.read<String>('a'): r.read<int>('v')};
  }
}

/// Lo que hay con una persona: lo que me debe, lo que le debo y el neto (se compensan).
class PersonDebt {
  final Contact contact;
  final AccountBalance? receivable;
  final AccountBalance? payable;
  const PersonDebt(this.contact, this.receivable, this.payable);

  int get owedToMe => receivable?.balanceMinor ?? 0;
  int get iOwe => -(payable?.balanceMinor ?? 0);
  int get net => owedToMe - iOwe;
  bool get settled => owedToMe == 0 && iOwe == 0;

  /// La fecha límite más próxima de lo que sigue pendiente.
  String? get dueDate {
    final dates = [
      if (owedToMe != 0) receivable?.account.dueDate,
      if (iOwe != 0) payable?.account.dueDate,
    ].whereType<String>().toList()
      ..sort();
    return dates.firstOrNull;
  }

  bool overdue(String today) => dueDate != null && dueDate!.compareTo(today) < 0;
}

/// Agrupa las cuentas de deuda por persona; primero las que tienen algo pendiente (las vencidas antes).
List<PersonDebt> summarizeDebts(List<Contact> contacts, List<AccountBalance> accounts) {
  final out = <PersonDebt>[];
  for (final c in contacts) {
    AccountBalance? find(String subtype) =>
        accounts.where((b) => b.account.counterpartyId == c.id && b.account.subtype == subtype).firstOrNull;
    final r = find('receivable'), p = find('payable');
    if (r == null && p == null) continue;
    out.add(PersonDebt(c, r, p));
  }
  final today = dateKey(DateTime.now());
  int rank(PersonDebt d) => d.settled ? 2 : (d.overdue(today) ? 0 : 1);
  out.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    final da = a.dueDate ?? '9999', db = b.dueDate ?? '9999';
    final d = da.compareTo(db);
    return d != 0 ? d : a.contact.name.toLowerCase().compareTo(b.contact.name.toLowerCase());
  });
  return out;
}
