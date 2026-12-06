import 'dart:convert';

/// Lectura de CSV y conversión de sus filas en movimientos (importador genérico y Monefy).
///
/// Tolerante con lo que exportan bancos y apps: separador `;`, `,`, tabulador o `|`; comillas;
/// BOM; UTF-8 o Latin-1; decimales con coma o punto; fechas en varios formatos.

class CsvTable {
  final String delimiter;
  final List<List<String>> rows;
  const CsvTable(this.delimiter, this.rows);

  int get columns => rows.fold(0, (m, r) => r.length > m ? r.length : m);
}

/// Texto de un fichero: UTF-8 si es válido; si no, Latin-1 (Excel en español suele guardar así).
String decodeCsvBytes(List<int> bytes) {
  var b = bytes;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) b = b.sublist(3);
  try {
    return utf8.decode(b);
  } on FormatException {
    return latin1.decode(b);
  }
}

/// Separador más probable: el que aparece el mismo número de veces (y más de cero) en más líneas.
String detectDelimiter(String text) {
  final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).take(20).toList();
  var best = ',';
  var bestScore = -1;
  for (final d in const [';', ',', '\t', '|']) {
    final counts = lines.map((l) => _splitLine(l, d).length - 1).toList();
    if (counts.isEmpty || counts.first == 0) continue;
    final same = counts.where((c) => c == counts.first).length;
    final score = same * 100 + counts.first;
    if (score > bestScore) {
      bestScore = score;
      best = d;
    }
  }
  return best;
}

List<String> _splitLine(String line, String d) => parseCsv(line, delimiter: d).rows.firstOrNull ?? const [];

/// Analiza el CSV completo (comillas dobles, saltos de línea dentro de comillas, `""` escapado).
CsvTable parseCsv(String text, {String? delimiter}) {
  final d = delimiter ?? detectDelimiter(text);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var i = 0;
  if (text.startsWith('﻿')) i = 1;
  void endCell() {
    row.add(cell.toString().trim());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (row.any((c) => c.isNotEmpty)) rows.add(row);
    row = <String>[];
  }

  while (i < text.length) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"' && cell.toString().trim().isEmpty) {
      quoted = true;
      cell.clear();
    } else if (ch == d) {
      endCell();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endRow();
    } else {
      cell.write(ch);
    }
    i++;
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return CsvTable(d, rows);
}

// ───────────── Importes ─────────────

/// Importe en unidades decimales. Acepta `1.234,56`, `1,234.56`, `-12,5`, `12,50 €`, `(12.50)`, `+5`.
/// [decimalComma]: null = deducirlo del propio texto.
double? parseAmount(String raw, {bool? decimalComma}) {
  var t = raw.trim();
  if (t.isEmpty) return null;
  var negative = false;
  if (t.startsWith('(') && t.endsWith(')')) {
    negative = true;
    t = t.substring(1, t.length - 1);
  }
  t = t.replaceAll(RegExp(r'[^\d,.\-+]'), '');
  if (t.endsWith('-')) {
    negative = true;
    t = t.substring(0, t.length - 1);
  }
  if (t.startsWith('-')) {
    negative = !negative;
    t = t.substring(1);
  } else if (t.startsWith('+')) {
    t = t.substring(1);
  }
  if (t.isEmpty || !RegExp(r'\d').hasMatch(t)) return null;
  // El mismo separador para miles y decimales (Monefy en español: «1.210.11» = 1210,11): si hay varios y el último
  // grupo tiene 1 o 2 cifras, ese es el decimal y los demás son de miles.
  for (final sep in const ['.', ',']) {
    final parts = t.split(sep);
    if (parts.length > 2 && !t.contains(sep == '.' ? ',' : '.') && parts.last.length <= 2 && parts.skip(1).take(parts.length - 2).every((g) => g.length == 3)) {
      final v = double.tryParse('${parts.take(parts.length - 1).join()}.${parts.last}');
      if (v == null) return null;
      return negative ? -v : v;
    }
    // Varios separadores iguales con grupos de 3 cifras: todos son de miles («1.234.567»).
    if (parts.length > 2 && !t.contains(sep == '.' ? ',' : '.') && parts.skip(1).every((g) => g.length == 3)) {
      final v = double.tryParse(parts.join());
      if (v == null) return null;
      return negative ? -v : v;
    }
  }
  final comma = decimalComma ?? _looksDecimalComma(t);
  t = comma ? t.replaceAll('.', '').replaceAll(',', '.') : t.replaceAll(',', '');
  final v = double.tryParse(t);
  if (v == null) return null;
  return negative ? -v : v;
}

