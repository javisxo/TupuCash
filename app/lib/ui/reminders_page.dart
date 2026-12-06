import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/reminders.dart';
import '../l10n/strings.dart';
import '../state/notifications.dart';
import '../state/providers.dart';
import 'theme.dart';
import 'widgets.dart';

/// Más → Avisos: cada tipo (gastos, ingresos, transferencias, intereses, deudas) con su configuración.
class RemindersPage extends ConsumerStatefulWidget {
  const RemindersPage({super.key});

  @override
  ConsumerState<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends ConsumerState<RemindersPage> {
  Map<String, RemindRule>? rules;
  int? scheduled; // avisos programados ahora mismo

  @override
  void initState() {
    super.initState();
    ref.read(repositoryProvider).remindRules().then((r) {
      if (mounted) setState(() => rules = r);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _reschedule());
  }

  Future<void> _reschedule() async {
    final n = await Notifications.reschedule(ref.read(repositoryProvider), Localizations.localeOf(context).languageCode).catchError((Object _) => 0);
    if (mounted) setState(() => scheduled = n);
  }

  Future<void> _set(String kind, RemindRule r) async {
    final next = {...rules!, kind: r};
    setState(() => rules = next);
    await ref.read(repositoryProvider).setRemindRules(next);
    await _reschedule();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final rs = rules;
    return Scaffold(
      appBar: AppBar(backgroundColor: T.bg, title: Text(s.reminders, style: T.tx(20, FontWeight.w800, T.text))),
      body: rs == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                child: Text(
                  Notifications.ready ? s.remindScheduled(scheduled ?? 0) : s.remindUnavailable(Notifications.lastError ?? ''),
                  style: T.tx(13, FontWeight.w600, Notifications.ready ? T.textDim : T.warning),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
                child: Text(s.remindHourHint, style: T.tx(12, FontWeight.w500, T.textDim)),
              ),
              for (final k in remindKinds) ...[
                const SizedBox(height: 10),
                Panel(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                  child: Column(children: [
                    SwitchListTile(
                      title: Text(s.remindKindName(k), style: T.tx(15, FontWeight.w700, T.text)),
                      subtitle: Text(s.remindKindSub(k), style: T.tx(12, FontWeight.w500, T.textDim)),
                      value: rs[k]!.on,
                      onChanged: (v) => _set(k, rs[k]!.copyWith(on: v)),
                    ),
                    if (rs[k]!.on) ...[
                      ListTile(
                        title: Text(s.remindBefore, style: T.tx(14, FontWeight.w600, T.text)),
                        trailing: DropdownButton<int>(
                          value: rs[k]!.before,
                          dropdownColor: T.surf2,
                          underline: const SizedBox.shrink(),
                          items: [for (final d in const [0, 1, 2, 3, 5, 7]) DropdownMenuItem(value: d, child: Text(s.remindBeforeDays(d)))],
                          onChanged: (v) => v == null ? null : _set(k, rs[k]!.copyWith(before: v)),
                        ),
                      ),
                      SwitchListTile(
                        title: Text(s.remindSameDay, style: T.tx(14, FontWeight.w600, T.text)),
                        value: rs[k]!.sameDay,
                        onChanged: (v) => _set(k, rs[k]!.copyWith(sameDay: v)),
                      ),
                      ListTile(
                        title: Text(s.remindAt, style: T.tx(14, FontWeight.w600, T.text)),
                        trailing: Text('${rs[k]!.hour.toString().padLeft(2, '0')}:${rs[k]!.minute.toString().padLeft(2, '0')}',
                            style: T.tx(15, FontWeight.w700, context.accent.color)),
                        onTap: () async {
                          final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: rs[k]!.hour, minute: rs[k]!.minute));
                          if (t != null) await _set(k, rs[k]!.copyWith(hour: t.hour, minute: t.minute));
                        },
                      ),
                    ],
                  ]),
                ),
              ],
            ]),
    );
  }
}
