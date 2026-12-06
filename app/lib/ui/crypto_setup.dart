import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../data/db.dart';
import '../data/investments.dart';
import '../data/price_source.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'theme.dart';

/// Ticker probable a partir del nombre de la cuenta: «BTC wirex» → «btc».
String guessCryptoQuery(String accountName) {
  final words = accountName.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty);
  const known = {'btc', 'bitcoin', 'eth', 'ethereum', 'usdc', 'usdt', 'sol', 'ada', 'xrp', 'dot', 'bnb', 'doge', 'ltc', 'matic', 'avax', 'link', 'bat'};
  return words.where(known.contains).firstOrNull ?? words.firstOrNull ?? '';
}

/// Configura una cuenta de cripto sin seguimiento para poder apuntar en su moneda: elegir cuál es y cuántas unidades
/// hay hoy (propuestas a partir del saldo). Devuelve el activo creado o null si se cancela.
Future<Asset?> setupCryptoQuick(BuildContext context, WidgetRef ref, Account account, int balanceMinor) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CryptoSetupSheet(account: account, balanceMinor: balanceMinor),
  );
  if (ok != true) return null;
  final repo = ref.read(repositoryProvider);
  final fresh = await (repo.db.select(repo.db.accounts)..where((a) => a.id.equals(account.id))).getSingle();
  return ref.read(investmentsProvider).assetOf(fresh);
}

class _CryptoSetupSheet extends ConsumerStatefulWidget {
  final Account account;
  final int balanceMinor;
  const _CryptoSetupSheet({required this.account, required this.balanceMinor});

  @override
  ConsumerState<_CryptoSetupSheet> createState() => _CryptoSetupSheetState();
}

class _CryptoSetupSheetState extends ConsumerState<_CryptoSetupSheet> {
  late final query = TextEditingController(text: guessCryptoQuery(widget.account.name));
  final units = TextEditingController();
  List<PriceQuote>? results;
  PriceQuote? picked;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (query.text.isNotEmpty) _search();
  }

  @override
  void dispose() {
    query.dispose();
    units.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final src = ref.read(investmentsProvider).source;
    if (src == null || query.text.trim().isEmpty) return;
    setState(() => busy = true);
    List<PriceQuote> r;
    try {
      r = await src.search(query.text.trim(), currency: widget.account.currency, crypto: true);
    } catch (_) {
      r = const [];
    }
    if (mounted) {
      setState(() {
        busy = false;
        results = r.where((q) => q.isCrypto).toList();
      });
    }
  }

  void _pick(PriceQuote q) {
    // Unidades propuestas: el saldo de la cuenta al precio de hoy (si cotiza en la moneda de la cuenta).
    final price = q.currency == widget.account.currency ? q.price : null;
    var u = price == null || price <= 0 || widget.balanceMinor <= 0 ? 0.0 : widget.balanceMinor / 100 / price;
    var t = u.toStringAsFixed(8);
    if (t.contains('.')) t = t.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    if (Localizations.localeOf(context).languageCode != 'en') t = t.replaceAll('.', ',');
    setState(() {
      picked = q;
      units.text = u == 0 ? '' : t;
    });
  }

  Future<void> _save() async {
    final q = picked;
    final u = double.tryParse(units.text.trim().replaceAll(',', '.'));
    if (q == null || u == null || u < 0) return;
    setState(() => busy = true);
    try {
      await ref.read(investmentsProvider).setupFund(
          accountId: widget.account.id, name: q.name, isinOrSymbol: q.symbol, units: u, quote: q, kind: 'crypto', scale: 8);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final a = context.accent;
    final locale = Localizations.localeOf(context).languageCode;
    final q = picked;
    final unit = q == null ? '' : (Investments.unitLabelOfName(q.name) ?? s.unitsShort);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(s.cryptoSetupTitle(widget.account.name), style: T.tx(19, FontWeight.w800, T.text)),
            const SizedBox(height: 4),
            Text(s.cryptoSetupSub, style: T.tx(13, FontWeight.w500, T.textDim)),
            const SizedBox(height: 12),
            if (q == null) ...[
              TextField(
                controller: query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  hintText: s.cryptoSearch,
                  suffixIcon: IconButton(tooltip: s.searchShort, onPressed: _search, icon: const Icon(Icons.search_rounded)),
                ),
              ),
              const SizedBox(height: 8),
              if (busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
              if (!busy && results != null && results!.isEmpty)
                Padding(padding: const EdgeInsets.all(12), child: Text(s.cryptoNoResults, style: T.tx(13, FontWeight.w600, T.textDim))),
              if (!busy && results != null)
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final r in results!)
                      ListTile(
                        title: Text(r.name, style: T.tx(15, FontWeight.w700, T.text)),
                        subtitle: Text(r.exchange, style: T.tx(12, FontWeight.w500, T.textDim)),
                        trailing: Text(Money.format((r.price * 100).round(), r.currency, locale: locale), style: T.tx(13, FontWeight.w700, T.textDim)),
                        onTap: () => _pick(r),
                      ),
                  ]),
                ),
            ] else ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.currency_bitcoin_rounded, color: T.categoryColor(2)),
                title: Text(q.name, style: T.tx(15, FontWeight.w800, T.text)),
                trailing: TextButton(onPressed: () => setState(() => picked = null), child: Text(s.change)),
              ),
              Text(s.cryptoUnitsQ(unit), style: T.tx(14, FontWeight.w700, T.text)),
              const SizedBox(height: 6),
              TextField(
                controller: units,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(suffixText: unit),
              ),
              const SizedBox(height: 6),
              Text(s.cryptoUnitsHint(Money.format(widget.balanceMinor, widget.account.currency, locale: locale)),
                  style: T.tx(12, FontWeight.w500, T.textDim)),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: busy ? null : _save,
                style: FilledButton.styleFrom(backgroundColor: a.color, foregroundColor: a.ink),
                child: Text(s.save),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
