import 'dart:math' as math;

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
        .replaceAll('|', '1')
        .replaceAll('!', '1')
        .replaceAll('Z', '2')
        .replaceAll('S', '5')
        .replaceAll(r'$', '5')
        .replaceAll('G', '6')
        .replaceAll('B', '8');
  }

  static bool _looksLikeDate(String raw) {
    final trimmed = raw.trim();
    if (RegExp(r'^\d{1,2}[/\-.]\d{1,2}[/\-.]\d{2,4}$').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'^\d{4}[/\-.]\d{1,2}[/\-.]\d{1,2}$').hasMatch(trimmed)) {
      return true;
    }
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 8 && RegExp(r'^\d{8}$').hasMatch(trimmed)) {
      // Check DDMMYYYY or MMDDYYYY
      final d1 = int.tryParse(digits.substring(0, 2)) ?? 0;
      final m1 = int.tryParse(digits.substring(2, 4)) ?? 0;
      final y1 = int.tryParse(digits.substring(4, 8)) ?? 0;
      if (y1 >= 1990 && y1 <= 2099 && m1 >= 1 && m1 <= 12 && d1 >= 1 && d1 <= 31) {
        return true;
      }
      if (y1 >= 1990 && y1 <= 2099 && d1 >= 1 && d1 <= 12 && m1 >= 1 && m1 <= 31) {
        return true;
      }
      // Check YYYYMMDD
      final y2 = int.tryParse(digits.substring(0, 4)) ?? 0;
      final m2 = int.tryParse(digits.substring(4, 6)) ?? 0;
      final d2 = int.tryParse(digits.substring(6, 8)) ?? 0;
      if (y2 >= 1990 && y2 <= 2099 && m2 >= 1 && m2 <= 12 && d2 >= 1 && d2 <= 31) {
        return true;
      }
    }
    return false;
  }

  static bool _looksLikePhoneNumber(String raw, String cleanTarget) {
    final digits = raw.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if ((digits.length == 9 || digits.length == 10) && digits.startsWith('0')) {
      final targetLooksLikePhone =
          (cleanTarget.length == 9 || cleanTarget.length == 10) && cleanTarget.startsWith('0');
      return !targetLooksLikePhone;
    }
    return false;
  }

  static int _levenshtein(String a, String b) {
    final int m = a.length;
    final int n = b.length;
    if (m == 0) return n;
    if (n == 0) return m;
    List<int> prev = List<int>.generate(n + 1, (j) => j);
    List<int> curr = List<int>.filled(n + 1, 0);
    for (int i = 1; i <= m; i++) {
      curr[0] = i;
      for (int j = 1; j <= n; j++) {
        final int cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  static bool _matchesLongDotMatrixInvoice({
    required String cleanTarget,
    required String confusedTarget,
    required String trimmedOcr,
    required String confusedOcr,
  }) {
    if (cleanTarget.length < 8) return false;

    // 2b-i. Trailing serial (>= 6 digits) + leading numeric prefix anchor (>= 4 digits)
    final trailingMatch = RegExp(r'(\d{6,})$').firstMatch(cleanTarget);
    final prefixMatch = RegExp(r'^(\d{4,})').firstMatch(cleanTarget);
    if (cleanTarget.length >= 10 && trailingMatch != null && prefixMatch != null) {
      final trailingDigits = _normalizeDigitsConfused(trailingMatch.group(1)!);
      final prefixDigits = _normalizeDigitsConfused(prefixMatch.group(1)!);
      int searchFrom = 0;
      while (true) {
        final idx = confusedOcr.indexOf(trailingDigits, searchFrom);
        if (idx == -1) break;
        final winStart = math.max(0, idx - 10);
        final window = confusedOcr.substring(winStart, idx);
        // Count how many leading prefix digits match in order within preceding 10 chars
        int matchedPrefix = 0;
        int pIdx = 0;
        for (int i = 0; i < window.length && pIdx < prefixDigits.length; i++) {
          if (window[i] == prefixDigits[pIdx]) {
            matchedPrefix++;
            pIdx++;
          }
        }
        if (matchedPrefix >= 3) {
          return true;
        }
        searchFrom = idx + 1;
      }
    }

    // 2b-ii. Near-exact token/window match guarded by exact last 4 digits
    final targetDigitsOnly = cleanTarget.replaceAll(RegExp(r'[^0-9]'), '');
    if (targetDigitsOnly.length >= 4) {
      final last4 = _normalizeDigitsConfused(
        targetDigitsOnly.substring(targetDigitsOnly.length - 4),
      );
      final int maxDist = cleanTarget.length >= 11 ? 2 : 1;
      final int minLen = cleanTarget.length - 1;
      final int maxLen = cleanTarget.length + 1;

      // Candidate tokens from raw OCR (allowing $ or | inside token before confusion-norm)
      final rawTokens = trimmedOcr.split(RegExp(r'[\s,;:\n\r]+'));
      for (final rawTok in rawTokens) {
        final tok = _normalizeAlnum(_normalizeDigitsConfused(rawTok));
        if (tok.length >= minLen && tok.length <= maxLen && tok.endsWith(last4)) {
          if (_levenshtein(tok, confusedTarget) <= maxDist) {
            return true;
          }
        }
      }

      // Sliding window of exact target length over confusedOcr (catches missing/extra space splits)
      final int winLen = confusedTarget.length;
      if (confusedOcr.length >= winLen) {
        for (int i = 0; i <= confusedOcr.length - winLen; i++) {
          final slice = confusedOcr.substring(i, i + winLen);
          if (slice.endsWith(last4) && _levenshtein(slice, confusedTarget) <= maxDist) {
            return true;
          }
        }
      }
    }

    return false;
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
        message:
            'OCR could not read text clearly from the scan. Please rescan in brighter lighting or request authorised manual verification.',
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
    final confusedOcr = _normalizeAlnum(_normalizeDigitsConfused(trimmedOcr));
    final confusedTarget = _normalizeAlnum(_normalizeDigitsConfused(targetInvoiceNo));

    if (targetDigits.length >= 4) {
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

    // 2b. Safe dot-matrix match for long alphanumeric/serial invoice codes
    if (_matchesLongDotMatrixInvoice(
      cleanTarget: cleanTarget,
      confusedTarget: confusedTarget,
      trimmedOcr: trimmedOcr,
      confusedOcr: confusedOcr,
    )) {
      return OcrVerificationResult(
        status: OcrMatchStatus.matched,
        targetInvoiceNo: targetInvoiceNo,
        detectedInvoiceNo: targetInvoiceNo,
        fullText: rawOcrText,
        message: 'Invoice number "$targetInvoiceNo" verified via OCR.',
      );
    }

    // 3. Look for genuine candidate invoice numbers (excluding dates, phones, & amounts)
    final candidates = <String>[];

    void addCandidate(String rawVal) {
      final val = rawVal.trim();
      if (val.isEmpty) return;
      if (_looksLikeDate(val) || _looksLikePhoneNumber(val, cleanTarget)) return;
      final normVal = _normalizeAlnum(_normalizeDigitsConfused(val));
      if (normVal == confusedTarget) return;
      if (!candidates.contains(val)) {
        candidates.add(val);
      }
    }

    // Pattern A: Explicit INV NO / INVOICE # / INV NUM labels
    final labeledRegex = RegExp(
      r'(?:INV(?:OICE)?\s*(?:NO\.?|NUM(?:BER)?|#)\s*[:#\-]?\s*)([A-Z0-9][A-Z0-9\-/]{3,22})',
      caseSensitive: false,
    );
    for (final m in labeledRegex.allMatches(trimmedOcr)) {
      final val = m.group(1)?.trim() ?? '';
      if (RegExp(r'\d{4,}').hasMatch(val)) {
        addCandidate(val);
      }
    }

    // Pattern B: Structured INV-... codes or distributor codes like 28690DS1075779
    final tokenRegex = RegExp(
      r'\b(?:INV[-/]?[0-9]{2,4}[-/]?[0-9]{3,8}|\d{4,6}[A-Z]{2,3}\d{5,9})\b',
      caseSensitive: false,
    );
    for (final m in tokenRegex.allMatches(trimmedOcr)) {
      addCandidate(m.group(0) ?? '');
    }

    if (candidates.isNotEmpty) {
      final primaryDetected = candidates.first;
      return OcrVerificationResult(
        status: OcrMatchStatus.mismatch,
        targetInvoiceNo: targetInvoiceNo,
        detectedInvoiceNo: primaryDetected,
        fullText: rawOcrText,
        message:
            'Invoice mismatch detected! Selected invoice is "$targetInvoiceNo", but scan shows "$primaryDetected".',
      );
    }

    return OcrVerificationResult(
      status: OcrMatchStatus.lowConfidence,
      targetInvoiceNo: targetInvoiceNo,
      fullText: rawOcrText,
      message:
          'Could not confidently identify the printed invoice number. Please rescan clearly or request authorised manual verification.',
    );
  }
}
