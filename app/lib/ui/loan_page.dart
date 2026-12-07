import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ids.dart';
import '../core/money.dart';
import '../data/db.dart';
import '../data/loans.dart';
import '../data/repository.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'fund.dart' show parseUserNumber;
import 'balance.dart';
import 'theme.dart';
import 'widgets.dart';

/// Préstamo con interés sobre una cuenta de pasivo: lo pendiente, el TIN, las cuotas que quedan, la próxima cuota y de
/// qué cuenta se paga. Muestra la cuota y el cuadro de amortización; al guardar programa las cuotas.
class LoanPage extends ConsumerStatefulWidget {
  final Account account;
  const LoanPage({super.key, required this.account});

  @override
  ConsumerState<LoanPage> createState() => _LoanPageState();
}

class _LoanPageState extends ConsumerState<LoanPage> {
  final pending = TextEditingController();
  final rate = TextEditingController();
  final months = TextEditingController();
  DateTime first = DateTime(DateTime.now().year, DateTime.now().month + 1, 1);
  String? payFrom;
  bool autoPost = true;
  Loan? existing;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    LoansRepo(ref.read(repositoryProvider)).loanOf(widget.account.id).then((l) {
      if (!mounted || l == null) return;
      setState(() {
        existing = l;
        pending.text = (l.principalMinor / 100).toStringAsFixed(2).replaceAll('.', ',');
        rate.text = l.rate.replaceAll('.', ',');
        months.text = '${l.months}';
        first = parseDateKey(l.startDate);
        payFrom = l.payFromAccountId;
        autoPost = l.autoPost;
      });
    });
  }

  @override
  void dispose() {
    for (final c in [pending, rate, months]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final p = parseUserNumber(pending.text), r = parseUserNumber(rate.text), m = int.tryParse(months.text.trim());
    if (p == null || p <= 0 || r == null || r < 0 || m == null || m <= 0 || payFrom == null) return;
    setState(() => saving = true);
    final repo = ref.read(repositoryProvider);
    final s = context.s;
    // Categoría de intereses: «Intereses de préstamos» (se crea si no existe).
    final cat = await LoansRepo(repo).interestCategory(widget.account.jarId, s.loanInterestCategory);
    await LoansRepo(repo).save(
        accountId: widget.account.id, payFromAccountId: payFrom!, pendingMinor: (p * 100).round(), ratePct: r, months: m,
        firstDate: dateKey(first), interestCategoryId: cat, autoPost: autoPost);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final locale = Localizations.localeOf(context).languageCode;
    final cur = widget.account.currency;
    final accounts = (ref.watch(accountsProvider).value ?? const <AccountBalance>[])
        .map((b) => b.account)
        .where((a) => a.group == 'available' && a.currency == cur)
        .toList();
    // Sin cuenta elegida: la predeterminada de la hucha, si sirve aquí (misma moneda), o la primera.
    final def = ref.watch(defaultAccountIdProvider);
    payFrom ??= accounts.where((a) => a.id == def).firstOrNull?.id ?? accounts.firstOrNull?.id;
    final p = parseUserNumber(pending.text), r = parseUserNumber(rate.text), m = int.tryParse(months.text.trim());
    final table = p != null && p > 0 && r != null && r >= 0 && m != null && m > 0 ? amortization((p * 100).round(), r, m, first) : const <LoanInstallment>[];
    String money(int v) => Money.format(v, cur, locale: locale);
    Widget field(TextEditingController c, String label, {String? suffix, bool decimal = true}) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextField(
            controller: c,
            keyboardType: TextInputType.numberWithOptions(decimal: decimal),
            decoration: InputDecoration(labelText: label, suffixText: suffix),
            onChanged: (_) => setState(() {}),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        backgroundColor: T.bg,
        title: Text(s.loanTitle, style: T.tx(20, FontWeight.w800, T.text)),
        actions: [
          if (existing != null)
            IconButton(
              tooltip: s.loanRemove,
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () async {
                await LoansRepo(ref.read(repositoryProvider)).remove(existing!.id);
                if (context.mounted) Navigator.pop(context);
              },
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Panel(child: Text(s.loanIntro, style: T.tx(13, FontWeight.w500, T.textDim).copyWith(height: 1.45))),
        field(pending, s.loanPending, suffix: Currencies.symbolOf(cur)),
        field(rate, s.loanRate, suffix: '%'),
        field(months, s.loanMonths, decimal: false),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.loanFirst, style: T.tx(12, FontWeight.w500, T.textDim)),
          subtitle: Text('${s.shortDate(first)} ${first.year}', style: T.tx(15, FontWeight.w600, T.text)),
          trailing: Icon(Icons.event_rounded, color: T.textDim),
          onTap: () async {
            final d = await showDatePicker(context: context, initialDate: first, firstDate: DateTime(2000), lastDate: DateTime(2100));
            if (d != null) setState(() => first = d);
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: AccountPickerField(
            label: s.loanPayFrom,
            value: payFrom,
            include: (a) => accounts.any((x) => x.id == a.id),
            onChanged: (v) => setState(() => payFrom = v),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.loanAutoPost, style: T.tx(14, FontWeight.w600, T.text)),
          subtitle: Text(s.loanAutoPostSub, style: T.tx(12, FontWeight.w500, T.textDim)),
          value: autoPost,
          onChanged: (v) => setState(() => autoPost = v),
        ),
        if (table.isNotEmpty) ...[
          const SizedBox(height: 8),
          Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.loanPayment, style: T.tx(13, FontWeight.w500, T.textDim)),
              Text(money(table.first.payment), style: T.tx(26, FontWeight.w800, T.text)),
              Text(s.loanTotals(money(table.fold(0, (a, c) => a + c.interest)), '${s.shortDate(table.last.date)} ${table.last.date.year}'),
                  style: T.tx(13, FontWeight.w600, T.textDim)),
            ]),
          ),
          const SizedBox(height: 12),
          SizedBox(height: 56, child: FilledButton(onPressed: saving || payFrom == null ? null : _save, child: Text(s.save, style: T.tx(16, FontWeight.w800)))),
          SectionLabel(s.loanTable),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Column(children: [
              Container(
                color: T.surf3,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(children: [
                  for (final (h, w) in [('#', 34.0), (s.date, 74.0), (s.loanInterest, 0.0), (s.loanCapital, 0.0), (s.loanLeft, 0.0)])
                    w == 0
                        ? Expanded(child: Text(h, textAlign: TextAlign.end, style: T.tx(11, FontWeight.w800, T.textDim)))
                        : SizedBox(width: w, child: Text(h, style: T.tx(11, FontWeight.w800, T.textDim))),
                ]),
              ),
              for (final c in table.take(600))
                Container(
                  color: c.n.isEven ? T.surf2 : T.surf1,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Row(children: [
                    SizedBox(width: 34, child: Text('${c.n}', style: T.tx(12, FontWeight.w600, T.textDim))),
                    SizedBox(width: 74, child: Text('${s.shortDate(c.date)} ${c.date.year % 100}', style: T.tx(12, FontWeight.w600, T.text))),
                    for (final v in [c.interest, c.principal, c.pendingAfter])
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(money(v), style: T.tx(12, FontWeight.w600, T.text)),
                        ),
                      ),
                  ]),
                ),
            ]),
          ),
        ],
      ]),
    );
  }
}
