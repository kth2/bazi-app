import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Opens the browser's file chooser and reads the chosen file as text.
Future<String?> pickJsonFile() {
  final done = Completer<String?>();
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..accept = 'application/json,.json'
    ..style.display = 'none';

  void finish(FutureOr<String?> value) {
    input.remove();
    if (!done.isCompleted) done.complete(value);
  }

  input.addEventListener(
    'change',
    (web.Event _) {
      final file = input.files?.item(0);
      finish(file?.text().toDart.then((t) => t.toDart));
    }.toJS,
  );
  input.addEventListener('cancel', (web.Event _) {
    finish(null);
  }.toJS);
  web.document.body!.appendChild(input);
  input.click();
  return done.future;
}

Future<void> requestPersistentStorage() async {
  try {
    await web.window.navigator.storage.persist().toDart;
  } catch (_) {
    // Older browsers have no such API; the backup reminder still applies.
  }
}
