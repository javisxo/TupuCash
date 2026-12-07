import 'package:test/test.dart';
import 'package:tupucash_core/tupucash_core.dart';

void main() {
  test('HLC: texto ordenable, nunca hacia atrás aunque el reloj del sistema retroceda', () {
    var t = 1000;
    final c = HlcClock('A', now: () => t);
    final a = c.tick();
    t = 900; // el reloj del móvil se atrasa
    final b = c.tick();
    expect(b.compareTo(a), greaterThan(0));
    expect(b.toString().compareTo(a.toString()), greaterThan(0), reason: 'como texto, el mismo orden');
    expect(Hlc.parse(b.toString()), b);
    // Al ver un reloj ajeno más adelantado, el siguiente propio es mayor.
    c.observe(Hlc(5000, 3, 'B'));
    expect(c.tick().compareTo(Hlc(5000, 3, 'B')), greaterThan(0));
  });

  test('fusión por campo: gana el reloj mayor; campos distintos se combinan', () {
    final base = SyncRow({'amount': 100, 'note': 'a', 'cat': 'x'}, {'amount': 'T1', 'note': 'T1', 'cat': 'T1'}.map((k, v) => MapEntry(k, Hlc(1, 0, 'A').toString())));
    // Un móvil cambia el importe, otro la nota, a la vez.
    final m1 = SyncRow({'amount': 200, 'note': 'a', 'cat': 'x'}, {...base.clock, 'amount': Hlc(5, 0, 'A').toString()});
    final m2 = SyncRow({'amount': 100, 'note': 'b', 'cat': 'x'}, {...base.clock, 'note': Hlc(6, 0, 'B').toString()});
    final r1 = mergeRows(base, m1).row;
    final r2 = mergeRows(r1, m2).row;
    expect(r2.data, {'amount': 200, 'note': 'b', 'cat': 'x'});
    // En el otro orden, lo mismo (conmutativa).
    expect(mergeRows(mergeRows(base, m2).row, m1).row.data, r2.data);
    // El mismo campo a la vez: gana el reloj mayor y el otro queda como perdido.
    final late = SyncRow({'amount': 300}, {'amount': Hlc(9, 0, 'B').toString()});
    final early = SyncRow({'amount': 250}, {'amount': Hlc(7, 0, 'A').toString()});
    final x = mergeRows(mergeRows(r2, late).row, early);
    expect(x.row.data['amount'], 300);
    expect(x.incomingLost, ['amount']);
    // Fusionar lo mismo otra vez no cambia nada (idempotente).
    expect(mergeRows(x.row, late).changed, isFalse);
  });

  test('campos que una versión no conoce se conservan', () {
    final nuevo = SyncRow({'a': 1, 'nueva_columna': 'z'}, {'a': Hlc(2, 0, 'A').toString(), 'nueva_columna': Hlc(2, 0, 'A').toString()});
    final viejo = SyncRow({'a': 5}, {'a': Hlc(3, 0, 'B').toString()});
    final r = mergeRows(nuevo, viejo).row;
    expect(r.data, {'a': 5, 'nueva_columna': 'z'});
  });

  test('protocolo: ida y vuelta en JSON', () {
    final c = SyncChange(scope: Scope.jar('j1'), table: 'accounts', id: 'a1', row: SyncRow({'name': 'Banco'}, {'name': Hlc(1, 0, 'A').toString()}), seq: 7);
    final back = SyncChange.fromJson(c.toJson());
    expect((back.scope, back.table, back.id, back.seq), ('j:j1', 'accounts', 'a1', 7));
    expect(back.row.data, {'name': 'Banco'});
    expect(Scope.idOf(Scope.user('u1')), 'u1');
    expect(changedFields({'a': 1, 'b': 2}, {'a': 1, 'b': 3, 'c': 4}), ['b', 'c']);
  });

  test('relojes compactos: ida y vuelta', () {
    final c = {'a': '1', 'b': '1', 'c': '2', 'd': '1'};
    final p = packClock(c);
    expect(p.length, lessThan('{"a":"1","b":"1","c":"2","d":"1"}'.length));
    expect(unpackClock(p, c.keys), c);
    expect(unpackClock(packClock({}), ['x']), isEmpty);
  });
}
