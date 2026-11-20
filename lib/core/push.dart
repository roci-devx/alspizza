import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'firebase_config.dart';

/// Push notifications (Firebase Cloud Messaging), Android for now.
///
/// After sign-in each app registers this phone with the API; the server then sends
/// "New delivery", "New order", "Your order is ready"… which Android shows even when
/// the app is closed. While an app is open it already updates live over WebSockets,
/// so foreground pushes are simply ignored (no double alerts).
///
/// We deliberately stay on FCM registration tokens (getToken/onTokenRefresh): the API
/// sends with the HTTP v1 `message.token` target. firebase_messaging 17 marks these
/// deprecated in favour of installation-ID (FID) "direct send", but tokens still work.
abstract final class Push {
  static StreamSubscription<String>? _refresh;

  static bool _supported(String app) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android && FirebaseConfig.isSetFor(app);

  /// [app] is one of customer | owner | kitchen | driver. Never throws.
  static Future<void> register(ApiClient api, String app) async {
    if (!_supported(app)) return;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: FirebaseConfig.options(app));
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(); // Android 13+ asks "Allow notifications?"
      final token = await messaging.getToken(); // ignore: deprecated_member_use
      if (token == null) return;
      await api.post('/push/register', {'token': token, 'app': app, 'platform': 'android'});
      await _refresh?.cancel();
      _refresh = messaging.onTokenRefresh.listen( // ignore: deprecated_member_use
        (t) => api.post('/push/register', {'token': t, 'app': app, 'platform': 'android'}).catchError((Object _) => <String, dynamic>{}),
      );
    } catch (e) {
      debugPrint('[push] not registered: $e');
    }
  }

  /// On sign-out, so this phone stops getting that account's notifications. Never throws.
  static Future<void> unregister(ApiClient api) async {
    if (kIsWeb || Firebase.apps.isEmpty) return;
    try {
      await _refresh?.cancel();
      _refresh = null;
      final token = await FirebaseMessaging.instance.getToken(); // ignore: deprecated_member_use
      if (token != null) await api.post('/push/unregister', {'token': token});
    } catch (_) {}
  }
}
