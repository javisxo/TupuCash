import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/ui/icons.dart';

void main() {
  final all = [for (final g in iconGallery) ...g.icons];
  List<String> find(String q) => [for (final i in all) if (i.words.contains(q) || i.key.contains(q)) i.key];

  test('claves únicas (son las que se guardan en la base de datos)', () {
    final keys = all.map((i) => i.key).toList();
    expect(keys.toSet().length, keys.length);
    expect(all.length, greaterThan(350));
  });

  test('el buscador encuentra los iconos pedidos', () {
    for (final q in ['claude', 'jiu', 'bjj', 'teclado', 'perfume', 'gimnasio', 'netflix', 'gasolina']) {
      expect(find(q), isNotEmpty, reason: q);
    }
  });
}
