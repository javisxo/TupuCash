import 'package:drift/drift.dart';

import '../core/ids.dart';
import '../core/money.dart';
import '../data/db.dart';
import '../data/repository.dart';
import 'csv.dart';
import 'money_pro_import.dart' show guessIcon;

class CsvImportResult {
  final String jarId;
  final int imported;
  final int transfers;
  final int duplicates;
  final int invalid;
  final int newAccounts;
  final int newCategories;

  /// Cuentas en las que ha entrado algo (para revisar sus saldos al terminar).
  final List<String> accountIds;

  /// Las primeras filas que no se han podido leer.
  final List<CsvRow> invalidRows;
  const CsvImportResult({
    this.accountIds = const [],
    this.invalidRows = const [],
    required this.jarId,
    required this.imported,
    this.transfers = 0,
    required this.duplicates,
    required this.invalid,
    required this.newAccounts,
    required this.newCategories,
  });
}

/// Filas de transferencia de Monefy: «To 'Cash'» / «From 'Card'» (y sus equivalentes en español).
final _transferRe = RegExp(r'''^(to|from|a|de|hacia|desde)\s+['"«“](.+?)['"»”]$''', caseSensitive: false);

/// Mete filas de un CSV en una hucha: crea las cuentas y categorías que falten y no repite movimientos
/// que ya estén (misma cuenta, fecha, importe y concepto).
class CsvImporter {
  final Repository repo;
  CsvImporter(this.repo);
  AppDatabase get db => repo.db;

