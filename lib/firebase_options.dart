import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      default:
        return web;
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDpG7SZFvx0k0SNgHTD5YSs35l89TiHh28',
    appId: '1:433026103909:web:6ab2724d2e265f8a30a48c',
    messagingSenderId: '433026103909',
    projectId: 'recreaerp',
    authDomain: 'recreaerp.firebaseapp.com',
    storageBucket: 'recreaerp.firebasestorage.app',
    measurementId: 'G-YBMZ9ZW3BW',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyB4ioq7vCMT2itt7L5imcwRN4BV45LkmPQ',
    appId: '1:433026103909:android:faa60bea830e8fe130a48c',
    messagingSenderId: '433026103909',
    projectId: 'recreaerp',
    storageBucket: 'recreaerp.firebasestorage.app',
  );

  static const String webVapidKey =
      'BMJCJC8cFnm9y7hPgk4IzxlKZPHWqDzvwnbMfYjUJ05XtP0F6oWtqn2-pIaMdK2tVM39YRKauaSc62QXEyJaUKs';
}
