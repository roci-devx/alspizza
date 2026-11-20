import 'package:firebase_core/firebase_core.dart';

/// The Firebase project used for push notifications (values from google-services.json,
/// which is safe to ship inside the app). Push stays off while these are empty.
abstract final class FirebaseConfig {
  static const projectId = 'als-pizza-apps';
  static const senderId = '940917482712'; // project_number
  static const apiKey = 'AIzaSyDXmyGjHLTGEnVKMPHvBHJv_yK2RUkGHc0'; // client[].api_key[].current_key

  /// mobilesdk_app_id for each Android app.
  static const androidAppIds = <String, String>{
    'customer': '1:940917482712:android:bff1f92c3836fa7775e3ad', // com.alspizza.customer
    'owner': '1:940917482712:android:bfa9a39a46fb317b75e3ad', // com.alspizza.owner
    'kitchen': '1:940917482712:android:93eb356fee04fcfe75e3ad', // com.alspizza.kitchen
    'driver': '1:940917482712:android:236b1031bc05c39975e3ad', // com.alspizza.driver
  };

  static bool isSetFor(String app) => projectId.isNotEmpty && apiKey.isNotEmpty && (androidAppIds[app] ?? '').isNotEmpty;

  static FirebaseOptions options(String app) =>
      FirebaseOptions(apiKey: apiKey, appId: androidAppIds[app]!, messagingSenderId: senderId, projectId: projectId);
}
