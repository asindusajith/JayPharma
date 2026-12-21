import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state.dart';
import '../../models/receipt.dart';
import '../../theme/app_theme.dart';
import '../../services/localization_service.dart';
import '../../services/location_service.dart';
import 'receipt_success_screen.dart';

class PreviewPaymentScreen extends StatefulWidget {
  const PreviewPaymentScreen({super.key});

  @override
  State<PreviewPaymentScreen> createState() => _PreviewPaymentScreenState();
}

class _PreviewPaymentScreenState extends State<PreviewPaymentScreen> {
  bool _isSubmitting = false;
  late TextEditingController _remarksController;

  @override
  void initState() {
    super.initState();
    final appState = Provider.of<AppState>(context, listen: false);
    _remarksController = TextEditingController(text: appState.draftComments);
  }

  @override
  void dispose() {
    _remarksController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final lang = appState.currentLanguage;
    final customer = appState.draftCustomer!;
    final currency = NumberFormat('#,##0.00', 'en_US');
    final dateFormat = DateFormat('dd/MM/yyyy');

    final selectedInvoices = appState.draftInvoices.where((i) => i.isSelected && i.allocatedAmount > 0).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          LocalizationService.tr('preview_payment', lang: lang),
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(16),
          child: Container(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildStepIndicator(1, LocalizationService.tr('step_customer', lang: lang), true),
                _buildStepDivider(true),
                _buildStepIndicator(2, LocalizationService.tr('step_payment', lang: lang), true),
                _buildStepDivider(true),
                _buildStepIndicator(3, LocalizationService.tr('step_review', lang: lang), true),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Review Header Banner
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.verified, color: AppTheme.primaryBlue, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          lang == 'si' ? 'නිල රිසිට්පත නිකුත් කිරීමට පෙර කරුණාකර සියලු විස්තර පරීක්ෂා කරන්න.' : 'Please verify all details carefully before generating the official receipt.',
                          style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF1E3A8A), fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Review Container (Card)
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Customer Section
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(LocalizationService.tr('select_customer', lang: lang), style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted)),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.lightBlueBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                customer.code,
                                style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          customer.name,
                          style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        ),
                        const SizedBox(height: 14),
                        const Divider(),
                        const SizedBox(height: 14),

                        // Receipt Number & Payment Method
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(LocalizationService.tr('manual_receipt_no', lang: lang), style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted)),
                                  const SizedBox(height: 2),
                                  Text(
                                    appState.draftManualReceiptNo,
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.receiptRed,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(LocalizationService.tr('payment_method', lang: lang), style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted)),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Icon(
                                        appState.draftPaymentMethod == PaymentMethod.cash ? Icons.payments : Icons.account_balance,
                                        size: 16,
                                        color: AppTheme.primaryBlue,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        appState.draftPaymentMethod == PaymentMethod.cash ? LocalizationService.tr('cash', lang: lang) : LocalizationService.tr('cheque', lang: lang),
                                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),

                        // Cheque Details (Only when Cheque is selected - Page 4 requirement)
                        if (appState.draftPaymentMethod == PaymentMethod.cheque) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              children: [
                                _buildPreviewRow(
                                  'Cheque No (System)',
                                  appState.draftChequeNumber ?? 'N/A',
                                  isBold: true,
                                ),
                                if (appState.draftBank != null && appState.draftBank!.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  _buildPreviewRow(
                                    'Bank Code / Branch Code',
                                    '${appState.draftBank} / ${appState.draftBranch ?? "-"}',
                                  ),
                                ],
                                const SizedBox(height: 4),
                                _buildPreviewRow(
                                  LocalizationService.tr('cheque_date', lang: lang),
                                  appState.draftChequeDate != null ? dateFormat.format(appState.draftChequeDate!) : 'N/A',
                                ),
                                if (appState.draftExtraCheques.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    'Additional Cheques (${appState.draftExtraCheques.length})',
                                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                                  ),
                                  const SizedBox(height: 8),
                                  ...appState.draftExtraCheques.asMap().entries.map((entry) {
                                    final idx = entry.key;
                                    final chq = entry.value;
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFFE2E8F0)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Cheque #${idx + 2}',
                                            style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                          ),
                                          const SizedBox(height: 4),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  'No: ${chq.chequeNumber}',
                                                  style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                                                ),
                                              ),
                                              Expanded(
                                                child: Text(
                                                  'Rs. ${currency.format(chq.amount)}',
                                                  style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryNavy),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (chq.chequeDate != null) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              'Date: ${dateFormat.format(chq.chequeDate!)}',
                                              style: GoogleFonts.inter(fontSize: 10, color: AppTheme.textMuted),
                                            ),
                                          ],
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        const Divider(),
                        const SizedBox(height: 14),

                        // Total Payment Amount Highlight
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              LocalizationService.tr('payment_amount', lang: lang),
                              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                            ),
                            Text(
                              'Rs. ${currency.format(appState.draftPaymentAmount)}',
                              style: GoogleFonts.outfit(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Divider(),
                        const SizedBox(height: 14),

                        // Selected Invoices Table Breakdown
                        Text(
                          lang == 'si' ? 'ගෙවීම් වෙන් කිරීමේ සාරාංශය (${selectedInvoices.length})' : 'Settlement Breakdown (${selectedInvoices.length} invoices)',
                          style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        ),
                        const SizedBox(height: 8),

                        if (selectedInvoices.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.info_outline, color: Color(0xFFD97706), size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    LocalizationService.tr('advance_payment_notice', lang: lang),
                                    style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF92400E)),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Builder(builder: (context) {
                            final bool hasExcess = appState.remainingPaymentAmount > 0.01;
                            return Container(
                              decoration: BoxDecoration(
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Table(
                                border: TableBorder.symmetric(
                                  inside: const BorderSide(color: Color(0xFFF1F5F9), width: 1),
                                ),
                                children: [
                                  TableRow(
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                                    ),
                                    children: [
                                      _buildTableHeaderCell(LocalizationService.tr('inv_no', lang: lang)),
                                      _buildTableHeaderCell(LocalizationService.tr('balance', lang: lang), align: TextAlign.right),
                                      _buildTableHeaderCell(LocalizationService.tr('allocated', lang: lang), align: TextAlign.right),
                                      if (hasExcess)
                                        _buildTableHeaderCell('ExAmount', align: TextAlign.right),
                                    ],
                                  ),
                                  for (int idx = 0; idx < selectedInvoices.length; idx++)
                                    TableRow(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                          child: Text(
                                            selectedInvoices[idx].invoiceNo,
                                            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                          child: Text(
                                            currency.format(selectedInvoices[idx].outstandingBalance),
                                            textAlign: TextAlign.right,
                                            style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.textMuted),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                          child: Text(
                                            currency.format(selectedInvoices[idx].allocatedAmount),
                                            textAlign: TextAlign.right,
                                            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.successGreen),
                                          ),
                                        ),
                                        if (hasExcess)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                            child: Text(
                                              idx == selectedInvoices.length - 1
                                                  ? currency.format(appState.remainingPaymentAmount)
                                                  : '0.00',
                                              textAlign: TextAlign.right,
                                              style: GoogleFonts.inter(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: idx == selectedInvoices.length - 1 ? const Color(0xFF15803D) : AppTheme.textMuted,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                ],
                              ),
                            );
                          }),
                        if (selectedInvoices.isNotEmpty && appState.remainingPaymentAmount > 0.01) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFF86EFAC)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(Icons.add_chart_rounded, size: 18, color: Color(0xFF15803D)),
                                        const SizedBox(width: 8),
                                        Text(
                                          lang == 'si' ? 'අතිරික්ත මුදල (ExAmount):' : 'Excess Amount (ExAmount):',
                                          style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.bold, color: const Color(0xFF166534)),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      'Rs. ${currency.format(appState.remainingPaymentAmount)}',
                                      style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: const Color(0xFF15803D)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  lang == 'si'
                                      ? 'මෙම මුදල #${selectedInvoices.last.invoiceNo} බිල්පතේ ExAmount තීරුවට සෘජුවම එකතු වේ (වෙනම Advance පේළියක් නිර්මාණය නොවේ).'
                                      : 'Recorded directly into ExAmount column for Inv #${selectedInvoices.last.invoiceNo} (No separate Advance row created).',
                                  style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF166534)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Remarks Input Box (Pushes buttons down and feeds into POS print)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.02),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: AppTheme.lightBlueBg,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.edit_note_rounded, color: AppTheme.primaryNavy, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  lang == 'si' ? 'සටහන් / Remarks (විකල්ප)' : 'Remarks (Optional)',
                                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                ),
                                Text(
                                  lang == 'si'
                                      ? 'මුද්‍රිත රිසිට්පතෙහි සටහන් කිරීමට අවශ්‍ය නම් පමණක් ඇතුළත් කරන්න'
                                      : 'Will be printed on POS receipt only if entered',
                                  style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _remarksController,
                        maxLines: 2,
                        onChanged: (val) => appState.setDraftComments(val),
                        style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textDark),
                        decoration: InputDecoration(
                          hintText: lang == 'si'
                              ? 'රිසිට්පතට අවශ්‍ය සටහනක් ඇතුළත් කරන්න (විකල්ප)...'
                              : 'Enter remarks to print on receipt (optional)...',
                          hintStyle: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: AppTheme.primaryBlue, width: 1.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // GPS Mandatory Warning Banner (Hidden for Admin accounts)
                if (!appState.isAdmin && !appState.isGpsOnline) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: appState.isLocationPermissionNeeded ? const Color(0xFFFFFBEB) : const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: appState.isLocationPermissionNeeded ? const Color(0xFFFDE68A) : const Color(0xFFFCA5A5),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          appState.isLocationPermissionNeeded ? Icons.security_update_warning_rounded : Icons.location_off_rounded,
                          color: appState.isLocationPermissionNeeded ? const Color(0xFFD97706) : const Color(0xFFDC2626),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            appState.isLocationPermissionNeeded
                                ? (lang == 'si'
                                    ? 'GPS සක්‍රීයයි! බිල්පත නිකුත් කිරීමට Location අවසරය ලබා දීම අනිවාර්ය වේ.'
                                    : 'GPS is ON! Location permission must be granted to issue this bill.')
                                : (lang == 'si'
                                    ? 'GPS අක්‍රියයි! බිල්පතක් නිකුත් කිරීමට දුරකථනයේ GPS සක්‍රීය කර තිබීම අනිවාර්ය වේ.'
                                    : 'GPS is disabled! GPS must be turned on to record the billing location.'),
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: appState.isLocationPermissionNeeded ? const Color(0xFF92400E) : const Color(0xFF991B1B),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () async {
                            final loc = await appState.requestAndConnectGps();
                            if (loc != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(lang == 'si' ? 'GPS සාර්ථකව සම්බන්ධ විය!' : 'GPS connected!'),
                                  backgroundColor: const Color(0xFF16A34A),
                                ),
                              );
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: appState.isLocationPermissionNeeded ? const Color(0xFFD97706) : const Color(0xFFDC2626),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            appState.isLocationPermissionNeeded
                                ? (lang == 'si' ? 'අවසර දෙන්න' : 'Allow')
                                : (lang == 'si' ? 'සක්‍රීය කරන්න' : 'Enable'),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Action Buttons matching Page 4 ("Generate Receipt" & "Edit Details")
                ElevatedButton(
                  onPressed: _isSubmitting ? null : _handleGenerateReceipt,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: (appState.isAdmin || appState.isGpsOnline) ? AppTheme.primaryNavy : const Color(0xFF64748B),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: _isSubmitting
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
                            const SizedBox(width: 12),
                            Text(lang == 'si' ? 'රිසිට්පත සුරකිමින් පවතී...' : 'Saving and Generating Receipt...'),
                          ],
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.print, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              LocalizationService.tr('generate_receipt', lang: lang),
                              style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 10),

                OutlinedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () {
                          // Return to Step 2 to edit details
                          Navigator.pop(context);
                        },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text(
                    LocalizationService.tr('edit_details', lang: lang),
                    style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _handleGenerateReceipt() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final lang = appState.currentLanguage;

    if (!appState.isAdmin) {
      await appState.checkGpsStatus();

      // STRICT GPS HARD-BLOCK: Cannot issue bill without active GPS (Admin accounts bypassed)
      if (!appState.isGpsOnline) {
      if (mounted) {
        final isPermNeeded = appState.isLocationPermissionNeeded;
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.block_rounded, color: Color(0xFFDC2626), size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    lang == 'si' ? 'GPS අවශ්‍යයි - බිල්පත් කිරීම අවහිරයි' : 'GPS Required - Billing Blocked',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (kIsWeb) ...[
                    Text(
                      lang == 'si'
                          ? 'බිල්පත නිකුත් කිරීමට Browser එකෙන් Location අවසරය ලබා දිය යුතුය:'
                          : 'Please allow Location in Chrome to issue this bill:',
                      style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.tune_rounded, size: 18, color: Color(0xFF2563EB)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  lang == 'si'
                                      ? '1. Chrome ඉහළ Address Bar එකේ jaypharma.vercel.app ඉදිරියෙන් ඇති 🔒 හෝ 🎛️ icon එක ඔබන්න.'
                                      : '1. Tap the 🔒 or 🎛️ icon in the Chrome address bar.',
                                  style: GoogleFonts.inter(fontSize: 12, height: 1.35),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.check_circle_outline, size: 18, color: Color(0xFF16A34A)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  lang == 'si'
                                      ? '2. "Location" Setting එක "Allow" ලෙස සකසන්න.'
                                      : '2. Change "Location" to "Allow".',
                                  style: GoogleFonts.inter(fontSize: 12, height: 1.35),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    Text(
                      lang == 'si'
                          ? (isPermNeeded
                              ? 'බිල්පත නිකුත් කිරීමට App එකට Location අවසරය ලබා දීම අනිවාර්ය වේ.'
                              : 'ඔබගේ දුරකථනයේ GPS අක්‍රිය කර ඇත. බිල්පත නිකුත් කිරීමට GPS සක්‍රීය කරන්න.')
                          : (isPermNeeded
                              ? 'Location permission must be granted to issue this bill.'
                              : 'Device GPS is disabled. GPS must be enabled to record the billing location.'),
                      style: GoogleFonts.inter(fontSize: 13.5, height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(lang == 'si' ? 'අවලංගු කරන්න' : 'Cancel'),
              ),
              if (!kIsWeb)
                ElevatedButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    if (isPermNeeded) {
                      await LocationService.openAppSettings();
                    } else {
                      await LocationService.openLocationSettings();
                    }
                  },
                  icon: const Icon(Icons.settings, size: 16, color: Colors.white),
                  label: Text(
                    isPermNeeded
                        ? (lang == 'si' ? 'App Settings වෙත යන්න' : 'Open App Settings')
                        : (lang == 'si' ? 'GPS Settings වෙත යන්න' : 'Open Location Settings'),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final loc = await appState.requestAndConnectGps();
                  if (!mounted) return;
                  if (loc != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(lang == 'si' ? 'GPS සම්බන්ධ විය!' : 'GPS Connected!'),
                        backgroundColor: const Color(0xFF16A34A),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
                label: Text(
                  lang == 'si' ? 'නැවත සම්බන්ධ කරන්න' : 'Connect GPS',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        );
      }
      return; // STRICT HARD-BLOCK!
    }
  }

    setState(() => _isSubmitting = true);

    try {
      appState.setDraftComments(_remarksController.text.trim());
      final receipt = await appState.confirmAndGenerateReceipt();

      if (mounted) {
        // Navigate to Receipt Success & Thermal Printer Screen
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => ReceiptSuccessScreen(receipt: receipt)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        final errText = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: AppTheme.dangerRed, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    lang == 'si' ? 'බිල්පත සුරැකීම අසාර්ථකයි' : 'Receipt Not Saved',
                    style: GoogleFonts.inter(fontSize: 15.5, fontWeight: FontWeight.bold, color: AppTheme.dangerRed),
                  ),
                ),
              ],
            ),
            content: Text(
              errText.isNotEmpty
                  ? errText
                  : (lang == 'si'
                      ? 'බිල්පත සර්වර් එකේ සුරැකුණේ හෝ print වුණේ නැත. කරුණාකර නැවත උත්සාහ කරන්න.'
                      : 'Receipt was NOT saved on the server or printed. Please try again.'),
              style: GoogleFonts.inter(fontSize: 13.5, height: 1.45, color: AppTheme.textDark),
            ),
            actions: [
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.dangerRed,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    }
  }

  Widget _buildPreviewRow(String label, String value, {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted)),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
            color: AppTheme.textDark,
          ),
        ),
      ],
    );
  }

  Widget _buildTableHeaderCell(String text, {TextAlign align = TextAlign.left}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Text(
        text,
        textAlign: align,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: AppTheme.textDark,
        ),
      ),
    );
  }

  Widget _buildStepIndicator(int step, String label, bool active) {
    return Row(
      children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.white24,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: Text(
              '$step',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: active ? AppTheme.primaryNavy : Colors.white,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: active ? FontWeight.bold : FontWeight.normal,
            color: active ? Colors.white : Colors.white60,
          ),
        ),
      ],
    );
  }

  Widget _buildStepDivider(bool active) {
    return Container(
      width: 24,
      height: 2,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: active ? Colors.white : Colors.white24,
    );
  }
}
