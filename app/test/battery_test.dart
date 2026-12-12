import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/protocol/battery.dart';

void main() {
  test('OCV interpolation like Meshtastic', () {
    expect(batteryPercentFromMv(4250), 100);
    expect(batteryPercentFromMv(4190), 100);
    expect(batteryPercentFromMv(4100), 93);
    expect(batteryPercentFromMv(3800), 60);
    expect(batteryPercentFromMv(3100), 0);
    expect(batteryPercentFromMv(2900), 0);
  });
}
