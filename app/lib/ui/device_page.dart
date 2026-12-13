import '../protocol/battery.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../state/store.dart';
import 'contacts_page.dart';
import 'qr_page.dart';
import 'settings_page.dart';
import 'update_page.dart';
import 'wifi_page.dart';
import 'widgets.dart';

class DevicePage extends StatelessWidget {
  const DevicePage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final link = context.watch<BleLink>();
    final info = store.info;
    final st = store.status;
    final l = context.l10n;
    String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final rows = <(String, String)>[
      if (info != null) ...[
        (l.rowName, info.name),
        (l.rowAddress, info.id.canonical.replaceFirst('everymesh:', '')),
        (l.rowPublicKey, hex(info.publicKey)),
        (l.rowRole, roleName(l, info.role)),
        (l.rowFirmware, info.firmware),
        (l.rowRadio, radioSummary(l, info)),
      ],
      if (st != null) ...[
        (l.rowMode, st.mode.localized(l)),
        (l.rowBattery, st.batteryMv == 0 ? l.batteryNoGauge : '${l.volts((st.batteryMv / 1000).toStringAsFixed(2))} · ${batteryPercentFromMv(st.batteryMv)}%${st.batteryMv > 4200 ? ' (USB)' : ''}'),
        (l.rowUptime, l.uptimeValue('${st.uptimeS ~/ 3600}', '${(st.uptimeS ~/ 60) % 60}', '${st.uptimeS % 60}')),
        (l.rowNeighbours, '${st.neighbors}'),
        (l.rowFrames, l.framesRxTx('${st.rxFrames}', '${st.txFrames}')),
        (l.rowDutyCycle, '${(st.dutyPermille / 10).toStringAsFixed(1)} %'),
        (l.rowLastSignal, l.signalWithSnr('${st.lastRssiDbm}', (st.lastSnrQ / 4).toStringAsFixed(1))),
      ],
      (l.rowLink, '${link.state.localized(l)} · ${link.deviceName} · MTU ${link.mtu}'),
    ];
    return ListView(padding: const EdgeInsets.all(12), children: [
      Row(children: [
        Image.asset('assets/everymesh-logo.png', height: 36),
        const Spacer(),
        Chip(avatar: Icon(link.state == LinkState.connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled, size: 16), label: Text(link.state.localized(l))),
      ]),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 120, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
                  Expanded(child: SelectableText(v, style: const TextStyle(fontSize: 13))),
                ]),
              ),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        FilledButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsPage())), icon: const Icon(Icons.tune), label: Text(l.settings)),
        FilledButton.tonalIcon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyQrPage())), icon: const Icon(Icons.qr_code_2), label: Text(l.myQr)),
        FilledButton.tonalIcon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ContactsPage())), icon: const Icon(Icons.contacts_outlined), label: Text(l.contacts)),
        FilledButton.tonalIcon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WifiPage())), icon: const Icon(Icons.wifi), label: Text(l.wifi)),
        FilledButton.tonalIcon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())), icon: const Icon(Icons.system_update_alt), label: Text(l.updates)),
        OutlinedButton.icon(onPressed: link.state == LinkState.connected ? () => _calibrateBattery(context, store) : null, icon: const Icon(Icons.battery_std), label: Text(l.batteryCalButton)),
        OutlinedButton.icon(onPressed: () => _rename(context, store), icon: const Icon(Icons.edit_outlined), label: Text(l.rename)),
        OutlinedButton.icon(onPressed: store.refresh, icon: const Icon(Icons.refresh), label: Text(l.refresh)),
        OutlinedButton.icon(onPressed: store.forgetDevice, icon: const Icon(Icons.bluetooth_disabled), label: Text(l.disconnect)),
      ]),
      const SizedBox(height: 16),
      Text(l.events, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      if (store.log.isEmpty) const Text('-', style: TextStyle(color: kUnknown)),
      for (final l in store.log.reversed.take(60)) Text(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
    ]);
  }

  Future<void> _rename(BuildContext context, Store store) async {
    final ctl = TextEditingController(text: store.info?.name ?? '');
    final l = context.l10n;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.nodeNameTitle),
        content: TextField(controller: ctl, maxLength: 31, autofocus: true, decoration: InputDecoration(hintText: l.nodeNameHint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(l.save)),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) await store.setName(name);
  }

  Future<void> _calibrateBattery(BuildContext context, Store store) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    var permille = store.batteryCalPermille;
    var rawMv = store.batteryRawMv;
    var displayMode = store.batteryDisplayMode;
    try {
      final res = await store.loadBatteryCal();
      permille = res.permille;
      rawMv = res.rawMv;
      displayMode = res.displayMode;
    } catch (_) {
      rawMv = store.status?.batteryMv ?? 0;
    }
    if (!context.mounted) return;
    final actualCtl = TextEditingController();
    final saved = await showDialog<({int permille, int displayMode})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final calMv = (rawMv * permille / 1000.0).round();
          final pct = calMv >= 2600 ? batteryPercentFromMv(calMv) : null;
          return AlertDialog(
            title: Text(l.batteryCalTitle),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.batteryCalCurrent(
                  rawMv == 0 ? '-' : (rawMv / 1000).toStringAsFixed(2),
                  calMv == 0 ? '-' : (calMv / 1000).toStringAsFixed(2),
                  pct == null ? '-' : '$pct%',
                )),
                const SizedBox(height: 12),
                TextField(
                  controller: actualCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: l.batteryCalActualV,
                    hintText: '4.10',
                    suffixIcon: IconButton(
                      tooltip: l.ok,
                      icon: const Icon(Icons.calculate_outlined),
                      onPressed: () {
                        final v = double.tryParse(actualCtl.text.trim().replaceAll(',', '.'));
                        if (v != null && v > 2.5 && v < 5.0 && rawMv > 500) {
                          final p = ((v * 1000.0 / rawMv) * 1000.0).round().clamp(700, 1300);
                          setDlg(() => permille = p);
                        }
                      },
                    ),
                  ),
                  onSubmitted: (txt) {
                    final v = double.tryParse(txt.trim().replaceAll(',', '.'));
                    if (v != null && v > 2.5 && v < 5.0 && rawMv > 500) {
                      final p = ((v * 1000.0 / rawMv) * 1000.0).round().clamp(700, 1300);
                      setDlg(() => permille = p);
                    }
                  },
                ),
                const SizedBox(height: 12),
                Text('${l.batteryCalFactor}: ${(permille / 1000).toStringAsFixed(3)}×'),
                Slider(
                  value: permille.clamp(700, 1300).toDouble(),
                  min: 700,
                  max: 1300,
                  divisions: 120,
                  label: '${(permille / 1000).toStringAsFixed(3)}×',
                  onChanged: (v) => setDlg(() => permille = v.round()),
                ),
                TextButton(
                  onPressed: () => setDlg(() => permille = 1000),
                  child: Text(l.batteryCalReset),
                ),
                const SizedBox(height: 8),
                Text(l.batteryDisplayLabel),
                const SizedBox(height: 6),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: 1, label: Text(l.batteryDisplayPercent), icon: const Icon(Icons.percent, size: 16)),
                    ButtonSegment(value: 0, label: Text(l.batteryDisplayIcon), icon: const Icon(Icons.battery_full, size: 16)),
                  ],
                  selected: {displayMode},
                  onSelectionChanged: (sel) => setDlg(() => displayMode = sel.first),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
              FilledButton(onPressed: () => Navigator.pop(ctx, (permille: permille, displayMode: displayMode)), child: Text(l.save)),
            ],
          );
        },
      ),
    );
    actualCtl.dispose();
    if (saved == null || !context.mounted) return;
    try {
      await store.setBatteryCal(saved.permille, displayMode: saved.displayMode);
      messenger.showSnackBar(SnackBar(content: Text(l.batteryCalSaved((saved.permille / 1000).toStringAsFixed(3)))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    }
  }
}
