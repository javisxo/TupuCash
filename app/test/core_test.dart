import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/core/calc.dart';
import 'package:tupucash/core/ids.dart';
import 'package:tupucash/core/money.dart';

AmountExpression type(String keys) {
  var e = const AmountExpression();
  for (final k in keys.split('')) {
    e = e.press(k);
  }
  return e;
}

void main() {
  group('AmountExpression', () {
    test('número simple con decimales', () => expect(type('12,5').cents, 1250));
    test('máximo dos decimales', () => expect(type('1,999').text, '1,99'));
    test('suma y resta', () => expect(type('10+5,5−2').cents, 1350));
    test('prioridad de × y ÷', () => expect(type('2+3×4').cents, 1400));
    test('división', () => expect(type('10÷4').cents, 250));
    test('división entre cero no rompe', () => expect(type('10÷0').cents, 1000));
    test('operador repetido se sustituye', () => expect(type('5+×2').text, '5×2'));
    test('operador al final se ignora', () => expect(type('7+').cents, 700));
    test('borrar', () => expect(type('123⌫').text, '12'));
    test('borrar todo deja 0', () => expect(type('1⌫⌫').text, '0'));
    test('coma al principio', () => expect(type(',5').text, '0,5'));
    test('sin negativos', () => expect(type('5−9').cents, 0));
    test('sin errores de coma flotante', () => expect(type('0,1+0,2').cents, 30));
    test('hasOperator', () {
      expect(type('12').hasOperator, isFalse);
      expect(type('12+3').hasOperator, isTrue);
    });
  });

  group('Money', () {
    test('formato español', () => expect(Money.format(123456, 'EUR'), '1.234,56 €'));
    test('formato inglés', () => expect(Money.format(123456, 'EUR', locale: 'en'), '€1,234.56'));
    test('con signo', () => expect(Money.format(500, 'EUR', signed: true), '+5,00 €'));
    test('negativo', () => expect(Money.format(-500, 'EUR'), '-5,00 €'));
    test('corto', () => expect(Money.formatShort(987000, 'EUR'), '9.870 €'));
    test('desde decimal', () => expect(Money.fromDecimal(12.34, 'EUR'), 1234));
  });

  group('ids', () {
    test('IDs deterministas iguales para el mismo origen y fecha', () {
      expect(deterministicId('acc-1', '2026-11-30'), deterministicId('acc-1', '2026-11-30'));
      expect(deterministicId('acc-1', '2026-11-30'), isNot(deterministicId('acc-1', '2026-12-07')));
    });
    test('dateKey ida y vuelta', () {
      final d = DateTime(2026, 3, 5);
      expect(dateKey(d), '2026-03-05');
      expect(parseDateKey('2026-03-05'), d);
    });
  });

  test('calculadora con más decimales (unidades de cripto)', () {
    var e = const AmountExpression('0', 8);
    for (final k in ['0', ',', '0', '0', '0', '1', '2', '3', '4', '5', '6', '7']) {
      e = e.press(k);
    }
    expect(e.text, '0,00012345', reason: 'hasta 8 decimales');
    expect(e.value, closeTo(0.00012345, 1e-12));
    expect(e.withDecimals(2).text, '0,00');
    expect(const AmountExpression('12,5+3×2').value, closeTo(18.5, 1e-9));
  });
}
