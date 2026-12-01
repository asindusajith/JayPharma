import 'dart:io';
import 'dart:typed_data';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

Future<String> extractTextFromImageBytesImpl(Uint8List imageBytes) async {
  final tempFile = File('${Directory.systemTemp.path}/jp_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg');
  await tempFile.writeAsBytes(imageBytes, flush: true);
  try {
    final inputImage = InputImage.fromFilePath(tempFile.path);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final recognized = await recognizer.processImage(inputImage);
      return recognized.text;
    } finally {
      await recognizer.close();
    }
  } finally {
    try {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    } catch (_) {}
  }
}
