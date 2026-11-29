import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../firebase_options.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (_) {}
}

class PushNotificationService {
  static bool _initialized = false;

  static Future<void> initialize() async {
    if (_initialized) return;
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );

      if (!kIsWeb) {
        FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      }

      final messaging = FirebaseMessaging.instance;

      // Solicitar permisos de notificación en Android 13+, iOS y Web
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      // Escuchar renovación automática del token
      messaging.onTokenRefresh.listen((newToken) {
        _saveTokenToProfile(newToken);
      });

      // Guardar token si ya hay sesión iniciada
      await syncTokenForCurrentUser();

      // Escuchar cambios de sesión de Supabase para registrar el token al hacer login
      Supabase.instance.client.auth.onAuthStateChange.listen((data) {
        if (data.event == AuthChangeEvent.signedIn ||
            data.event == AuthChangeEvent.initialSession) {
          syncTokenForCurrentUser();
        }
      });

      _initialized = true;
    } catch (e) {
      debugPrint('PushNotificationService init warning: $e');
    }
  }

  static Future<void> syncTokenForCurrentUser() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final messaging = FirebaseMessaging.instance;
      final token = kIsWeb
          ? await messaging.getToken(vapidKey: DefaultFirebaseOptions.webVapidKey)
          : await messaging.getToken();

      if (token != null && token.isNotEmpty) {
        await _saveTokenToProfile(token);
      }
    } catch (e) {
      debugPrint('PushNotificationService syncToken warning: $e');
    }
  }

  static Future<void> _saveTokenToProfile(String token) async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      await Supabase.instance.client
          .from('profiles')
          .update({'fcm_token': token})
          .eq('id', user.id);
    } catch (e) {
      debugPrint('Error saving fcm_token: $e');
    }
  }
}
