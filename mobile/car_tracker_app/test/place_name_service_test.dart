import 'package:car_tracker_app/place_name_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parsePlaceName', () {
    test('preferă satul/comuna', () {
      expect(
        parsePlaceName(const {
          'address': {
            'village': 'Comuna Test',
            'county': 'Județul Test',
          },
        }),
        'Comuna Test',
      );
    });

    test('folosește orașul când satul lipsește', () {
      expect(
        parsePlaceName(const {
          'address': {'town': 'Orașul Test'},
        }),
        'Orașul Test',
      );
    });

    test('are fallback pe display_name', () {
      expect(
        parsePlaceName(const {
          'display_name': 'Localitatea Test, Județul Test, România',
        }),
        'Localitatea Test',
      );
    });

    test('răspuns fără adresă produce null', () {
      expect(parsePlaceName(const {}), isNull);
    });
  });

  test('sumarul localităților este prietenos', () {
    const names = PlaceNames(
      startPlace: 'Comuna A',
      endPlace: 'Orașul B',
    );
    expect(names.summary, 'Comuna A → Orașul B');
    expect(const PlaceNames().summary, contains('necunoscută'));
  });
}
