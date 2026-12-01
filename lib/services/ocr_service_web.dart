import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('jaypharmaRunOcr')
external JSPromise<JSString>? _jaypharmaRunOcr(JSString dataUrl);

Future<String> extractTextFromImageBytesImpl(Uint8List imageBytes) async {
  try {
    final dataUrl = 'data:image/jpeg;base64,${base64Encode(imageBytes)}';
    final promise = _jaypharmaRunOcr(dataUrl.toJS);
    if (promise == null) return '';
    final jsResult = await promise.toDart;
    return jsResult.toDart;
  } catch (_) {
    return '';
  }
}
