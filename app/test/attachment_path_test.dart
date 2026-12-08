import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/txn_extras.dart';

/// El nombre del archivo de un adjunto se forma con su id y la extensión de su nombre, y ambos pueden venir de datos
/// sincronizados. `attachmentFile` nunca debe producir una ruta que se salga de la carpeta de adjuntos.
void main() {
  late AppDatabase db;
  final base = Directory('${Directory.systemTemp.path}/tupu-att-base');

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<Attachment> insert(String id, String filename) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(id: id, createdAt: now, updatedAt: now, jarId: 'j1', transactionId: 't1', filename: filename),
        );
    return (db.select(db.attachments)..where((a) => a.id.equals(id))).getSingle();
  }

  /// El archivo cuelga directamente de la carpeta de adjuntos (su penúltimo segmento) y su nombre no tiene saltos.
  void expectInsideAttachments(File f) {
    final seg = f.uri.pathSegments;
    expect(seg.last, isNot(contains('..')), reason: 'el nombre no sube de carpeta');
    expect(seg[seg.length - 2], 'attachments', reason: 'queda dentro de la carpeta de adjuntos');
  }

  test('un id con «../» no saca el archivo de la carpeta de adjuntos', () async {
    final f = TxnExtras.attachmentFile(base, await insert('../../tupucash', 'x.sqlite'));
    expectInsideAttachments(f);
    expect(f.uri.pathSegments.last, '______tupucash.sqlite', reason: 'los caracteres peligrosos se sustituyen');
  });

  test('una extensión con separadores no escapa', () async {
    final f = TxnExtras.attachmentFile(base, await insert('foto', 'recibo/../../x'));
    expectInsideAttachments(f);
  });

  test('un adjunto normal (id UUID, extensión corriente) no cambia', () async {
    final f = TxnExtras.attachmentFile(base, await insert('0193a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b', 'recibo.jpg'));
    expect(f.uri.pathSegments.last, '0193a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b.jpg');
  });
}
