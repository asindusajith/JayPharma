import 'dart:typed_data';
import 'ocr_matcher.dart';
import 'ocr_service_mobile.dart' if (dart.library.js_interop) 'ocr_service_web.dart';

class OcrService {
  static Future<OcrVerificationResult> verifyInvoiceFromImage({
    required Uint8List imageBytes,
    required String targetInvoiceNo,
  }) async {
    try {
      final rawText = await extractTextFromImageBytesImpl(imageBytes);
      return OcrInvoiceMatcher.verify(
        targetInvoiceNo: targetInvoiceNo,
        rawOcrText: rawText,
      );
    } catch (e) {
      return OcrVerificationResult(
        status: OcrMatchStatus.lowConfidence,
        targetInvoiceNo: targetInvoiceNo,
        fullText: '',
        message: 'OCR engine could not read this scan ($e). Please rescan or request manual verification.',
      );
    }
  }
}
