import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../data/db.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'account_page.dart' show parseSigned;
import 'theme.dart';

/// Configurar una cuenta remunerada (SPEC §11.2). Rige desde hoy; no genera intereses hacia atrás.
Future<void> showInterestSheet(BuildContext context, WidgetRef ref, Account account, InterestRule? current) async {
  final s = context.s;
  final rate = TextEditingController(text: current?.rate.replaceAll('.', ',') ?? '');
  final wh = TextEditingController(text: current?.withholdingPct.replaceAll('.', ',') ?? (account.group == 'crypto' ? '0' : '19'));
  final cap = TextEditingController(text: current?.capMinor == null ? '' : (current!.capMinor! / 100).toStringAsFixed(2).replaceAll('.', ','));
  var rateType = current?.rateType ?? (account.group == 'crypto' ? 'period' : 'apy');
  var frequency = current?.frequency ?? (account.group == 'crypto' ? 'weekly' : 'monthly');
  var payDay = current?.payDay ?? 1;
  var compound = current?.compound ?? true;
  var basis = current?.basis ?? (account.group == 'crypto' ? 'end' : 'average');
  var confirm = !(current?.autoConfirm ?? false);

  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
      Widget seg<V>(List<(V, String)> items, V value, void Function(V) on) => SegmentedButton<V>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: context.accent.container,
              selectedForegroundColor: context.accent.light,
              foregroundColor: T.textDim,
              side: BorderSide(color: T.outline),
              textStyle: T.tx(12, FontWeight.w700),
              visualDensity: VisualDensity.compact,
            ),
            segments: [for (final (k, l) in items) ButtonSegment<V>(value: k, label: Text(l))],
            selected: {value},
            onSelectionChanged: (v) => setState(() => on(v.first)),
          );
      final dayOptions = frequency == 'weekly'
          ? [for (var i = 1; i <= 7; i++) (i, s.weekdayNames[i - 1])]
          : [for (var i = 1; i <= 31; i++) (i, '$i')];
      if (!dayOptions.any((e) => e.$1 == payDay)) payDay = 1;
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${s.remunerated} · ${account.name}', style: T.tx(18, FontWeight.w800, T.text)),
            const SizedBox(height: 16),
            TextField(
              controller: rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: s.interestRate, suffixText: '%'),
            ),
            const SizedBox(height: 8),
            seg([('apy', s.rateApy), ('period', s.ratePeriod)], rateType, (v) => rateType = v),
            const SizedBox(height: 16),
            Text(s.payFrequency, style: T.tx(13, FontWeight.w600, T.textDim)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (k, l) in [('daily', s.daily), ('weekly', s.weekly), ('monthly', s.monthly), ('quarterly', s.quarterly), ('yearly', s.yearly)])
                ChoiceChip(label: Text(l), selected: frequency == k, onSelected: (_) => setState(() => frequency = k)),
            ]),
            if (frequency != 'daily') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: payDay,
                decoration: InputDecoration(labelText: s.payDay),
                items: [for (final (k, l) in dayOptions) DropdownMenuItem(value: k, child: Text(l))],
                onChanged: (v) => setState(() => payDay = v ?? 1),
              ),
            ],
            const SizedBox(height: 16),
            Text(s.basis, style: T.tx(13, FontWeight.w600, T.textDim)),
            const SizedBox(height: 6),
            seg([('average', s.basisAverage), ('end', s.basisEnd)], basis, (v) => basis = v),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: compound,
              onChanged: (v) => setState(() => compound = v),
              title: Text(s.compound, style: T.tx(15, FontWeight.w600, T.text)),
              subtitle: Text(s.compoundHint, style: T.tx(12, FontWeight.w500, T.textDim)),
            ),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: wh,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: s.withholding, suffixText: '%'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: cap,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: s.cap, suffixText: Currencies.symbolOf(account.currency)),
                ),
              ),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: confirm,
              onChanged: (v) => setState(() => confirm = v),
              title: Text(s.confirmYields, style: T.tx(15, FontWeight.w600, T.text)),
              subtitle: Text(s.confirmYieldsHint, style: T.tx(12, FontWeight.w500, T.textDim)),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () => double.tryParse(rate.text.replaceAll(',', '.')) == null ? null : Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: Text(s.save, style: T.tx(15, FontWeight.w800)),
            ),
          ]),
        ),
      );
    }),
  );
  if (ok != true) return;
  await ref.read(repositoryProvider).setInterestRule(
        jarId: account.jarId,
        accountId: account.id,
        rate: rate.text.replaceAll(',', '.').trim(),
        rateType: rateType,
        frequency: frequency,
        payDay: payDay,
        compound: compound,
        basis: basis,
        withholdingPct: (wh.text.trim().isEmpty ? '0' : wh.text).replaceAll(',', '.').trim(),
        capMinor: parseSigned(cap.text),
        autoConfirm: !confirm,
      );
}

/// Texto corto de la remuneración para la ficha de cuenta.
String interestSummary(S s, InterestRule r) {
  final rate = '${r.rate.replaceAll('.', ',')} %${r.rateType == 'apy' ? ' TAE' : ''}';
  final freq = switch (r.frequency) {
    'daily' => s.daily,
    'weekly' => '${s.weekly} (${s.weekdayNames[(r.payDay - 1).clamp(0, 6)].toLowerCase()})',
    'quarterly' => s.quarterly,
    'yearly' => s.yearly,
    _ => '${s.monthly} (${r.payDay})',
  };
  return s.remunerationSummary(rate, freq.toLowerCase());
}
