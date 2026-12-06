import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/import/bank_formats.dart';
import 'package:tupucash/import/csv_import.dart';

const ofx = '''OFXHEADER:100
DATA:OFXSGML
<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>EUR
<BANKACCTFROM><BANKID>3058<ACCTID>ES12 3058 0000 1234<ACCTTYPE>CHECKING</BANKACCTFROM>
<BANKTRANLIST><DTSTART>20261101
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261103120000[+1:CET]<TRNAMT>-45.30<FITID>1<NAME>MERCADONA<MEMO>Compra tarjeta
<STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261130<TRNAMT>1850.00<FITID>2<NAME>NOMINA EMPRESA
</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
''';

const qif = '''!Type:Bank
D12/03/2026
T-45.30
PMercadona
LComida:Supermercado
^
D12/04/2026
T-200.00
PAhorro
L[Hucha]
^
D12/05/2026
T1,850.00
PEmpresa
LSalario
^
''';

const firefly = '''user_id,group_id,journal_id,created_at,updated_at,group_title,type,amount,foreign_amount,currency_code,foreign_currency_code,description,date,source_name,source_iban,source_type,destination_name,destination_iban,destination_type,reconciled,category,budget,bill,tags,notes
1,1,1,,,,Withdrawal,-23.40,,EUR,,Mercadona,2026-12-04T10:31:00+01:00,Cuenta,,Asset account,Mercadona,,Expense account,false,Comida,,,,
1,2,2,,,,Deposit,1850.00,,EUR,,Nómina,2026-12-01T09:00:00+01:00,Empresa,,Revenue account,Cuenta,,Asset account,false,Salario,,,,
1,3,3,,,,Transfer,-200.00,,EUR,,Ahorro,2026-12-02T12:00:00+01:00,Cuenta,,Asset account,Ahorro,,Asset account,false,,,,,
''';

void main() {
  test('OFX: cuenta, moneda, fechas con hora y zona, importes y concepto', () {
    final b = ofxRows(ofx)!;
    expect((b.accountName, b.currency), ('ES12 3058 0000 1234', 'EUR'));
    expect(b.rows.map((r) => (r.date, r.amount)), [(DateTime(2026, 11, 3), -45.3), (DateTime(2026, 11, 30), 1850.0)]);
    expect(b.rows.first.note, 'MERCADONA · Compra tarjeta');
    expect(ofxRows('date,amount\n'), isNull);
  });

  test('QIF: fecha (mes/día), categoría «Padre:Hija», transferencia entre corchetes, miles', () {
    final b = qifRows(qif)!;
    expect(b.rows.length, 3);
    expect((b.rows[0].category, b.rows[0].subcategory, b.rows[0].amount), ('Comida', 'Supermercado', -45.3));
    expect(b.rows[1].category, "To 'Hucha'");
    expect(b.rows[2].amount, 1850.0);
    expect(b.rows[0].date, DateTime(2026, 12, 3), reason: 'formato de EE. UU. deducido (12/03, 12/04, 12/05)');
  });

  test('Firefly III: gastos, ingresos y transferencias entre cuentas', () async {
    final rows = fireflyRows(firefly)!;
    expect(rows.map((r) => (r.account, r.amount)), [('Cuenta', -23.4), ('Cuenta', 1850.0), ('Cuenta', -200.0)]);
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final r = await CsvImporter(repo).run(rows, newJarName: 'Firefly', locale: 'es', transfersFromCategory: true);
    expect((r.imported, r.transfers), (2, 1));
    final bal = {for (final x in await repo.watchAccounts(r.jarId).first) x.account.name: x.balanceMinor};
    expect(bal, {'Cuenta': -2340 + 185000 - 20000, 'Ahorro': 20000});
    await db.close();
  });
}
