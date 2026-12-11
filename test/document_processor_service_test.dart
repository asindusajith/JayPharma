import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:jaypharma/services/document_processor_service.dart';

double _pixelLum(img.Image image, int x, int y) {
  final p = image.getPixel(x, y);
  return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
}

void main() {
  group('DocumentProcessorService', () {
    test('detectDocumentCorners finds tilted paper sheet against dark background', () async {
      const int w = 600;
      const int h = 800;
      final canvas = img.Image(width: w, height: h);
      img.fill(canvas, color: img.ColorRgb8(38, 32, 28));

      // Draw a tilted white paper quad: TL(90,110), TR(510,130), BR(540,690), BL(60,670)
      final tl = const Offset(90, 110);
      final tr = const Offset(510, 130);
      final br = const Offset(540, 690);
      final bl = const Offset(60, 670);

      bool insideQuad(int px, int py) {
        final pts = [tl, tr, br, bl];
        for (int i = 0; i < 4; i++) {
          final a = pts[i];
          final b = pts[(i + 1) % 4];
          final cross = (b.dx - a.dx) * (py - a.dy) - (b.dy - a.dy) * (px - a.dx);
          if (cross < 0) return false;
        }
        return true;
      }

      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          if (insideQuad(x, y)) {
            canvas.setPixelRgb(x, y, 225, 224, 218);
          }
        }
      }

      // Draw dark lines inside paper to simulate printed invoice rows
      for (int y = 200; y < 560; y += 28) {
        img.fillRect(
          canvas,
          x1: 140,
          y1: y,
          x2: 460,
          y2: y + 5,
          color: img.ColorRgb8(110, 110, 110),
        );
      }

      final rawBytes = Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
      final detected = await DocumentProcessorService.detectDocumentCorners(rawBytes);

      expect(detected.confident, isTrue);
      expect(detected.corners.length, 4);

      final expected = [
        Offset(tl.dx / w, tl.dy / h),
        Offset(tr.dx / w, tr.dy / h),
        Offset(br.dx / w, br.dy / h),
        Offset(bl.dx / w, bl.dy / h),
      ];
      for (int i = 0; i < 4; i++) {
        expect((detected.corners[i] - expected[i]).distance, lessThan(0.06));
      }
    });

    test('faint dot-matrix text is darkened sharply while shadowed paper becomes pure white', () async {
      const int w = 500;
      const int h = 400;
      final imgDoc = img.Image(width: w, height: h);

      // Uneven shadowed paper background (165..205)
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final v = (165 + ((x + y) * 40 / (w + h))).round().clamp(0, 255);
          imgDoc.setPixelRgb(x, y, v, v, v - 4);
        }
      }

      // Faint dot-matrix strokes (~30 luminance darker than local paper, e.g. 142 on 175)
      for (int y = 100; y < 220; y += 24) {
        for (int x = 80; x < 420; x += 6) {
          img.fillRect(
            imgDoc,
            x1: x,
            y1: y,
            x2: x + 2,
            y2: y + 4,
            color: img.ColorRgb8(138, 138, 136),
          );
        }
      }

      final rawBytes = Uint8List.fromList(img.encodeJpg(imgDoc, quality: 95));
      const fullCorners = [
        Offset(0.0, 0.0),
        Offset(1.0, 0.0),
        Offset(1.0, 1.0),
        Offset(0.0, 1.0),
      ];

      for (final mode in [ScanFilterMode.enhance, ScanFilterMode.bwCrisp]) {
        final res = await DocumentProcessorService.processScannedPage(
          rawBytes,
          customCorners: fullCorners,
          filterMode: mode,
        );
        final outImg = img.decodeImage(res.cleanedImageBytes)!;

        // Check blank paper background region is pure white (>= 245)
        final sx = outImg.width / w;
        final sy = outImg.height / h;
        double bgSum = 0;
        int bgCount = 0;
        for (int y = (260 * sy).round(); y < (340 * sy).round(); y += 6) {
          for (int x = (100 * sx).round(); x < (400 * sx).round(); x += 6) {
            bgSum += _pixelLum(outImg, x, y);
            bgCount++;
          }
        }
        expect(bgSum / bgCount, greaterThanOrEqualTo(245.0));

        // Check faint dot-matrix stroke region has crisp dark pixels (<= 115, NOT erased to 255!)
        double minStrokeLum = 255.0;
        for (int y = (96 * sy).round(); y <= (108 * sy).round(); y++) {
          for (int x = (78 * sx).round(); x <= (140 * sx).round(); x++) {
            final l = _pixelLum(outImg, x, y);
            if (l < minStrokeLum) minStrokeLum = l;
          }
        }
        expect(minStrokeLum, lessThanOrEqualTo(115.0));
      }
    });

    test('enhance mode preserves colored blue pen signature and red rubber stamp', () async {
      const int w = 480;
      const int h = 360;
      final imgDoc = img.Image(width: w, height: h);
      img.fill(imgDoc, color: img.ColorRgb8(185, 185, 182));

      // Blue pen stroke band
      img.fillRect(
        imgDoc,
        x1: 60,
        y1: 100,
        x2: 200,
        y2: 110,
        color: img.ColorRgb8(45, 72, 168),
      );

      // Red rubber stamp band
      img.fillRect(
        imgDoc,
        x1: 260,
        y1: 180,
        x2: 390,
        y2: 192,
        color: img.ColorRgb8(188, 52, 58),
      );

      final rawBytes = Uint8List.fromList(img.encodeJpg(imgDoc, quality: 95));
      const fullCorners = [
        Offset(0.0, 0.0),
        Offset(1.0, 0.0),
        Offset(1.0, 1.0),
        Offset(0.0, 1.0),
      ];

      final res = await DocumentProcessorService.processScannedPage(
        rawBytes,
        customCorners: fullCorners,
        filterMode: ScanFilterMode.enhance,
      );
      final outImg = img.decodeImage(res.cleanedImageBytes)!;

      final bluePx = outImg.getPixel(
        (outImg.width * 130 / w).round(),
        (outImg.height * 105 / h).round(),
      );
      expect(bluePx.b - bluePx.r, greaterThan(50));

      final redPx = outImg.getPixel(
        (outImg.width * 325 / w).round(),
        (outImg.height * 186 / h).round(),
      );
      expect(redPx.r - redPx.g, greaterThan(50));
    });

    test('buildCleanPdf produces valid non-empty PDF document', () async {
      final sample = img.Image(width: 400, height: 500);
      img.fill(sample, color: img.ColorRgb8(255, 255, 255));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(sample, quality: 85));

      final pdfBytes = await DocumentProcessorService.buildCleanPdf(
        [jpgBytes],
        invoiceNo: '28690DS1075778',
      );
      expect(pdfBytes.length, greaterThan(500));
      expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
    });
  });
}
