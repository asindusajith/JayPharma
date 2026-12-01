enum OcrMatchStatus {
  matched,
  mismatch,
  lowConfidence,
}

class OcrVerificationResult {
  final OcrMatchStatus status;
  final String targetInvoiceNo;
  final String? detectedInvoiceNo;
  final String fullText;
  final String message;

  const OcrVerificationResult({
    required this.status,
    required this.targetInvoiceNo,
    this.detectedInvoiceNo,
    required this.fullText,
    required this.message,
  });

  bool get isMatched => status == OcrMatchStatus.matched;
}

class OcrInvoiceMatcher {
  static String _normalizeAlnum(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static String _normalizeDigitsConfused(String input) {
    return input
        .toUpperCase()
        .replaceAll('O', '0')
        .replaceAll('Q', '0')
        .replaceAll('D', '0')
        .replaceAll('I', '1')
        .replaceAll('L', '1')
        .replaceAll('Z', '2')
        .replaceAll('S', '5')
        .replaceAll('B', '8');
  }

  static OcrVerificationResult verify({
    required String targetInvoiceNo,
    required String rawOcrText,
  }) {
    final cleanTarget = _normalizeAlnum(targetInvoiceNo);
    final trimmedOcr = rawOcrText.trim();

    if (trimmedOcr.length < 6) {
      return OcrVerificationResult(
        status: OcrMatchStatus.lowConfidence,
        targetInvoiceNo: targetInvoiceNo,
        fullText: rawOcrText,
        message: 'OCR could not read text clearly from the scan. Please rescan in brighter lighting or request authorised manual verification.',
      );
    }

    final ocrAlnum = _normalizeAlnum(trimmedOcr);

    // 1. Direct alphanumeric match anywhere in OCR output
    if (cleanTarget.isNotEmpty && ocrAlnum.contains(cleanTarget)) {
      return OcrVerificationResult(
        status: OcrMatchStatus.matched,
        targetInvoiceNo: targetInvoiceNo,
        detectedInvoiceNo: targetInvoiceNo,
        fullText: rawOcrText,
        message: 'Invoice number "$targetInvoiceNo" verified cleanly.',
      );
    }

    // 2. Digit-confusion tolerant match when target has >= 4 digits
    final targetDigits = targetInvoiceNo.replaceAll(RegExp(r'[^0-9]'), '');
    if (targetDigits.length >= 4) {
      final confusedOcr = _normalizeAlnum(_normalizeDigitsConfused(trimmedOcr));
      final confusedTarget = _normalizeAlnum(_normalizeDigitsConfused(targetInvoiceNo));
      if (confusedOcr.contains(confusedTarget) || confusedOcr.contains(targetDigits)) {
        return OcrVerificationResult(
          status: OcrMatchStatus.matched,
          targetInvoiceNo: targetInvoiceNo,
          detectedInvoiceNo: targetInvoiceNo,
          fullText: rawOcrText,
          message: 'Invoice number "$targetInvoiceNo" verified via OCR.',
        );
      }
    }

    // 3. Look for candidate invoice numbers in OCR text to detect clear mismatch vs unreadable
    final candidates = <String>[];

    // Pattern A: INV-2026-00125 / INV NO: 30022 / INVOICE # 30046
    final labeledRegex = RegExp(
      r'(?:INV(?:OICE)?\s*(?:NO\.?|NUM(?:BER)?|#|:)?\s*[:#\-]?\s*)([A-Z0-9][A-Z0-9\-/]{3,20})',
      caseSensitive: false,
    );
    for (final m in labeledRegex.allMatches(trimmedOcr)) {
      final val = m.group(1)?.trim() ?? '';
      if (RegExp(r'\d{4,}').hasMatch(val)) {
        candidates.add(val);
      }
    }

    // Pattern B: Structured INV-... codes or 5-8 digit invoice numbers
    final tokenRegex = RegExp(r'\b(?:INV[-/]?[0-9]{2,4}[-/]?[0-9]{3,8}|\d{5,8})\b', caseSensitive: false);
    for (final m in tokenRegex.allMatches(trimmedOcr)) {
      final val = m.group(0)?.trim() ?? '';
      if (val.isNotEmpty && !candidates.contains(val)) {
        candidates.add(val);
      }
    }

    if (candidates.isNotEmpty) {
      final primaryDetected = candidates.first;
      return OcrVerificationResult(
        status: OcrMatchStatus.mismatch,
        targetInvoiceNo: targetInvoiceNo,
        detectedInvoiceNo: primaryDetected,
        fullText: rawOcrText,
        message: 'Invoice mismatch detected! Selected invoice is "$targetInvoiceNo", but scan shows "$primaryDetected".',
      );
    }

    return OcrVerificationResult(
      status: OcrMatchStatus.lowConfidence,
      targetInvoiceNo: targetInvoiceNo,
      fullText: rawOcrText,
      message: 'Could not confidently identify the printed invoice number. Please rescan clearly or request authorised manual verification.',
    );
  }
}
