import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/updates.dart' show appVersion;
import '../l10n/strings.dart';
import '../l10n/tutorial_strings.dart';
import '../state/providers.dart';
import 'backup_page.dart';
import 'categories.dart';
import 'csv_import_page.dart';
import 'debts.dart';
import 'jar_picker.dart';
import 'lock.dart';
import 'reminders_page.dart';
import 'schedules.dart';
import 'theme.dart';
import 'tutorial.dart';
import 'txn_pages.dart';
import 'update_ui.dart';
import 'widgets.dart';
import 'guide.dart';

/// Fila de las listas de Más y Ajustes.
Widget moreRow(IconData icon, String label, String? sub, VoidCallback? onTap, {Widget? trailing}) => ListTile(
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      leading: Icon(icon, color: T.textDim),
      title: Text(label, style: T.tx(15, FontWeight.w600, T.text)),
      subtitle: sub == null ? null : Text(sub, style: T.tx(12, FontWeight.w500, T.textDim)),
      trailing: trailing ?? (onTap == null ? null : Icon(Icons.chevron_right_rounded, color: T.textFaint)),
      onTap: onTap,
    );

/// Pestaña Más: accesos directos arriba, lo de la hucha y la app debajo. Los ajustes, en su propia pantalla.
class MorePage extends ConsumerWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final t = TutS.of(context);
    final simple = ref.watch(settingsProvider.select((x) => x.simple));
    final jar = ref.watch(currentJarProvider);
    final jars = ref.watch(jarsProvider).value ?? const [];
    void push(Widget Function() page) => Navigator.push(context, appPageRoute(builder: (_) => page()));

    final shortcuts = <(String, IconData, String, VoidCallback)>[
      if (!simple) ('more.schedules', Icons.event_repeat_rounded, s.schedules, () => push(() => const SchedulesPage())),
      if (!simple) ('more.debts', Icons.handshake_rounded, s.debtsShort, () => push(() => const DebtsPage())),
      ('more.categories', Icons.category_rounded, s.categories, () => push(() => const CategoriesPage())),
      ('more.search', Icons.search_rounded, s.searchShort, () => push(() => const SearchPage())),
      ('more.trash', Icons.delete_sweep_rounded, s.trash, () => push(() => const TrashPage())),
      ('more.backup', Icons.backup_rounded, s.backupShort, () => push(() => const BackupPage())),
    ];

    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
          child: Text(s.more, style: T.tx(26, FontWeight.w800, T.text).copyWith(letterSpacing: -0.5)),
        ),
        LayoutBuilder(builder: (ctx, c) {
          final cols = c.maxWidth > 560 ? 6 : 3;
          const gap = 10.0;
          final w = (c.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final (id, icon, label, onTap) in shortcuts)
              SizedBox(width: w, child: GuideTarget(id, child: _Shortcut(icon: icon, label: label, onTap: onTap))),
          ]);
        }),
        if (jar != null) ...[
          SectionLabel('${s.jar} · ${jar.name}'),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              moreRow(Icons.swap_horiz_rounded, s.changeJar, s.yourJars, () => showJarPicker(context, ref)),
              moreRow(Icons.savings_rounded, s.manageJars, '${jars.length}', () => push(() => const JarsPage())),
              if (!simple) moreRow(Icons.sell_rounded, s.tagsAndPayees, null, () => push(() => const TagsPayeesPage())),
              if (!simple) GuideTarget('more.import', child: moreRow(Icons.download_rounded, s.importTitle, s.importSub, () => push(() => const ImportPage()))),
            ]),
          ),
        ],
        SectionLabel(s.appSection),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(children: [
            GuideTarget('more.settings', child: moreRow(Icons.settings_rounded, s.settings, s.settingsSub, () => push(() => const SettingsPage()))),
            GuideTarget('more.tutorials', child: moreRow(Icons.school_rounded, t.tutorials, t.tutorialsSub, () => push(() => const TutorialsPage()))),
          ]),
        ),
        const SizedBox(height: 24),
        Center(child: Text('TupuCash $appVersion · ${s.version}', style: T.tx(12, FontWeight.w500, T.textFaint))),
      ]),
    );
  }
}

class _Shortcut extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _Shortcut({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final a = context.accent;
    return Material(
      color: T.surf1,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
          child: Column(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: a.container, borderRadius: BorderRadius.circular(15)),
              child: Icon(icon, color: a.color, size: 24),
            ),
            const SizedBox(height: 8),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: T.tx(13, FontWeight.w700, T.text)),
          ]),
        ),
      ),
    );
  }
}

