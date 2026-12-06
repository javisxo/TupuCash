import 'csv.dart';

/// Extracto OFX/QFX (el que dan muchos bancos): movimientos de una cuenta.
/// Funciona con el formato SGML antiguo (etiquetas sin cerrar) y con el XML.
class BankFile {
  final String? accountName;
  final String? currency;
  final List<CsvRow> rows;
  const BankFile(this.accountName, this.currency, this.rows);
}

BankFile? ofxRows(String text) {
  if (!text.contains('<STMTTRN>') && !text.toUpperCase().contains('<STMTTRN>')) return null;
  final up = text.replaceAll('\r', '');
  String? tag(String block, String name) {
    final m = RegExp('<$name>([^<\\n]*)', caseSensitive: false).firstMatch(block);
    final v = m?.group(1)?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  final acct = tag(up, 'ACCTID');
  final cur = tag(up, 'CURDEF');
  final rows = <CsvRow>[];
  var line = 0;
  for (final m in RegExp(r'<STMTTRN>(.*?)(</STMTTRN>|(?=<STMTTRN>)|</BANKTRANLIST>)', caseSensitive: false, dotAll: true).allMatches(up)) {
    final b = m.group(1)!;
    line++;
    final d = tag(b, 'DTPOSTED') ?? tag(b, 'DTUSER');
    DateTime? date;
    if (d != null && d.length >= 8) {
      date = DateTime.tryParse('${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6, 8)}');
    }
    final amount = parseAmount(tag(b, 'TRNAMT') ?? '', decimalComma: (tag(b, 'TRNAMT') ?? '').contains(',') && !(tag(b, 'TRNAMT') ?? '').contains('.'));
    final name = tag(b, 'NAME') ?? tag(b, 'PAYEE') ?? '';
    final memo = tag(b, 'MEMO') ?? '';
    rows.add(CsvRow(
      line: line,
      date: date,
      amount: amount,
      note: [name, memo].where((x) => x.isNotEmpty).toSet().join(' · '),
      currency: (cur ?? '').toUpperCase(),
      raw: b.replaceAll(RegExp(r'\s+'), ' ').trim(),
    ));
  }
  return rows.isEmpty ? null : BankFile(acct, cur?.toUpperCase(), rows);
}

/// QIF (Quicken): bloques con D (fecha), T/U (importe), P (beneficiario), M (nota) y L (categoría, «Padre:Hija»;
/// entre corchetes es una transferencia), separados por «^».
BankFile? qifRows(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  if (!lines.any((l) => l.startsWith('!Type:') || l.startsWith('!type:')) && !lines.any((l) => l.trim() == '^')) return null;
  final raw = <Map<String, String>>[];
  var cur = <String, String>{};
  for (final l in lines) {
    if (l.isEmpty || l.startsWith('!')) continue;
    if (l.trim() == '^') {
      if (cur.isNotEmpty) raw.add(cur);
      cur = {};
      continue;
    }
    final k = l[0];
    final v = l.substring(1).trim();
    if (k == 'S' || k == r'$' || k == 'E') continue; // repartos: se toma la categoría principal
    cur.putIfAbsent(k, () => v);
  }
  if (cur.isNotEmpty) raw.add(cur);
  if (raw.isEmpty) return null;
  String norm(String d) => d.replaceAll("'", '/').replaceAll(' ', '');
  // QIF suele venir en formato de EE. UU. (mes/día): si ninguna fecha lo descarta, se usa ese.
  final ds = raw.map((r) => norm(r['D'] ?? '')).where((d) => d.split('/').length == 3).toList();
  final dayFirst = ds.any((d) => (int.tryParse(d.split('/')[0]) ?? 0) > 12);
  final slashYear = ds.isNotEmpty && ds.first.split('/')[2].length == 2 ? 'yy' : 'yyyy';
  final fmt = ds.isEmpty ? (detectDateFormat(raw.map((r) => norm(r['D'] ?? ''))) ?? 'yyyy-MM-dd') : (dayFirst ? 'dd/MM/$slashYear' : 'MM/dd/$slashYear');
  final comma = detectDecimalComma(raw.map((r) => r['T'] ?? r['U'] ?? ''));
  final rows = <CsvRow>[];
  for (var i = 0; i < raw.length; i++) {
    final r = raw[i];
    final cat = r['L'] ?? '';
    final transfer = cat.startsWith('[') && cat.endsWith(']');
    final parts = transfer ? const <String>[] : cat.split(':');
    final amount = parseAmount(r['T'] ?? r['U'] ?? '', decimalComma: comma);
    rows.add(CsvRow(
      line: i + 1,
      date: parseDate(norm(r['D'] ?? ''), fmt),
      amount: amount,
      note: [r['P'] ?? '', r['M'] ?? ''].where((x) => x.isNotEmpty).toSet().join(' · '),
      category: transfer ? (amount != null && amount < 0 ? "To '${cat.substring(1, cat.length - 1)}'" : "From '${cat.substring(1, cat.length - 1)}'") : (parts.isEmpty ? '' : parts.first),
      subcategory: parts.length > 1 ? parts.sublist(1).join(':') : '',
      raw: r.entries.map((e) => '${e.key}${e.value}').join(' · '),
    ));
  }
  return BankFile(null, null, rows);
}

/// Exportación CSV de Firefly III: tipo (Withdrawal/Deposit/Transfer…), importe, moneda, descripción, fecha, cuentas
/// origen y destino, categoría y notas. Las transferencias quedan como «To 'Cuenta'» (como en Monefy).
List<CsvRow>? fireflyRows(String text) {
  final t = parseCsv(text);
  if (t.rows.length < 2) return null;
  final h = t.rows.first.map((c) => c.toLowerCase().trim()).toList();
  int idx(String n) => h.indexOf(n);
  final type = idx('type'), amount = idx('amount'), date = idx('date'), src = idx('source_name'), dst = idx('destination_name');
  if (type < 0 || amount < 0 || date < 0 || src < 0 || dst < 0) return null;
  final cur = idx('currency_code'), desc = idx('description'), cat = idx('category'), notes = idx('notes');
  String cell(List<String> r, int i) => i >= 0 && i < r.length ? r[i].trim() : '';
  final out = <CsvRow>[];
  var line = 1;
  for (final r in t.rows.skip(1)) {
    line++;
    final ty = cell(r, type).toLowerCase();
    final a = parseAmount(cell(r, amount), decimalComma: false)?.abs();
    final d = DateTime.tryParse(cell(r, date).replaceFirst(' ', 'T'));
    final note = [cell(r, desc), cell(r, notes)].where((x) => x.isNotEmpty).join(' · ');
    final currency = cell(r, cur).toUpperCase();
    final raw = r.join(' · ');
    switch (ty) {
      case 'withdrawal':
        out.add(CsvRow(line: line, date: d, amount: a == null ? null : -a, note: note, category: cell(r, cat), account: cell(r, src), currency: currency, raw: raw));
      case 'deposit':
        out.add(CsvRow(line: line, date: d, amount: a, note: note, category: cell(r, cat), account: cell(r, dst), currency: currency, raw: raw));
      case 'transfer':
        out.add(CsvRow(line: line, date: d, amount: a == null ? null : -a, note: note, category: "To '${cell(r, dst)}'", account: cell(r, src), currency: currency, raw: raw));
      case 'opening balance':
        final asset = cell(r, dst).isNotEmpty && !cell(r, dst).toLowerCase().contains('initial') ? cell(r, dst) : cell(r, src);
        out.add(CsvRow(line: line, date: d, amount: a, note: note, category: cell(r, cat), account: asset, currency: currency, raw: raw));
      default:
        out.add(CsvRow(line: line, date: d, amount: a == null ? null : -a, note: note, category: cell(r, cat), account: cell(r, src), currency: currency, raw: raw));
    }
  }
  return out;
}
