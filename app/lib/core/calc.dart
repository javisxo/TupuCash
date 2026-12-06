/// Calculadora del teclado de importe: `12,5+3×2` → 18,50.
///
/// Trabaja en céntimos enteros para no arrastrar errores de coma flotante en sumas y restas.
/// Operadores: + − × ÷ (con prioridad de × ÷). Separador decimal: coma.
class AmountExpression {
  static const ops = '+−×÷';
  final String text;

  /// Decimales que se pueden escribir: 2 para dinero; más para participaciones o cripto (0,00012345 BTC).
  final int decimals;

  const AmountExpression([this.text = '0', this.decimals = 2]);

  bool get hasOperator => text.length > 1 && text.substring(1).split('').any(ops.contains);

  String get _lastNumber => text.split(RegExp('[+−×÷]')).last;

  AmountExpression press(String key) {
    var e = text;
    bool isOp(String c) => ops.contains(c);
    if (key == '⌫') {
      e = e.length > 1 ? e.substring(0, e.length - 1) : '0';
    } else if (isOp(key)) {
      e = isOp(e[e.length - 1]) ? e.substring(0, e.length - 1) + key : e + key;
    } else if (key == ',') {
      final last = _lastNumber;
      if (!last.contains(',')) e = e + (last.isEmpty ? '0,' : ',');
    } else {
      final last = _lastNumber;
      final dec = last.contains(',') ? last.split(',')[1] : null;
      if (dec != null && dec.length >= decimals) return this;
      if (last.replaceAll(',', '').length >= 9 + (decimals - 2)) return this;
      e = e == '0' ? key : e + key;
    }
    return AmountExpression(e, decimals);
  }

  /// Con [decimals] distinto: conserva lo escrito (recortando decimales de más).
  AmountExpression withDecimals(int d) => AmountExpression(d >= decimals ? text : text.replaceAllMapped(RegExp(',(\\d+)'), (m) => ',${m[1]!.substring(0, m[1]!.length.clamp(0, d))}'), d);

  /// Resultado como número (sin redondear a céntimos), para participaciones.
  double get value {
    final parts = text.split(RegExp('([+−×÷])'));
    final opsFound = RegExp('[+−×÷]').allMatches(text).map((m) => m.group(0)!).toList();
    double n(String s) => double.tryParse(s.replaceAll(',', '.')) ?? 0;
    final terms = <double>[];
    final addOps = <String>[];
    var acc = n(parts[0]);
    for (var i = 0; i < opsFound.length; i++) {
      if (i + 1 >= parts.length || parts[i + 1].isEmpty) break;
      final v = n(parts[i + 1]);
      switch (opsFound[i]) {
        case '×':
          acc *= v;
        case '÷':
          acc = v == 0 ? acc : acc / v;
        default:
          terms.add(acc);
          addOps.add(opsFound[i]);
          acc = v;
      }
    }
    terms.add(acc);
    var r = terms[0];
    for (var i = 0; i < addOps.length; i++) {
      r = addOps[i] == '+' ? r + terms[i + 1] : r - terms[i + 1];
    }
    return r < 0 ? 0 : r;
  }

  /// Resultado en céntimos (2 decimales). Nunca negativo: un gasto se apunta en positivo.
  int get cents {
    final parts = text.split(RegExp('([+−×÷])'));
    final opsFound = RegExp('[+−×÷]').allMatches(text).map((m) => m.group(0)!).toList();
    if (parts.isEmpty) return 0;
    double n(String s) => double.tryParse(s.replaceAll(',', '.')) ?? 0;

    final terms = <double>[];
    final addOps = <String>[];
    var acc = n(parts[0]);
    for (var i = 0; i < opsFound.length; i++) {
      if (i + 1 >= parts.length || parts[i + 1].isEmpty) break;
      final v = n(parts[i + 1]);
      switch (opsFound[i]) {
        case '×':
          acc *= v;
        case '÷':
          acc = v == 0 ? acc : acc / v;
        default:
          terms.add(acc);
          addOps.add(opsFound[i]);
          acc = v;
      }
    }
    terms.add(acc);
    var r = (terms[0] * 100).round();
    for (var i = 0; i < addOps.length; i++) {
      final t = (terms[i + 1] * 100).round();
      r = addOps[i] == '+' ? r + t : r - t;
    }
    return r < 0 ? 0 : r;
  }
}