/// Más → Ajustes: la hucha actual, avisos, seguridad y apariencia.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final a = context.accent;
    final settings = ref.watch(settingsProvider);
    final simple = settings.simple;
    final jar = ref.watch(currentJarProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final repo = ref.read(repositoryProvider);

    Widget segmented(List<(String, String)> items, String value, void Function(String) onChanged) => SegmentedButton<String>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: a.container,
            selectedForegroundColor: a.light,
            foregroundColor: T.textDim,
            side: BorderSide(color: T.outline),
            textStyle: T.tx(13, FontWeight.w700),
            visualDensity: VisualDensity.compact,
          ),
          segments: [for (final (k, l) in items) ButtonSegment(value: k, label: Text(l))],
          selected: {value},
          onSelectionChanged: (v) => onChanged(v.first),
        );

    Future<void> editRates() async {
      if (jar == null) return;
      final accounts = ref.read(accountsProvider).value ?? const [];
      final rates = ref.read(ratesProvider);
      final others = {for (final b in accounts) b.account.currency}..remove(jar.baseCurrency);
      for (final cur in others) {
        if (!context.mounted) return;
        final v = await askText(context, title: s.currencyRate(jar.baseCurrency, cur), initial: (rates[cur] ?? 1).toString().replaceAll('.', ','));
        final parsed = double.tryParse((v ?? '').replaceAll(',', '.'));
        if (parsed != null && parsed > 0) await repo.setRates(jar.id, {cur: parsed});
      }
    }

    Widget switchRow(IconData icon, String title, String sub, bool value, ValueChanged<bool> onChanged) => SwitchListTile(
          secondary: Icon(icon, color: T.textDim),
          title: Text(title, style: T.tx(15, FontWeight.w600, T.text)),
          subtitle: Text(sub, style: T.tx(12, FontWeight.w500, T.textDim)),
          value: value,
          onChanged: onChanged,
        );

    return Scaffold(
      appBar: AppBar(title: Text(s.settings, style: T.tx(20, FontWeight.w800, T.text)), backgroundColor: T.bg),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        if (jar != null) ...[
          SectionLabel('${s.thisJar} · ${jar.name}'),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              moreRow(Icons.edit_rounded, s.rename, jar.name, () async {
                final name = await askText(context, title: s.rename, initial: jar.name);
                if (name != null && name.isNotEmpty) await repo.renameJar(jar.id, name);
              }),
              if (!simple) moreRow(Icons.currency_exchange_rounded, s.currencies, '${s.mainCurrency}: ${jar.baseCurrency}', editRates),
              if (!simple)
                switchRow(Icons.autorenew_rounded, s.autoRates, s.autoRatesSub, repo.jarSetting(jar, 'autoRates') != false, (v) async {
                  await repo.setJarSetting(jar.id, 'autoRates', v);
                  if (v) await ref.read(investmentsProvider).refreshRates(force: true);
                }),
              if (!simple)
                switchRow(Icons.trending_up_rounded, s.investmentAsExpense, s.investmentAsExpenseSub, repo.investmentAsExpenseOf(jar),
                    (v) => repo.setInvestmentAsExpense(jar.id, v)),
              moreRow(Icons.delete_outline_rounded, s.deleteJar, null, () => deleteJarConfirmed(context, ref, jar)),
            ]),
          ),
        ],
        SectionLabel(s.reminders),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: moreRow(Icons.notifications_active_rounded, s.reminders, s.remindersSub,
              () => Navigator.push(context, appPageRoute(builder: (_) => const RemindersPage()))),
        ),
        SectionLabel(s.security),
        const GuideTarget('set.security', child: SecurityPanel()),
        SectionLabel(s.yourData),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(children: [
            GuideTarget('set.export', child: moreRow(Icons.ios_share_rounded, s.exportDataSettings, s.exportDataSettingsSub, () => shareFullBackup(ref))),
            moreRow(Icons.settings_backup_restore_rounded, s.restoreDataSettings, s.restoreDataSettingsSub,
                () => Navigator.push(context, appPageRoute(builder: (_) => const BackupPage()))),
          ]),
        ),
        SectionLabel(s.updates),
        const UpdatesPanel(),
        SectionLabel(s.appearance),
        Panel(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(s.accent, style: T.tx(15, FontWeight.w600, T.text))),
              Text(s.accentName(settings.accent), style: T.tx(13, FontWeight.w500, T.textDim)),
            ]),
            const SizedBox(height: 14),
            AccentSwatches(selected: settings.accent, onSelect: notifier.setAccent),
            const SizedBox(height: 10),
            Text(s.accentOfJar(jar?.name ?? ''), style: T.tx(12, FontWeight.w500, T.textDim)),
            Divider(height: 28, color: T.surf3),
            Text(s.theme, style: T.tx(15, FontWeight.w600, T.text)),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: segmented([('dark', s.dark), ('light', s.light), ('auto', s.auto)], settings.theme, notifier.setTheme)),
            const SizedBox(height: 18),
            Text(s.language, style: T.tx(15, FontWeight.w600, T.text)),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: segmented([('es', 'Español'), ('en', 'English'), ('auto', s.auto)], settings.locale, notifier.setLocale),
            ),
            Divider(height: 28, color: T.surf3),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.todaySummary, style: T.tx(15, FontWeight.w600, T.text)),
              subtitle: Text(s.todaySummaryHint, style: T.tx(12, FontWeight.w500, T.textDim)),
              value: settings.todaySummary,
              onChanged: notifier.setTodaySummary,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.simpleMode, style: T.tx(15, FontWeight.w600, T.text)),
              subtitle: Text(s.simpleModeHint, style: T.tx(12, FontWeight.w500, T.textDim)),
              value: settings.simple,
              onChanged: notifier.setSimple,
            ),
            GuideTarget('set.privacy', child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.privacyMode, style: T.tx(15, FontWeight.w600, T.text)),
              subtitle: Text(s.privacyModeHint, style: T.tx(12, FontWeight.w500, T.textDim)),
              value: settings.privacy,
              onChanged: notifier.setPrivacy,
            )),
          ]),
        ),
      ]),
    );
  }
}
