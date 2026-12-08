import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_telemetry.dart';

void main() {
  test(
    'Christie temperature changes retain reading and update alarm level',
    () {
      final state = ChristieTelemetryState();
      void update(int status) => state.apply({
        'method': 'status:notify',
        'params': [
          {
            'group': 'TEMP',
            'idx': 1,
            'desc': 'Air Intake',
            'value': '35 °C',
            'status': status,
          },
        ],
      });
      update(1);
      expect(state.snapshot().intakeTemp, '35 °C');
      expect(state.snapshot().errors, 'WARNING: Temperature · Air Intake');
      update(2);
      expect(state.snapshot().errors, 'ERROR: Temperature · Air Intake');
      update(0);
      expect(state.snapshot().errors, isNot(contains('Air Intake')));
    },
  );
}
