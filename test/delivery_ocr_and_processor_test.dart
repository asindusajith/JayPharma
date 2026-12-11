import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jaypharma/services/ocr_matcher.dart';
import 'package:jaypharma/services/document_processor_service.dart';
import 'package:jaypharma/services/delivery_offline_queue.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OcrInvoiceMatcher', () {
    test('matches exact invoice number regardless of formatting', () {
      final result = OcrInvoiceMatcher.verify(
        targetInvoiceNo: 'INV-2026-00125',
        rawOcrText: 'JAY PHARMA (PVT) LTD\nInvoice No: INV-2026-00125\nCustomer: A Plus Pharmacy',
      );
      expect(result.status, OcrMatchStatus.matched);
      expect(result.isMatched, isTrue);
    });

    test('matches when OCR confuses O/0 or I/1 in numeric part', () {
      final result = OcrInvoiceMatcher.verify(
        targetInvoiceNo: '30022',
        rawOcrText: 'TAX INVOICE\nInv No: 3OO22\nTotal Rs. 4,500.00',
      );
      expect(result.status, OcrMatchStatus.matched);
      expect(result.isMatched, isTrue);
    });

    test('detects mismatch when different invoice number is scanned', () {
      final result = OcrInvoiceMatcher.verify(
        targetInvoiceNo: 'INV-2026-00125',
        rawOcrText: 'JAY PHARMA (PVT) LTD\nInvoice No: INV-2026-00999\nAmount: 12000',
      );
      expect(result.status, OcrMatchStatus.mismatch);
      expect(result.isMatched, isFalse);
      expect(result.detectedInvoiceNo, 'INV-2026-00999');
    });

    test('returns lowConfidence when OCR text is empty or too short', () {
      final result = OcrInvoiceMatcher.verify(
        targetInvoiceNo: 'INV-2026-00125',
        rawOcrText: '   ',
      );
      expect(result.status, OcrMatchStatus.lowConfidence);
      expect(result.isMatched, isFalse);
    });

    test('does not falsely flag invoice date or phone number as invoice mismatch', () {
      final result = OcrInvoiceMatcher.verify(
        targetInvoiceNo: '28690DS1075778',
        rawOcrText: 'Wayamba Distributors\n0322259385\nInvoice Date : 26/10/2026\n26102026\nNett Invoice Value 105,909.75',
      );
      expect(result.status, OcrMatchStatus.lowConfidence);
      expect(result.isMatched, isFalse);
    });

    test('matches garbled dot-matrix readings of long alphanumeric invoice code', () {
      const variants = [
        'Invoice No : 286900S1075778',
        'Invoice No : 28690D51075778',
        r'Invoice No : 28690U$1075778',
        'Invoice No : 28890DS1075778',
        'Invoice No : 28690DS1O75778',
      ];
      for (final raw in variants) {
        final result = OcrInvoiceMatcher.verify(
          targetInvoiceNo: '28690DS1075778',
          rawOcrText: 'Wayamba Distributors\n$raw\nInvoice Date: 26/10/2026',
        );
        expect(result.status, OcrMatchStatus.matched, reason: 'Failed to match "$raw"');
        expect(result.isMatched, isTrue);
      }
    });

    test('still strictly blocks genuine wrong invoice numbers', () {
      const wrongVariants = [
        'Invoice No : 28690DS1075779',
        'Invoice No : 28690DS1075999',
        'Invoice No : INV-2026-00999',
      ];
      for (final raw in wrongVariants) {
        final result = OcrInvoiceMatcher.verify(
          targetInvoiceNo: '28690DS1075778',
          rawOcrText: 'Wayamba Distributors\n$raw\nInvoice Date: 26/10/2026',
        );
        expect(result.status, OcrMatchStatus.mismatch, reason: 'Failed to block "$raw"');
        expect(result.isMatched, isFalse);
      }
    });
  });

  group('DocumentProcessorService', () {
    test('buildOcrHeaderCrop returns upscaled padded JPEG', () async {
      final canvas = img.Image(width: 900, height: 1200);
      img.fill(canvas, color: img.ColorRgb8(210, 210, 210));
      img.fillRect(
        canvas,
        x1: 300,
        y1: 200,
        x2: 600,
        y2: 240,
        color: img.ColorRgb8(40, 40, 40),
      );
      final warpedBytes = Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
      final cropBytes = await DocumentProcessorService.buildOcrHeaderCrop(warpedBytes);
      final decoded = img.decodeImage(cropBytes)!;

      expect(decoded.width, 1848); // 1800 + 24*2 white margin
      expect(decoded.height, greaterThan(100));
    });
    test('processes raw page image and builds clean A4 PDF bytes', () async {
      final canvas = img.Image(width: 240, height: 320);
      img.fill(canvas, color: img.ColorRgb8(40, 40, 40));
      img.fillRect(
        canvas,
        x1: 20,
        y1: 20,
        x2: 220,
        y2: 300,
        color: img.ColorRgb8(245, 245, 245),
      );
      img.drawLine(
        canvas,
        x1: 40,
        y1: 250,
        x2: 180,
        y2: 255,
        color: img.ColorRgb8(20, 40, 140),
        thickness: 3,
      );
      final rawBytes = Uint8List.fromList(img.encodeJpg(canvas));

      final processed = await DocumentProcessorService.processScannedPage(rawBytes);
      expect(processed.cleanedImageBytes, isNotEmpty);
      expect(processed.detectedCorners.length, 4);
      expect(processed.width, greaterThan(0));
      expect(processed.height, greaterThan(0));

      final pdfBytes = await DocumentProcessorService.buildCleanPdf(
        [processed.cleanedImageBytes],
        invoiceNo: 'INV-2026-00125',
      );
      expect(pdfBytes.length, greaterThan(100));
      // PDF files start with "%PDF"
      expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
    });
  });

  group('DeliveryOfflineQueueService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('enqueues scans, deduplicates by assignmentId, and removes cleanly', () async {
      await DeliveryOfflineQueueService.enqueueScan(
        QueuedDeliveryScan(
          assignmentId: 101,
          invoiceNo: '30022',
          customerName: 'A Plus Pharmacy',
          collectorId: 'sanjeewa',
          ocrDetectedInvoiceNo: '30022',
          ocrFullText: '30022',
          verificationMode: 'OCR_MATCHED',
          pdfBase64: 'JVBERi0=',
          queuedAt: DateTime(2026, 12, 1, 10, 0),
        ),
      );
      await DeliveryOfflineQueueService.enqueueScan(
        QueuedDeliveryScan(
          assignmentId: 101,
          invoiceNo: '30022',
          customerName: 'A Plus Pharmacy',
          collectorId: 'sanjeewa',
          ocrDetectedInvoiceNo: '30022',
          ocrFullText: '30022 updated',
          verificationMode: 'OCR_MATCHED',
          pdfBase64: 'JVBERi0x',
          queuedAt: DateTime(2026, 12, 1, 10, 5),
        ),
      );

      var items = await DeliveryOfflineQueueService.getQueuedScans();
      expect(items.length, 1);
      expect(items.first.pdfBase64, 'JVBERi0x');

      await DeliveryOfflineQueueService.removeScan(101);
      items = await DeliveryOfflineQueueService.getQueuedScans();
      expect(items, isEmpty);
    });
  });
}
