import 'package:flutter_test/flutter_test.dart';
import 'package:jaypharma/providers/app_state.dart';

void main() {
  group('AppState.validateMultiChequeDetails', () {
    final validDate = DateTime(2026, 12, 31);

    test('rejects when current cheque amount is Rs. 0.00 (DS022 bug)', () {
      final err = AppState.validateMultiChequeDetails(
        currentChequeNumber: '152252-7010-472',
        currentChequeDate: validDate,
        totalPaymentAmount: 46140.00,
        extraCheques: [
          DraftChequeItem(
            bank: '7010',
            branch: '582',
            chequeNumber: '486917-7010-582',
            chequeDate: validDate,
            amount: 46140.00,
          ),
        ],
        baseManualReceiptNo: 'DS022',
        existingReceiptNos: const ['DS017'],
      );
      expect(err, isNotNull);
      expect(err, contains('0.00'));
    });

    test('rejects when any sequential receipt number collides with existing receipts', () {
      final err = AppState.validateMultiChequeDetails(
        currentChequeNumber: '489716-7010-582',
        currentChequeDate: validDate,
        totalPaymentAmount: 140334.00,
        extraCheques: [
          DraftChequeItem(
            bank: '7010',
            branch: '582',
            chequeNumber: '489715-7010-582',
            chequeDate: validDate,
            amount: 70167.00,
          ),
        ],
        baseManualReceiptNo: 'DS017',
        existingReceiptNos: const ['DS018'],
      );
      expect(err, isNotNull);
      expect(err, contains('DS018'));
    });

    test('rejects duplicate 13-digit cheque numbers within the same batch', () {
      final err = AppState.validateMultiChequeDetails(
        currentChequeNumber: '489716-7010-582',
        currentChequeDate: validDate,
        totalPaymentAmount: 140334.00,
        extraCheques: [
          DraftChequeItem(
            bank: '7010',
            branch: '582',
            chequeNumber: '4897167010582',
            chequeDate: validDate,
            amount: 70167.00,
          ),
        ],
        baseManualReceiptNo: 'DS030',
        existingReceiptNos: const ['DS018'],
      );
      expect(err, isNotNull);
      expect(err!.toLowerCase(), contains('duplicate'));
    });

    test('passes when all cheques have valid details, positive amounts, and unique receipt numbers', () {
      final err = AppState.validateMultiChequeDetails(
        currentChequeNumber: '489716-7010-582',
        currentChequeDate: validDate,
        totalPaymentAmount: 280668.00,
        extraCheques: [
          DraftChequeItem(
            bank: '7010',
            branch: '582',
            chequeNumber: '489715-7010-582',
            chequeDate: validDate,
            amount: 70167.00,
          ),
          DraftChequeItem(
            bank: '7010',
            branch: '582',
            chequeNumber: '486920-7010-582',
            chequeDate: validDate,
            amount: 70167.00,
          ),
          DraftChequeItem(
            bank: '7010',
            branch: '582',
            chequeNumber: '489719-7010-582',
            chequeDate: validDate,
            amount: 70167.00,
          ),
        ],
        baseManualReceiptNo: 'DS030',
        existingReceiptNos: const ['DS018', 'DS019'],
      );
      expect(err, isNull);
    });
  });
}
