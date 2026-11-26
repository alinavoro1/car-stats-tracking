/// Setări care pot fi modificate fără a rescrie logica aplicației.
class AppConfig {
  AppConfig._();

  /// Adresa API-ului, configurabilă la build:
  /// `--dart-define=API_BASE_URL=http://<host>:8000/api/v1`
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000/api/v1',
  );

  /// GPS-11: actualizare la cel mult 2 secunde sau 5 metri, ca harta live
  /// să reflecte poziția reală. Consumul de baterie crește față de 5 s/10 m;
  /// valorile sunt documentate în documentation/decisions.md.
  static const Duration locationInterval = Duration(seconds: 2);
  static const int locationDistanceFilterMeters = 5;

  /// Punctele se trimit în loturi (CLAUDE.md, secțiunea 4).
  static const int syncBatchSize = 200;

  /// TRIP-10: serviciul de rutare pentru intervalele fără semnal.
  /// Poate fi înlocuit la build cu `--dart-define=OSRM_BASE_URL=...`.
  static const String osrmBaseUrl = String.fromEnvironment(
    'OSRM_BASE_URL',
    defaultValue: 'https://router.project-osrm.org',
  );
  static const Duration routeRequestTimeout = Duration(seconds: 8);
}