  /// [jarId] null = hucha nueva llamada [newJarName]. Sin columna de cuenta, todo va a [accountId]
  /// (o a una cuenta nueva [newAccountName]). [transfersFromCategory]: interpretar «To 'X'»/«From 'X'» (Monefy).
  Future<CsvImportResult> run(
    List<CsvRow> rows, {
    String? jarId,
    String newJarName = 'CSV',
    String? accountId,
    String newAccountName = 'CSV',
    required String locale,
    String baseCurrency = 'EUR',
    bool transfersFromCategory = false,
    Map<String, (double, String)> openings = const {},
  }) async {
    final jar = jarId ?? await repo.createJar(newJarName, locale: locale, currency: baseCurrency, seed: false);
    if (jarId == null) await repo.ensureSections(jar, locale);
    final base = (await (db.select(db.jars)..where((j) => j.id.equals(jar))).getSingle()).baseCurrency;

    // Cuentas existentes por nombre.
    final accounts = <String, Account>{
      for (final a in await (db.select(db.accounts)..where((a) => a.jarId.equals(jar) & a.deletedAt.isNull())).get()) a.name.toLowerCase(): a,
    };
    var newAccounts = 0;
    final touched = <String>[];
    Future<Account> account(String name, String currency) async {
      final key = name.toLowerCase();
      final found = accounts[key];
      if (found != null) {
        if (!touched.contains(found.id)) touched.add(found.id);
        return found;
      }
      final id = await repo.createAccount(jarId: jar, name: name, group: 'available', currency: currency.isEmpty ? base : currency, locale: locale);
      newAccounts++;
      touched.add(id);
      return accounts[key] = await (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
    }

    Account? fixed;
    if (accountId != null) {
      fixed = await (db.select(db.accounts)..where((a) => a.id.equals(accountId))).getSingle();
      touched.add(fixed.id);
    }

    // Categorías existentes: (tipo, padre, nombre) → id.
    final cats = <String, String>{};
    for (final c in await (db.select(db.categories)..where((c) => c.jarId.equals(jar) & c.deletedAt.isNull() & c.systemKey.isNull())).get()) {
      cats['${c.kind}|${c.parentId ?? ''}|${c.name.toLowerCase()}'] = c.id;
    }
    var newCategories = 0;
    var color = 0;
    Future<String> category(String kind, String name, String sub) async {
      var root = name.trim(), child = sub.trim();
      // «Padre > Hijo» o «Padre: Hijo» en una sola columna.
      if (child.isEmpty) {
        final m = RegExp(r'^(.+?)\s*(?:>|:)\s*(.+)$').firstMatch(root);
        if (m != null) {
          root = m.group(1)!;
          child = m.group(2)!;
        }
      }
      if (root.isEmpty) root = locale == 'en' ? 'Other' : 'Otros';
      final rk = '$kind||${root.toLowerCase()}';
      var rootId = cats[rk];
      if (rootId == null) {
        rootId = await repo.createCategory(jarId: jar, kind: kind, name: root, icon: guessIcon(root, kind), color: color++ % 6);
        cats[rk] = rootId;
        newCategories++;
      }
      if (child.isEmpty) return rootId;
      final ck = '$kind|$rootId|${child.toLowerCase()}';
      var childId = cats[ck];
      if (childId == null) {
        childId = await repo.createCategory(jarId: jar, kind: kind, name: child, parentId: rootId, icon: guessIcon(child, kind, fallback: guessIcon(root, kind)));
        cats[ck] = childId;
        newCategories++;
      }
      return childId;
    }

    // Movimientos que ya hay (para no duplicar): cuenta|fecha|importe|concepto → cuántos.
    final existing = <String, int>{};
    final rowsDb = await db.customSelect(
      '''
      SELECT l.account_id AS a, t.date AS d, l.amount_minor AS v, t.note AS n FROM transaction_lines l
      JOIN transactions t ON t.id = l.transaction_id
      WHERE t.jar_id = ? AND t.deleted_at IS NULL AND l.deleted_at IS NULL AND l.account_id IS NOT NULL
      ''',
      variables: [Variable.withString(jar)],
    ).get();
    String key(String acc, String date, int v, String note) => '$acc|$date|$v|${note.trim().toLowerCase()}';
    for (final r in rowsDb) {
      final k = key(r.read<String>('a'), r.read<String>('d'), r.read<int>('v'), r.read<String>('n'));
      existing[k] = (existing[k] ?? 0) + 1;
    }
    bool isDuplicate(String k) {
      final c = existing[k] ?? 0;
      if (c == 0) return false;
      existing[k] = c - 1;
      return true;
    }

    var imported = 0, transfers = 0, duplicates = 0, invalid = 0;
    final valid = rows.where((r) => r.isValid).toList();
    invalid = rows.length - valid.length;

    // Transferencias de Monefy: se importan las de salida («To 'X'»); las de entrada solo si falta su pareja.
    final outgoing = <String>{};
    if (transfersFromCategory) {
      for (final r in valid) {
        final m = _transferRe.firstMatch(r.category);
        if (m != null && r.amount! < 0) outgoing.add('${dateKey(r.date!)}|${(r.amount!.abs() * 100).round()}|${r.account.toLowerCase()}|${m.group(2)!.toLowerCase()}');
      }
    }

    for (final r in valid) {
      final date = dateKey(r.date!);
      if (transfersFromCategory) {
        final m = _transferRe.firstMatch(r.category);
        if (m != null) {
          final other = m.group(2)!;
          final cents = (r.amount!.abs() * 100).round();
          final out = r.amount! < 0;
          if (!out && outgoing.contains('$date|$cents|${other.toLowerCase()}|${r.account.toLowerCase()}')) continue; // pareja de una ya importada
          final from = await account(out ? r.account : other, r.currency);
          final to = await account(out ? other : r.account, r.currency);
          final minor = Money.fromDecimal(r.amount!.abs(), from.currency);
          if (isDuplicate(key(from.id, date, -minor, r.note))) {
            duplicates++;
            continue;
          }
          await repo.addTransfer(jarId: jar, fromAccountId: from.id, toAccountId: to.id, amountMinor: minor, currency: from.currency,
              toCurrency: to.currency, date: date, note: r.note);
          transfers++;
          continue;
        }
      }
      final acc = r.account.isNotEmpty ? await account(r.account, r.currency) : (fixed ??= await account(newAccountName, r.currency));
      if (!touched.contains(acc.id)) touched.add(acc.id);
      final kind = r.amount! < 0 ? 'expense' : 'income';
      final minor = Money.fromDecimal(r.amount!.abs(), acc.currency);
      if (isDuplicate(key(acc.id, date, kind == 'expense' ? -minor : minor, r.note))) {
        duplicates++;
        continue;
      }
      final cat = await category(kind, r.category, r.subcategory);
      await repo.addIncomeExpense(jarId: jar, kind: kind, accountId: acc.id, currency: acc.currency, split: [(cat, minor)], date: date, note: r.note);
      imported++;
    }
    // Saldos iniciales (copia de Monefy): van al saldo inicial de cada cuenta, en la fecha de su primer movimiento.
    // Las cuentas sin movimientos también se crean.
    for (final e in openings.entries) {
      if (e.key.isEmpty) continue;
      final acc = await account(e.key, e.value.$2);
      final minor = Money.fromDecimal(e.value.$1, acc.currency);
      // Se fija (no se suma): importar la misma copia otra vez no lo duplica.
      final current = await db.customSelect(
        '''
        SELECT COALESCE(SUM(l.amount_minor), 0) AS v FROM transaction_lines l JOIN transactions t ON t.id = l.transaction_id
        WHERE l.account_id = ? AND t.kind = 'opening' AND t.deleted_at IS NULL AND l.deleted_at IS NULL
        ''',
        variables: [Variable.withString(acc.id)],
      ).getSingle();
      final diff = minor - current.read<int>('v');
      if (diff != 0) await repo.adjustOpening(jarId: jar, accountId: acc.id, diff: diff, currency: acc.currency);
    }
    return CsvImportResult(
      jarId: jar,
      imported: imported,
      transfers: transfers,
      duplicates: duplicates,
      invalid: invalid,
      invalidRows: rows.where((r) => !r.isValid).take(5).toList(),
      accountIds: touched,
      newAccounts: newAccounts,
      newCategories: newCategories,
    );
  }
}

/// Lectura de un CSV exportado por Monefy (fecha, cuenta, categoría, importe, moneda, …, descripción).
/// Devuelve null si no lo parece.
(CsvTable, CsvMapping)? monefyMapping(String text) {
  final t = parseCsv(text);
  if (t.rows.length < 2) return null;
  final h = t.rows.first.map((c) => c.toLowerCase().trim()).toList();
  int idx(List<String> names) => h.indexWhere((c) => names.contains(c));
  final date = idx(['date', 'fecha']);
  final account = idx(['account', 'cuenta']);
  final category = idx(['category', 'categoría', 'categoria']);
  final amount = idx(['amount', 'importe', 'cantidad', 'suma']);
  if (date < 0 || amount < 0 || category < 0) return null;
  final currency = idx(['currency', 'moneda', 'divisa']);
  final note = idx(['description', 'descripción', 'descripcion', 'note', 'nota']);
  final roles = List<ColumnRole>.filled(t.columns, ColumnRole.ignore);
  roles[date] = ColumnRole.date;
  roles[amount] = ColumnRole.amount;
  roles[category] = ColumnRole.category;
  if (account >= 0) roles[account] = ColumnRole.account;
  if (currency >= 0) roles[currency] = ColumnRole.currency;
  if (note >= 0) roles[note] = ColumnRole.note;
  List<String> col(int i) => [for (final r in t.rows.skip(1)) if (i < r.length) r[i]];
  return (
    t,
    CsvMapping(
      hasHeader: true,
      roles: roles,
      dateFormat: detectDateFormat(col(date)) ?? dateFormats.first,
      decimalComma: detectDecimalComma(col(amount)),
    ),
  );
}

/// Lectura de un CSV de Bluecoins (exportación o plantilla de importación):
/// Type · Date · Item or Payee · Amount · Currency · Parent Category · Category · Account Type · Account · Notes …
/// Las cabeceras pueden venir numeradas («(1)Type»). Las transferencias vienen en dos filas (salida y entrada):
/// se dejan como una fila de salida «To 'Cuenta'» para que el importador las empareje igual que en Monefy.
List<CsvRow>? bluecoinsRows(String text) {
  final t = parseCsv(text);
  if (t.rows.length < 2) return null;
  final h = t.rows.first.map((c) => c.replaceAll(RegExp(r'^\(\d+\)\s*'), '').toLowerCase().trim()).toList();
  int idx(List<String> names) => h.indexWhere((c) => names.contains(c));
  final type = idx(['type', 'tipo']);
  final date = idx(['date', 'fecha']);
  final amount = idx(['amount', 'importe', 'cantidad']);
  final title = idx(['item or payee', 'title', 'item', 'payee', 'título', 'concepto']);
  final parent = idx(['parent category', 'category group', 'categoría principal', 'grupo de categorías']);
  final category = idx(['category', 'categoría', 'categoria']);
  final account = idx(['account', 'cuenta']);
  final currency = idx(['currency', 'moneda']);
  final notes = idx(['notes', 'notas', 'note']);
  if (type < 0 || date < 0 || amount < 0 || account < 0) return null;
  String cell(List<String> r, int i) => i >= 0 && i < r.length ? r[i].trim() : '';
  final body = t.rows.skip(1).toList();
  final fmt = detectDateFormat(body.map((r) => cell(r, date))) ?? 'yyyy-MM-dd';
  final comma = detectDecimalComma(body.map((r) => cell(r, amount)));
  String kindOf(String v) {
    final x = v.toLowerCase();
    if (x.startsWith('t')) return 'transfer';
    if (x.startsWith('i')) return 'income';
    return 'expense'; // e, expense, gasto
  }

  final out = <CsvRow>[];
  final pendingIn = <int>{}; // filas de entrada de transferencias ya emparejadas
  for (var n = 0; n < body.length; n++) {
    if (pendingIn.contains(n)) continue;
    final r = body[n];
    final kind = kindOf(cell(r, type));
    final d = parseDate(cell(r, date), fmt);
    var a = parseAmount(cell(r, amount), decimalComma: comma);
    final note = [cell(r, title), cell(r, notes)].where((x) => x.isNotEmpty).join(' · ');
    if (kind == 'transfer' && a != null) {
      // Busca la otra mitad: misma fecha, mismo importe con el signo contrario, otra cuenta.
      int? other;
      for (var m = 0; m < body.length; m++) {
        if (m == n || pendingIn.contains(m) || kindOf(cell(body[m], type)) != 'transfer') continue;
        final b = parseAmount(cell(body[m], amount), decimalComma: comma);
        if (b != null && (b + a).abs() < 0.005 && cell(body[m], date) == cell(r, date) && cell(body[m], account) != cell(r, account)) {
          other = m;
          break;
        }
      }
      if (other != null) {
        pendingIn.add(other);
        final outRow = a < 0 ? r : body[other];
        final inRow = a < 0 ? body[other] : r;
        out.add(CsvRow(
          line: n + 2,
          date: d,
          amount: -a.abs(),
          note: note,
          category: "To '${cell(inRow, account)}'",
          account: cell(outRow, account),
          currency: cell(outRow, currency).toUpperCase(),
        ));
        continue;
      }
    }
    if (a != null && kind != 'transfer') a = kind == 'expense' ? -a.abs() : a.abs();
    out.add(CsvRow(
      line: n + 2,
      date: d,
      amount: a,
      note: note,
      category: parent >= 0 ? cell(r, parent) : cell(r, category),
      subcategory: parent >= 0 ? cell(r, category) : '',
      account: cell(r, account),
      currency: cell(r, currency).toUpperCase(),
      raw: r.join(' · '),
    ));
  }
  return out;
}
