import 'dart:js_interop';

@JS('navigator.vibrate')
external bool _buzz(int ms);
bool webBuzz() {
  try {
    return _buzz(18);
  } catch (_) {
    return false;
  }
}
