/// Reloj lógico híbrido (HLC): hora física en ms + contador + nodo. Ordena los cambios de varios dispositivos aunque
/// sus relojes no estén sincronizados del todo, y nunca va hacia atrás.
///
/// Texto: `<ms en 13 cifras>-<contador en 4 hex>-<nodo>`; se comparan como texto (orden lexicográfico = orden real).
class Hlc implements Comparable<Hlc> {
  final int millis;
  final int counter;
  final String node;
  const Hlc(this.millis, this.counter, this.node);

  /// El más antiguo posible (para campos sin reloj).
  static const zero = Hlc(0, 0, '');

  static Hlc parse(String s) {
    final parts = s.split('-');
    if (parts.length < 3) return zero;
    return Hlc(int.tryParse(parts[0]) ?? 0, int.tryParse(parts[1], radix: 16) ?? 0, parts.sublist(2).join('-'));
  }

  @override
  String toString() => '${millis.toString().padLeft(13, '0')}-${counter.toRadixString(16).padLeft(4, '0')}-$node';

  @override
  int compareTo(Hlc other) {
    if (millis != other.millis) return millis.compareTo(other.millis);
    if (counter != other.counter) return counter.compareTo(other.counter);
    return node.compareTo(other.node);
  }

  @override
  bool operator ==(Object other) => other is Hlc && compareTo(other) == 0;
  @override
  int get hashCode => Object.hash(millis, counter, node);
}

/// Reloj de un nodo (dispositivo o servidor). [now] da la hora física (inyectable en tests).
class HlcClock {
  final String node;
  final int Function() now;
  Hlc _last;
  HlcClock(this.node, {int Function()? now, Hlc? last})
      : now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
        _last = last ?? Hlc(0, 0, node);

  Hlc get last => _last;

  /// Un instante nuevo, mayor que todos los anteriores de este reloj.
  Hlc tick() {
    final t = now();
    _last = t > _last.millis ? Hlc(t, 0, node) : Hlc(_last.millis, _last.counter + 1, node);
    return _last;
  }

  /// Al recibir un reloj de otro nodo: el siguiente instante propio será mayor que él.
  void observe(Hlc remote) {
    if (remote.compareTo(_last) > 0) _last = Hlc(remote.millis, remote.counter, node);
  }
}