bool _looksDecimalComma(String t) {
  final lastComma = t.lastIndexOf(','), lastDot = t.lastIndexOf('.');
  if (lastComma == -1) return false;
  if (lastDot != -1) return lastComma > lastDot; // 1.234,56 frente a 1,234.56
  // Solo comas: «12,50» es decimal; «1,234» o «1,234,567» son miles.
  if (t.indexOf(',') != lastComma) return false;
  return t.length - lastComma - 1 != 3;
}

/// Decimales con coma según la mayoría de los valores de una columna.
bool detectDecimalComma(Iterable<String> values) {
  var comma = 0, dot = 0;
  for (final v in values) {
    final t = v.replaceAll(RegExp(r'[^\d,.]'), '');
    final lc = t.lastIndexOf(','), ld = t.lastIndexOf('.');
    if (lc == -1 && ld == -1) continue;
    if (lc > ld && t.length - lc - 1 != 3) comma++;
    if (ld > lc && t.length - ld - 1 != 3) dot++;
  }
  return comma >= dot && comma > 0;
}

// ───────────── Fechas ─────────────

/// Formatos de fecha admitidos (orden de preferencia: los españoles primero).
const dateFormats = ['dd/MM/yyyy', 'yyyy-MM-dd', 'MM/dd/yyyy', 'dd-MM-yyyy', 'dd.MM.yyyy', 'yyyy/MM/dd', 'dd/MM/yy'];

/// Fecha de [raw] con [format]. Ignora la hora si la hay (`2026-12-04 10:31`, `2026-12-04T10:31:00`).
DateTime? parseDate(String raw, String format) {
  final t = raw.trim().split(RegExp(r'[ T]')).first;
  final sep = format.contains('/') ? '/' : (format.contains('.') ? '.' : '-');
  final parts = t.split(sep);
  final fp = format.split(sep);
  if (parts.length != 3 || fp.length != 3) return null;
  int? y, m, d;
  for (var i = 0; i < 3; i++) {
    final v = int.tryParse(parts[i]);
    if (v == null) return null;
    switch (fp[i][0]) {
      case 'y':
        y = fp[i].length == 2 || parts[i].length == 2 ? 2000 + v % 100 : v;
      case 'M':
        m = v;
      case 'd':
        d = v;
    }
  }
  if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1 || d > 31) return null;
  final dt = DateTime(y, m, d);
  if (dt.month != m || dt.day != d) return null; // 31/02 y similares
  return dt;
}

/// Primer formato que interpreta todos los valores; entre dd/MM y MM/dd gana el que no falle.
String? detectDateFormat(Iterable<String> values) {
  final sample = values.where((v) => v.trim().isNotEmpty).take(200).toList();
  if (sample.isEmpty) return null;
  for (final f in dateFormats) {
    if (sample.every((v) => parseDate(v, f) != null)) return f;
  }
  return null;
}

// ───────────── Columnas ─────────────

enum ColumnRole { ignore, date, amount, debit, credit, note, category, subcategory, account, currency }

