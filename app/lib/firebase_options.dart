import 'package:firebase_core/firebase_core.dart';

/// Values from android/app/google-services.json (project taskmania-3add2).
/// The Linux build will use the same apiKey/projectId via the REST/firedart client.
class FirebaseConfig {
  static const projectId = 'taskmania-3add2';
  static const apiKey = 'AIzaSyDwcWRkEakkyl1-5Dvra24ca_rTUra3vsI';

  static const android = FirebaseOptions(
    apiKey: apiKey,
    appId: '1:124875950689:android:38fe700edb2ccd0a8ef820',
    messagingSenderId: '124875950689',
    projectId: projectId,
    storageBucket: 'taskmania-3add2.firebasestorage.app',
  );
}
