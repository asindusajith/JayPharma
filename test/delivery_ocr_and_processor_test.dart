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
  });

  group('DocumentProcessorService', () {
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