/// Papel probable de una columna por su cabecera.
ColumnRole guessRole(String header) {
  final h = header.toLowerCase().trim();
  bool has(List<String> w) => w.any(h.contains);
  if (has(['subcateg'])) return ColumnRole.subcategory;
  if (has(['fecha', 'date', 'día', 'dia', 'f. valor', 'valor', 'datum'])) return ColumnRole.date;
  if (has(['cargo', 'debe', 'debit', 'débito', 'gasto', 'withdraw', 'salida'])) return ColumnRole.debit;
  if (has(['abono', 'haber', 'credit', 'crédito', 'ingreso', 'deposit', 'entrada'])) return ColumnRole.credit;
  if (has(['saldo', 'balance'])) return ColumnRole.ignore;
  if (has(['importe', 'amount', 'cantidad', 'monto', 'valor', 'betrag', 'sum'])) return ColumnRole.amount;
  if (has(['concepto', 'descrip', 'note', 'nota', 'memo', 'detalle', 'payee', 'beneficiario', 'comentario', 'description', 'texto'])) {
    return ColumnRole.note;
  }
  if (has(['categor'])) return ColumnRole.category;
  if (has(['cuenta', 'account', 'wallet', 'tarjeta'])) return ColumnRole.account;
  if (has(['moneda', 'currency', 'divisa'])) return ColumnRole.currency;
  return ColumnRole.ignore;
}

/// Cómo leer un CSV concreto. Se puede guardar con nombre para reutilizarlo.
class CsvMapping {
  final bool hasHeader;
  final List<ColumnRole> roles;
  final String dateFormat;
  final bool decimalComma;
  final bool invertSign; // algunos bancos dan los gastos en positivo

  const CsvMapping({required this.hasHeader, required this.roles, required this.dateFormat, required this.decimalComma, this.invertSign = false});

  CsvMapping copyWith({bool? hasHeader, List<ColumnRole>? roles, String? dateFormat, bool? decimalComma, bool? invertSign}) => CsvMapping(
        hasHeader: hasHeader ?? this.hasHeader,
        roles: roles ?? this.roles,
        dateFormat: dateFormat ?? this.dateFormat,
        decimalComma: decimalComma ?? this.decimalComma,
        invertSign: invertSign ?? this.invertSign,
      );

  Map<String, dynamic> toJson() => {
        'header': hasHeader,
        'roles': roles.map((r) => r.name).toList(),
        'date': dateFormat,
        'comma': decimalComma,
        'invert': invertSign,
      };

  static CsvMapping fromJson(Map<String, dynamic> j) => CsvMapping(
        hasHeader: j['header'] as bool? ?? true,
        roles: [for (final r in (j['roles'] as List? ?? const [])) ColumnRole.values.firstWhere((x) => x.name == r, orElse: () => ColumnRole.ignore)],
        dateFormat: j['date'] as String? ?? dateFormats.first,
        decimalComma: j['comma'] as bool? ?? true,
        invertSign: j['invert'] as bool? ?? false,
      );

  /// Hay lo mínimo para importar: fecha e importe (o cargo/abono).
  bool get isUsable =>
      roles.contains(ColumnRole.date) && (roles.contains(ColumnRole.amount) || roles.contains(ColumnRole.debit) || roles.contains(ColumnRole.credit));
}

