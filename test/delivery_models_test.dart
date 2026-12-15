import 'package:flutter_test/flutter_test.dart';
import 'package:jaypharma/models/delivery_models.dart';

void main() {
  group('DeliveryAssignment', () {
    test('parses REMOVED_BY_ADMIN status accurately', () {
      final item = DeliveryAssignment.fromJson({
        'id': 42,
        'truckSheetId': 7,
        'sheetCode': 'TS-20261215-090000',
        'driverName': 'Driver One',
        'routeName': 'Kandy',
        'vehicleNumber': 'WP-1234',
        'rowNo': 1,
        'invoiceNo': '28690DS1075778',
        'customerCode': 'C001',
        'customerName': 'Sethsiri Pharmacy',
        'remarks': '',
        'town': 'Bingiriya',
        'invoiceAmount': 105909.75,
        'collectorId': 'COL-KAVEESH',
        'collectorName': 'Kaveesh jayasuriya',
        'deliveryDate': '2026-12-15',
        'deliveryStatus': 'REMOVED_BY_ADMIN',
        'verificationStatus': 'PENDING',
        'exceptionReason': 'Unable to scan document',
        'statusNotes': 'Unable to scan document',
        'authorizedBy': 'Ceylon Innovation',
        'updatedAt': '2026-12-15T10:00:00Z',
      });

      expect(item.isRemoved, isTrue);
      expect(item.isUploaded, isFalse);
      expect(item.exceptionReason, 'Unable to scan document');
      expect(item.authorizedBy, 'Ceylon Innovation');
    });
  });

  group('ReconciliationSummary', () {
    test('parses removed count and defaults to 0 when omitted', () {
      final summary = ReconciliationSummary.fromJson({
        'total': 10,
        'scanned': 5,
        'deliveredNoProof': 1,
        'notDelivered': 1,
        'errors': 0,
        'awaiting': 1,
        'exceptions': 1,
        'removed': 1,
        'manualPending': 0,
      });
      expect(summary.total, 10);
      expect(summary.removed, 1);

      final defaulted = ReconciliationSummary.fromJson({'total': 3});
      expect(defaulted.removed, 0);
    });
  });
}
