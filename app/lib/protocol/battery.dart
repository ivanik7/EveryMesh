/// Battery state of charge like Meshtastic's AnalogBatteryLevel (power.h
/// OCV_ARRAY, single-cell Li-ion), same table as the node firmware.
const List<int> ocvMv = [4190, 4050, 3990, 3890, 3800, 3720, 3630, 3530, 3420, 3300, 3100];

int batteryPercentFromMv(int mv) {
  for (var i = 0; i < ocvMv.length; i++) {
    if (ocvMv[i] <= mv) {
      if (i == 0) return 100;
      final soc = 100.0 / 10.0 * (10.0 - i + (mv - ocvMv[i]) / (ocvMv[i - 1] - ocvMv[i]));
      return soc.clamp(0, 100).toInt();
    }
  }
  return 0;
}