/// Una propuesta de lectura a partir del propio fichero.
CsvMapping guessMapping(CsvTable t) {
  final n = t.columns;
  final first = t.rows.isEmpty ? const <String>[] : t.rows.first;
  // Hay cabecera si la primera fila no tiene ni fechas ni importes y la segunda sí.
  final headerLike = first.isNotEmpty &&
      first.every((c) => parseAmount(c) == null && dateFormats.every((f) => parseDate(c, f) == null));
  final hasHeader = headerLike && t.rows.length > 1;
  final body = hasHeader ? t.rows.skip(1).toList() : t.rows;
  List<String> col(int i) => [for (final r in body) if (i < r.length) r[i]];

  var roles = List<ColumnRole>.filled(n, ColumnRole.ignore);
  if (hasHeader) {
    roles = [for (var i = 0; i < n; i++) i < first.length ? guessRole(first[i]) : ColumnRole.ignore];
  }
  // Sin cabecera (o sin pistas): la primera columna de fechas y la primera numérica.
  if (!roles.contains(ColumnRole.date)) {
    for (var i = 0; i < n; i++) {
      if (roles[i] == ColumnRole.ignore && detectDateFormat(col(i)) != null) {
        roles[i] = ColumnRole.date;
        break;
      }
    }
  }
  if (!roles.contains(ColumnRole.amount) && !roles.contains(ColumnRole.debit) && !roles.contains(ColumnRole.credit)) {
    for (var i = 0; i < n; i++) {
      final vals = col(i).where((v) => v.isNotEmpty).toList();
      if (roles[i] == ColumnRole.ignore && vals.isNotEmpty && vals.every((v) => parseAmount(v) != null)) {
        roles[i] = ColumnRole.amount;
        break;
      }
    }
  }
  if (!roles.contains(ColumnRole.note)) {
    // La columna de texto más larga suele ser el concepto.
    var best = -1, bestLen = 0;
    for (var i = 0; i < n; i++) {
      if (roles[i] != ColumnRole.ignore) continue;
      final vals = col(i);
      if (vals.isEmpty || vals.every((v) => parseAmount(v) != null)) continue;
      final len = vals.fold(0, (a, v) => a + v.length);
      if (len > bestLen) {
        bestLen = len;
        best = i;
      }
    }
    if (best >= 0) roles[best] = ColumnRole.note;
  }
  final dateCol = roles.indexOf(ColumnRole.date);
  final amountCols = [for (var i = 0; i < n; i++) if (const [ColumnRole.amount, ColumnRole.debit, ColumnRole.credit].contains(roles[i])) i];
  return CsvMapping(
    hasHeader: hasHeader,
    roles: roles,
    dateFormat: (dateCol >= 0 ? detectDateFormat(col(dateCol)) : null) ?? dateFormats.first,
    decimalComma: detectDecimalComma([for (final i in amountCols) ...col(i)]),
  );
}

/// Una fila ya interpretada. [amount] con signo: negativo = gasto.
class CsvRow {
  final int line; // número de línea en el fichero (para mensajes)
  final DateTime? date;
  final double? amount;
  final String note;
  final String category;
  final String subcategory;
  final String account;
  final String currency;

  /// La fila tal cual venía (para enseñar las que no se han podido leer).
  final String raw;
  const CsvRow({required this.line, this.date, this.amount, this.note = '', this.category = '', this.subcategory = '', this.account = '', this.currency = '', this.raw = ''});

  bool get isValid => date != null && amount != null && amount != 0;
}

List<CsvRow> applyMapping(CsvTable t, CsvMapping m) {
  final out = <CsvRow>[];
  final body = m.hasHeader ? t.rows.skip(1) : t.rows;
  var line = m.hasHeader ? 1 : 0;
  for (final r in body) {
    line++;
    String get(ColumnRole role) {
      final i = m.roles.indexOf(role);
      return i >= 0 && i < r.length ? r[i] : '';
    }

    DateTime? date;
    final di = m.roles.indexOf(ColumnRole.date);
    if (di >= 0 && di < r.length) date = parseDate(r[di], m.dateFormat);
    double? amount;
    final a = get(ColumnRole.amount);
    if (a.isNotEmpty) {
      amount = parseAmount(a, decimalComma: m.decimalComma);
    } else {
      final debit = parseAmount(get(ColumnRole.debit), decimalComma: m.decimalComma);
      final credit = parseAmount(get(ColumnRole.credit), decimalComma: m.decimalComma);
      if (debit != null && debit != 0) {
        amount = -debit.abs();
      } else if (credit != null) {
        amount = credit.abs();
      }
    }
    if (amount != null && m.invertSign) amount = -amount;
    out.add(CsvRow(
      line: line,
      date: date,
      amount: amount,
      note: get(ColumnRole.note),
      category: get(ColumnRole.category),
      subcategory: get(ColumnRole.subcategory),
      account: get(ColumnRole.account),
      currency: get(ColumnRole.currency).toUpperCase(),
      raw: r.join(' · '),
    ));
  }
  return out;
}

/// Huella de la cabecera para reconocer el mismo tipo de fichero la próxima vez.
String headerSignature(CsvTable t) => t.rows.isEmpty ? '' : '${t.delimiter}|${t.rows.first.map((c) => c.toLowerCase()).join('|')}';
