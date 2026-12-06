// Comprueba las fuentes de precios reales (necesita internet). No forma parte de la batería normal.
// Uso: flutter test tool/price_live_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/price_source.dart';

void main() {
  final src = CombinedPriceSource();
  Future<List<PriceQuote>> show(String q, {bool crypto = false}) async {
    final r = await src.search(q, currency: 'EUR', crypto: crypto);
    // ignore: avoid_print
    print('$q →');
    for (final x in r) {
      // ignore: avoid_print
      print('   ${x.symbol} · ${x.type} · ${x.exchange} · ${x.price} ${x.currency} · ${x.name}');
    }
    return r;
  }

  test('fondo indexado, ETF con listado en peniques, cripto y stablecoin', () async {
    expect((await show('IE00BYX5MX67')).any((x) => x.currency == 'EUR'), isTrue);
    final it = await show('IE00B3WJKG14');
    expect(it.any((x) => x.symbol == 'QDVE.DE' && x.currency == 'EUR'), isTrue, reason: 'el de XETRA en euros, no solo Londres');
    expect(it.where((x) => x.exchange.contains('London')).every((x) => x.currency != 'GBp'), isTrue);
    final btc = await show('btc', crypto: true);
    expect(btc.first.symbol, startsWith('cg:bitcoin'));
    final usdc = await show('usdc', crypto: true);
    expect(usdc.first.symbol, startsWith('cg:usd-coin'));
    expect(usdc.first.price, inInclusiveRange(0.7, 1.1));
    final h = await src.history(btc.first.symbol, DateTime.now().subtract(const Duration(days: 10)));
    expect(h, isNotEmpty);
    final fx = await src.fxHistory('USD', 'EUR', DateTime.now().subtract(const Duration(days: 10)));
    expect(fx.last.$2, inInclusiveRange(0.6, 1.2));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
