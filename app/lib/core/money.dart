import 'package:intl/intl.dart';

/// Importes en unidades mínimas (céntimos) como `int`. Nunca `double` para guardar.
///
/// La escala depende de la moneda (EUR 2, JPY 0…). Máximo 8 decimales (ver DATA_MODEL.md).
class Currencies {
  static const Map<String, int> _scale = {
    'EUR': 2, 'USD': 2, 'GBP': 2, 'CHF': 2, 'MXN': 2, 'ARS': 2, 'COP': 2, 'CLP': 0,
    'JPY': 0, 'KRW': 0, 'BTC': 8, 'ETH': 8, 'USDC': 6, 'USDT': 6,
  };
  static const Map<String, String> _symbol = {
    'EUR': '€', 'USD': r'$', 'GBP': '£', 'JPY': '¥', 'CHF': 'CHF', 'BTC': '₿', 'ETH': 'Ξ',
  };

  static int scaleOf(String code) => _scale[code] ?? 2;
  static String symbolOf(String code) => _symbol[code] ?? code;
}

class Money {
  /// Formatea [minor] (unidades mínimas) en [currency] según [locale].
  /// `signed`: antepone + a los positivos.
  /// Modo privado: los importes se muestran como «•••• €» (para enseñar la app sin enseñar lo que tienes).
  static bool hidden = false;
  static String masked(String currency) => '••••\u00A0${Currencies.symbolOf(currency)}';

  static String format(int minor, String currency, {String locale = 'es', bool signed = false}) {
    if (hidden) return masked(currency);
    final scale = Currencies.scaleOf(currency);
    final f = NumberFormat.currency(
      locale: locale,
      symbol: Currencies.symbolOf(currency),
      decimalDigits: scale > 2 ? 2 : scale,
    );
    final value = minor / _pow10(scale);
    final s = f.format(value).replaceAll(' ', ' ');
    if (signed && minor > 0) return '+$s';
    return s;
  }

  /// Formato compacto sin decimales para tarjetas (p. ej. «9.870 €»).
  static String formatShort(int minor, String currency, {String locale = 'es'}) {
    if (hidden) return masked(currency);
    final scale = Currencies.scaleOf(currency);
    final f = NumberFormat.currency(locale: locale, symbol: Currencies.symbolOf(currency), decimalDigits: 0);
    return f.format(minor / _pow10(scale)).replaceAll(' ', ' ');
  }

  /// Convierte un decimal exacto (ya redondeado a 2 decimales) a unidades mínimas.
  static int fromDecimal(num value, String currency) {
    final scale = Currencies.scaleOf(currency);
    return (value * _pow10(scale)).round();
  }

  /// Convierte [minor] de la moneda [from] a [to]. [rates]: unidades de cada moneda por 1 unidad de [to]
  /// (p. ej. USD 1.0856 si 1 € = 1,0856 $). Sin tipo conocido se usa 1:1.
  static int convert(int minor, String from, String to, Map<String, double> rates) {
    if (from == to) return minor;
    final value = minor / _pow10(Currencies.scaleOf(from));
    final r = rates[from];
    return fromDecimal(r == null || r == 0 ? value : value / r, to);
  }

  static int _pow10(int n) {
    var r = 1;
    for (var i = 0; i < n; i++) {
      r *= 10;
    }
    return r;
  }
}
