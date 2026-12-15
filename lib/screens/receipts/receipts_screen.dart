import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state.dart';
import '../../models/receipt.dart';
import '../../theme/app_theme.dart';
import '../../widgets/thermal_receipt_view.dart';
import '../../widgets/receipt_location_map_view.dart';
import '../../services/receipt_printer_service.dart';
import '../../services/localization_service.dart';
import '../payment/document_scan_screen.dart';
import '../payment/in_app_document_viewer_screen.dart';

class ReceiptsScreen extends StatefulWidget {
  const ReceiptsScreen({super.key});

  @override
  State<ReceiptsScreen> createState() => _ReceiptsScreenState();
}

class _ReceiptsScreenState extends State<ReceiptsScreen> {
  DateTime _fromDate = DateTime.now();
  DateTime _toDate = DateTime.now();
  String _searchQuery = '';
  String _selectedMethodFilter = 'All';
  Receipt? _selectedMapReceipt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Provider.of<AppState>(context, listen: false).fetchRealtimeReceipts();
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final lang = appState.currentLanguage;
    final currency = NumberFormat('#,##0.00', 'en_US');
    final dateFormat = DateFormat('dd/MM/yyyy');

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);

    // Normal users can only view Today's receipts; Admins can use custom date ranges
    final startOfFrom = appState.isAdmin
        ? DateTime(_fromDate.year, _fromDate.month, _fromDate.day)
        : todayStart;
    final endOfTo = appState.isAdmin
        ? DateTime(_toDate.year, _toDate.month, _toDate.day, 23, 59, 59)
        : todayEnd;

    final filteredReceipts = appState.receipts.where((r) {
      // Normal collectors can ONLY see receipts they personally issued; Admins can view all within assigned locations
      final matchesScope = appState.isAdmin
          ? (appState.currentUser.hasAllLocations ||
              appState.currentUser.canAccessCustomer(
                code: r.customerCode,
                name: r.customerName,
                address: r.customerAddress,
              ))
          : (r.collectorId.trim().toLowerCase() == appState.collectorId.trim().toLowerCase() ||
             r.collectorId.trim().toLowerCase() == appState.currentUser.username.trim().toLowerCase());

      final matchesDate = r.createdAt.isAfter(startOfFrom.subtract(const Duration(seconds: 1))) &&
          r.createdAt.isBefore(endOfTo.add(const Duration(seconds: 1)));

      final matchesSearch = r.manualReceiptNo.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          r.customerName.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          r.customerCode.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          r.invoiceNumbersDisplay.toLowerCase().contains(_searchQuery.toLowerCase());

      final matchesMethod = _selectedMethodFilter == 'All' ||
          (_selectedMethodFilter == 'Cash' && r.paymentMethod == PaymentMethod.cash) ||
          (_selectedMethodFilter == 'Cheque' && r.paymentMethod == PaymentMethod.cheque);

      return matchesScope && matchesDate && matchesSearch && matchesMethod;
    }).toList();

    final isSi = lang == 'si';

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          LocalizationService.tr('receipts', lang: lang),
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Section 2.5: Date Range Filter Bar (Default to current date)
            Container(
              padding: const EdgeInsets.all(14),
              color: Colors.white,
              child: Column(
                children: [
                  // Admins have access to custom date range; Normal users are locked to Today only
                  if (appState.isAdmin)
                    Row(
                      children: [
                        // From Date
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: _fromDate,
                                firstDate: DateTime(2025),
                                lastDate: DateTime.now().add(const Duration(days: 1)),
                              );
                              if (picked != null) {
                                setState(() {
                                  _fromDate = picked;
                                  if (_fromDate.isAfter(_toDate)) _toDate = _fromDate;
                                });
                              }
                            },
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: isSi ? 'සිට දිනය' : 'From Date',
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                prefixIcon: const Icon(Icons.date_range, size: 18),
                              ),
                              child: Text(
                                dateFormat.format(_fromDate),
                                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // To Date
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: _toDate,
                                firstDate: _fromDate,
                                lastDate: DateTime.now().add(const Duration(days: 1)),
                              );
                              if (picked != null) {
                                setState(() => _toDate = picked);
                              }
                            },
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: isSi ? 'දක්වා දිනය' : 'To Date',
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                prefixIcon: const Icon(Icons.event, size: 18),
                              ),
                              child: Text(
                                dateFormat.format(_toDate),
                                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        // Reset to today button
                        IconButton(
                          tooltip: isSi ? 'අද දිනයට සකසන්න' : 'Reset to Today',
                          icon: const Icon(Icons.today, color: AppTheme.primaryBlue, size: 22),
                          onPressed: () {
                            setState(() {
                              _fromDate = DateTime.now();
                              _toDate = DateTime.now();
                            });
                          },
                        ),
                      ],
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryNavy.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.primaryNavy),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isSi ? 'දින පරාසය' : 'Date Range',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: const Color(0xFF64748B),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${dateFormat.format(DateTime.now())} (${isSi ? 'අද දින' : 'Today'})',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE2E8F0),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.lock_outline_rounded, size: 12, color: Color(0xFF475569)),
                                const SizedBox(width: 4),
                                Text(
                                  isSi ? 'අද පමණි' : 'Today Only',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF475569),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 10),

                  // Search input & method filter chips
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          onChanged: (val) => setState(() => _searchQuery = val),
                          decoration: InputDecoration(
                            hintText: isSi ? 'රිසිට්පත් අංකය හෝ පාරිභෝගිකයා සොයන්න...' : 'Search by receipt # or customer...',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      DropdownButton<String>(
                        value: _selectedMethodFilter,
                        underline: const SizedBox(),
                        items: [
                          DropdownMenuItem(value: 'All', child: Text(isSi ? 'සියල්ල' : 'All', style: GoogleFonts.inter(fontSize: 12))),
                          DropdownMenuItem(value: 'Cash', child: Text(LocalizationService.tr('cash', lang: lang), style: GoogleFonts.inter(fontSize: 12))),
                          DropdownMenuItem(value: 'Cheque', child: Text(LocalizationService.tr('cheque', lang: lang), style: GoogleFonts.inter(fontSize: 12))),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedMethodFilter = val);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Receipts Count & Total Banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: const Color(0xFFF1F5F9),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isSi ? 'රිසිට්පත් ${filteredReceipts.length} ක් හමුවිය' : '${filteredReceipts.length} Receipts Found',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textMuted),
                  ),
                  Text(
                    '${isSi ? 'එකතුව' : 'Total'}: Rs. ${currency.format(filteredReceipts.fold<double>(0.0, (sum, r) => sum + r.totalAmount))}',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryNavy),
                  ),
                ],
              ),
            ),

            Expanded(
              child: filteredReceipts.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.receipt_long_outlined, size: 54, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          Text(
                            isSi
                                ? (!appState.isAdmin
                                    ? 'අද දින සඳහා රිසිට්පත් හමු නොවීය.'
                                    : 'තෝරාගත් දින සහ පෙරහන සඳහා රිසිට්පත් හමු නොවීය.')
                                : (!appState.isAdmin
                                    ? 'No receipts found for today.'
                                    : 'No receipts found for the selected filter.'),
                            style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textMuted),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: filteredReceipts.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final r = filteredReceipts[index];
                        final isSelected = _selectedMapReceipt?.manualReceiptNo == r.manualReceiptNo;

                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildReceiptCard(context, r, currency, dateFormat, appState, lang),
                            if (isSelected) ...[
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 420,
                                child: ReceiptLocationMapView(
                                  receipt: r,
                                  language: lang,
                                  margin: EdgeInsets.zero,
                                  onClose: () {
                                    setState(() {
                                      _selectedMapReceipt = null;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // Section 2.5: Display Manual Receipt Number, Invoice Number, Customer Name, Payment Amount
  Widget _buildReceiptCard(
    BuildContext context,
    Receipt r,
    NumberFormat currency,
    DateFormat dateFormat,
    AppState appState,
    String lang,
  ) {
    final isSi = lang == 'si';
    final isSelected = _selectedMapReceipt?.manualReceiptNo == r.manualReceiptNo;

    return Card(
      elevation: isSelected ? 3 : 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isSelected ? AppTheme.primaryBlue : const Color(0xFFE2E8F0),
          width: isSelected ? 1.8 : 1.0,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          _showReceiptDetailsModal(context, r, appState, lang);
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: Manual Receipt Number & Date
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          r.manualReceiptNo,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.receiptRed,
                          ),
                        ),
                      ),
                      if (r.reprintCount > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isSi ? 'නැවත මුද්‍රණය (${r.reprintCount})' : 'Reprinted (${r.reprintCount})',
                            style: GoogleFonts.inter(fontSize: 9.5, fontWeight: FontWeight.bold, color: const Color(0xFFD97706)),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    DateFormat('dd/MM/yyyy • HH:mm').format(r.createdAt),
                    style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Customer Name & Code + View Location Button (as requested by user)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      '${r.customerCode} - ${r.customerName}',
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textDark,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Location Button (Loads map in bottom area)
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        setState(() {
                          if (_selectedMapReceipt?.manualReceiptNo == r.manualReceiptNo) {
                            _selectedMapReceipt = null;
                          } else {
                            _selectedMapReceipt = r;
                          }
                        });
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.primaryBlue
                              : const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isSelected
                                ? AppTheme.primaryBlue
                                : const Color(0xFFBFDBFE),
                            width: 1.2,
                          ),
                          boxShadow: isSelected
                              ? [
                                  BoxShadow(
                                    color: AppTheme.primaryBlue.withOpacity(0.28),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isSelected ? Icons.map : Icons.location_on,
                              size: 15,
                              color: isSelected ? Colors.white : AppTheme.primaryBlue,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isSi ? 'ස්ථානය' : 'Location',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : AppTheme.primaryBlue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),

              // Invoice Numbers
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isSi ? 'ඉන්වොයිසි: ' : 'Invoices: ',
                    style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.textMuted),
                  ),
                  Expanded(
                    child: Text(
                      r.allocatedInvoices.isEmpty
                          ? (isSi ? 'අත්තිකාරම් ගෙවීමක්' : 'Advance Payment')
                          : r.invoiceNumbersDisplay,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF334155),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Payment Amount & Type Footer
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        r.paymentMethod == PaymentMethod.cash ? Icons.payments : Icons.account_balance,
                        size: 15,
                        color: AppTheme.primaryBlue,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        r.paymentMethod == PaymentMethod.cash
                            ? LocalizationService.tr('cash', lang: lang)
                            : LocalizationService.tr('cheque', lang: lang),
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                      ),
                      if (r.paymentMethod == PaymentMethod.cheque && r.bank != null)
                        Text(
                          ' (${r.bank})',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                        ),
                    ],
                  ),
                  Text(
                    'Rs. ${currency.format(r.totalAmount)}',
                    style: GoogleFonts.outfit(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryNavy,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // View Receipt Full Modal with Document Uploader/Viewer & Controlled Reprint Action
  void _showReceiptDetailsModal(BuildContext context, Receipt r, AppState appState, String lang) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ReceiptDetailsSheet(
        receipt: r,
        appState: appState,
        lang: lang,
        onReprint: (copyMode) {
          _promptSupervisorReprintApproval(context, r, appState, lang, copyMode: copyMode);
        },
      ),
    );
  }

  // Supervisor Approval Flow for Reprinting (Replaces OTP)
  Future<void> _promptSupervisorReprintApproval(
    BuildContext context,
    Receipt r,
    AppState appState,
    String lang, {
    ReceiptCopyMode copyMode = ReceiptCopyMode.all,
  }) async {
    final isSi = lang == 'si';
    final bool canDirectReprint = appState.isAdmin || appState.isManager || appState.isSupervisor;

    if (canDirectReprint) {
      final reasonController = TextEditingController(
        text: isSi ? 'මුද්‍රණ යන්ත්‍ර දෝෂය හෝ හානි වූ මුල් පිටපත' : 'Printer paper jam or damaged original',
      );
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.print_rounded, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSi ? 'රිසිට්පත නැවත මුද්‍රණය' : 'Confirm Receipt Reprint',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isSi
                    ? 'අංක #${r.manualReceiptNo} රිසිට්පත නැවත මුද්‍රණය කිරීමට හේතුව ඇතුළත් කරන්න.'
                    : 'Enter a reason to reprint receipt #${r.manualReceiptNo} (audit logged).',
                style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textDark),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                decoration: InputDecoration(
                  labelText: isSi ? 'නැවත මුද්‍රණයට හේතුව (විගණනය වේ)' : 'Reprint Reason (Audit Logged)',
                  hintText: isSi ? 'උදා. මුද්‍රණ දෝෂය' : 'e.g. Printer error',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: Text(LocalizationService.tr('cancel', lang: lang)),
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.print_rounded, size: 18),
              onPressed: () => Navigator.pop(dlgCtx, true),
              label: Text(isSi ? 'දැන් මුද්‍රණය කරන්න' : 'Print Now'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final reason = reasonController.text.trim();
      final approver = appState.collectorName.isNotEmpty ? appState.collectorName : appState.collectorId;
      appState.recordAuthorizedReprint(
        receiptNo: r.manualReceiptNo,
        approvedBy: approver,
        reason: reason.isNotEmpty ? reason : 'Authorized reprint',
      );
      final printed = await ReceiptPrinterService.printReceiptDirect(r, isReprint: true, copyMode: copyMode);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              printed
                  ? (isSi
                      ? 'අංක #${r.manualReceiptNo} රිසිට්පත සාර්ථකව නැවත මුද්‍රණය කරන ලදී.'
                      : 'Receipt #${r.manualReceiptNo} reprinted and logged to audit trail.')
                  : (isSi
                      ? 'මුද්‍රණ යන්ත්‍රය (MTP-3) සම්බන්ධ කරගත නොහැකි විය. කරුණාකර Printer එක On කර ඇත්දැයි බලන්න.'
                      : 'Could not connect to thermal printer. Please verify printer is ON.'),
            ),
            backgroundColor: printed ? AppTheme.successGreen : AppTheme.dangerRed,
          ),
        );
      }
      return;
    }

    final result = await showDialog<_ReprintApprovalOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ReprintApprovalDialog(
        receipt: r,
        appState: appState,
        lang: lang,
        copyMode: copyMode,
      ),
    );

    if (result == null || !result.approved || !context.mounted) return;

    if (result.requestId > 0) {
      await appState.consumeReprintApproval(result.requestId);
    }

    appState.recordAuthorizedReprint(
      receiptNo: r.manualReceiptNo,
      approvedBy: result.approvedBy,
      reason: result.reason,
    );

    final printed = await ReceiptPrinterService.printReceiptDirect(r, isReprint: true, copyMode: copyMode);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            printed
                ? (isSi
                    ? 'අංක #${r.manualReceiptNo} රිසිට්පත සාර්ථකව නැවත මුද්‍රණය කරන ලදී.'
                    : 'Receipt #${r.manualReceiptNo} reprinted and logged to audit trail.')
                : (isSi
                    ? 'මුද්‍රණ යන්ත්‍රය (MTP-3) සම්බන්ධ කරගත නොහැකි විය. කරුණාකර Printer එක On කර ඇත්දැයි බලන්න.'
                    : 'Could not connect to thermal printer. Please verify printer is ON.'),
          ),
          backgroundColor: printed ? AppTheme.successGreen : AppTheme.dangerRed,
        ),
      );
    }
  }
}

class _ReceiptDocumentRecord {
  final int id;
  final String fileName;
  final String driveFileId;
  final String driveViewUrl;
  final DateTime uploadedAt;

  const _ReceiptDocumentRecord({
    required this.id,
    required this.fileName,
    required this.driveFileId,
    required this.driveViewUrl,
    required this.uploadedAt,
  });

  factory _ReceiptDocumentRecord.fromJson(Map<String, dynamic> json) {
    final fileId = json['driveFileId']?.toString() ?? '';
    final rawUrl = json['driveViewUrl']?.toString() ?? '';
    return _ReceiptDocumentRecord(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      fileName: json['fileName']?.toString() ?? 'Document.pdf',
      driveFileId: fileId,
      driveViewUrl: rawUrl.isNotEmpty
          ? rawUrl
          : (fileId.isNotEmpty ? 'https://drive.google.com/file/d/$fileId/view' : ''),
      uploadedAt: json['uploadedAt'] != null
          ? DateTime.tryParse(json['uploadedAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

class _ReceiptDetailsSheet extends StatefulWidget {
  final Receipt receipt;
  final AppState appState;
  final String lang;
  final ValueChanged<ReceiptCopyMode> onReprint;

  const _ReceiptDetailsSheet({
    required this.receipt,
    required this.appState,
    required this.lang,
    required this.onReprint,
  });

  @override
  State<_ReceiptDetailsSheet> createState() => _ReceiptDetailsSheetState();
}

class _ReceiptDetailsSheetState extends State<_ReceiptDetailsSheet> {
  int _selectedCopyTab = 0;
  bool _isLoadingDocs = true;
  List<_ReceiptDocumentRecord> _docs = [];

  @override
  void initState() {
    super.initState();
    _fetchDocuments();
  }

  Future<void> _fetchDocuments() async {
    setState(() => _isLoadingDocs = true);
    try {
      final url = '${widget.appState.apiBaseUrl}/documents/receipt/${Uri.encodeComponent(widget.receipt.manualReceiptNo)}';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200 && mounted) {
        final List<dynamic> list = jsonDecode(res.body);
        setState(() {
          _docs = list.map((e) => _ReceiptDocumentRecord.fromJson(e)).toList();
          _isLoadingDocs = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoadingDocs = false);
  }

  Future<void> _openScanner() async {
    final result = await Navigator.push<UploadedDriveDocResult>(
      context,
      MaterialPageRoute(
        builder: (_) => DocumentScanScreen(receipt: widget.receipt),
      ),
    );
    if (result != null && mounted) {
      await _fetchDocuments();
      if (mounted) {
        final isSi = widget.lang == 'si';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? 'Google Drive වෙත සාර්ථකව Upload විය: ${result.fileName}'
                  : 'Uploaded to Google Drive: ${result.fileName}',
            ),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    }
  }

  Future<void> _viewDocument(_ReceiptDocumentRecord doc) async {
    if (doc.driveFileId.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InAppDocumentViewerScreen(
          fileId: doc.driveFileId,
          fileName: doc.fileName,
          driveViewUrl: doc.driveViewUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSi = widget.lang == 'si';
    final r = widget.receipt;

    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (_, scrollController) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFFF1F5F9),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            // Modal Handle
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: scrollController,
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 500),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ThermalReceiptView(
                          receipt: r,
                          selectedTab: _selectedCopyTab,
                          onTabChanged: (tab) => setState(() => _selectedCopyTab = tab),
                        ),
                        const SizedBox(height: 16),

                        // Controlled Reprint with Supervisor Approval
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.supervisor_account_rounded, color: Color(0xFFD97706), size: 18),
                                  const SizedBox(width: 8),
                                  Text(
                                    (widget.appState.isAdmin || widget.appState.isManager || widget.appState.isSupervisor)
                                        ? (isSi ? 'සුපර්වයිසර් / කළමනාකරු අනුමැතිය' : 'Supervisor / Manager Direct Reprint')
                                        : (isSi ? 'සුපර්වයිසර් අනුමැතිය අවශ්‍යයි' : 'Supervisor Approval Required'),
                                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: const Color(0xFF92400E)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                (widget.appState.isAdmin || widget.appState.isManager || widget.appState.isSupervisor)
                                    ? (isSi
                                        ? 'ඔබට කෙලින්ම රිසිට්පත නැවත මුද්‍රණය කළ හැක.'
                                        : 'You can reprint this receipt directly with an audit reason.')
                                    : (isSi
                                        ? 'නැවත මුද්‍රණය කිරීම සඳහා ඔබගේ සුපර්වයිසර් වෙත ඉල්ලීමක් යොමු කර අනුමැතිය ලබාගත යුතුය.'
                                        : 'Reprinting requires approval from your assigned supervisor.'),
                                style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF78350F)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Reprint button
                        ElevatedButton.icon(
                          icon: const Icon(Icons.print_rounded, size: 18),
                          label: Text(
                            _selectedCopyTab == 1
                                ? (isSi ? 'Customer Copy පමණක් නැවත මුද්‍රණය' : 'Reprint Customer Copy Only')
                                : _selectedCopyTab == 2
                                    ? (isSi ? 'Accounts Copy පමණක් නැවත මුද්‍රණය' : 'Reprint Accounts Copy Only')
                                    : (isSi ? 'පිටපත් 2ම නැවත මුද්‍රණය කරන්න (All)' : 'Reprint Receipt (Both Copies)'),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryNavy,
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: () {
                            ReceiptCopyMode copyMode;
                            switch (_selectedCopyTab) {
                              case 1:
                                copyMode = ReceiptCopyMode.customerOnly;
                                break;
                              case 2:
                                copyMode = ReceiptCopyMode.accountsOnly;
                                break;
                              case 0:
                              default:
                                copyMode = ReceiptCopyMode.all;
                                break;
                            }
                            widget.onReprint(copyMode);
                          },
                        ),
                        const SizedBox(height: 10),

                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(LocalizationService.tr('cancel', lang: widget.lang)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReprintApprovalOutcome {
  final bool approved;
  final int requestId;
  final String approvedBy;
  final String reason;

  const _ReprintApprovalOutcome({
    required this.approved,
    required this.requestId,
    required this.approvedBy,
    required this.reason,
  });
}

class _ReprintApprovalDialog extends StatefulWidget {
  final Receipt receipt;
  final AppState appState;
  final String lang;
  final ReceiptCopyMode copyMode;

  const _ReprintApprovalDialog({
    required this.receipt,
    required this.appState,
    required this.lang,
    required this.copyMode,
  });

  @override
  State<_ReprintApprovalDialog> createState() => _ReprintApprovalDialogState();
}

class _ReprintApprovalDialogState extends State<_ReprintApprovalDialog> {
  late final TextEditingController _reasonController;
  Timer? _pollTimer;

  bool _isSending = false;
  bool _isWaiting = false;
  bool _isRejected = false;
  int _requestId = 0;
  String _managerName = 'Supervisor';
  String? _rejectedBy;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    final isSi = widget.lang == 'si';
    _reasonController = TextEditingController(
      text: isSi ? 'මුද්‍රණ යන්ත්‍ර දෝෂය හෝ හානි වූ මුල් පිටපත' : 'Printer paper jam or damaged original',
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _sendRequest() async {
    if (_isSending) return;
    final reason = _reasonController.text.trim();
    setState(() {
      _isSending = true;
      _errorMsg = null;
      _isRejected = false;
    });

    final res = await widget.appState.requestReprintApproval(
      receipt: widget.receipt,
      copyMode: widget.copyMode.name,
      reason: reason.isNotEmpty ? reason : 'Authorized reprint',
    );

    if (!mounted) return;
    if (res['success'] != true) {
      setState(() {
        _isSending = false;
        _errorMsg = res['error']?.toString() ?? 'Could not send reprint request.';
      });
      return;
    }

    final int reqId = res['requestId'] is int
        ? res['requestId'] as int
        : int.tryParse(res['requestId']?.toString() ?? '0') ?? 0;
    final String mgrName = res['managerName']?.toString() ?? 'Supervisor';

    if (res['isApproved'] == true) {
      Navigator.pop(
        context,
        _ReprintApprovalOutcome(
          approved: true,
          requestId: reqId,
          approvedBy: res['approvedBy']?.toString() ?? mgrName,
          reason: reason.isNotEmpty ? reason : 'Authorized reprint',
        ),
      );
      return;
    }

    setState(() {
      _isSending = false;
      _isWaiting = true;
      _requestId = reqId;
      _managerName = mgrName;
    });

    _startPolling();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _checkStatus());
  }

  Future<void> _checkStatus() async {
    if (_requestId <= 0 || !mounted) return;
    final status = await widget.appState.checkReprintRequestStatus(_requestId);
    if (!mounted) return;

    if (status['isApproved'] == true) {
      _pollTimer?.cancel();
      final reason = _reasonController.text.trim();
      Navigator.pop(
        context,
        _ReprintApprovalOutcome(
          approved: true,
          requestId: _requestId,
          approvedBy: status['approvedBy']?.toString() ?? _managerName,
          reason: reason.isNotEmpty ? reason : 'Authorized reprint',
        ),
      );
    } else if (status['isRejected'] == true) {
      _pollTimer?.cancel();
      setState(() {
        _isWaiting = false;
        _isRejected = true;
        _rejectedBy = status['approvedBy']?.toString() ?? _managerName;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSi = widget.lang == 'si';
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(
            _isRejected
                ? Icons.block_rounded
                : (_isWaiting ? Icons.hourglass_top_rounded : Icons.supervisor_account_rounded),
            color: _isRejected ? AppTheme.dangerRed : AppTheme.primaryBlue,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _isRejected
                  ? (isSi ? 'ඉල්ලීම ප්‍රතික්ෂේප විය' : 'Request Rejected')
                  : (_isWaiting
                      ? (isSi ? 'අනුමැතිය අපේක්ෂාවෙන්...' : 'Waiting for Approval')
                      : (isSi ? 'සුපර්වයිසර් අවසරය ඉල්ලන්න' : 'Request Supervisor Approval')),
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
            Text(
              'Receipt #${widget.receipt.manualReceiptNo} • ${widget.receipt.customerName}',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
            ),
            const SizedBox(height: 12),
            if (!_isWaiting && !_isRejected) ...[
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.send_rounded, size: 17, color: Color(0xFF2563EB)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isSi
                            ? 'මෙම රිසිට්පත නැවත මුද්‍රණය කිරීමට ඔබට පවරා ඇති සුපර්වයිසර් වෙත අනුමැති ඉල්ලීම යවනු ලැබේ.'
                            : 'A reprint approval request will be sent to your assigned supervisor. Printing starts automatically once approved.',
                        style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF1E3A8A), height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reasonController,
                decoration: InputDecoration(
                  labelText: isSi ? 'නැවත මුද්‍රණයට හේතුව (විගණනය වේ)' : 'Reprint Reason (Audit Logged)',
                  hintText: isSi ? 'උදා. මුද්‍රණ දෝෂය' : 'e.g. Printer error',
                ),
              ),
              if (_errorMsg != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMsg!,
                  style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.dangerRed, fontWeight: FontWeight.w600),
                ),
              ],
            ] else if (_isWaiting) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF86EFAC)),
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFF16A34A)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isSi
                                ? '$_managerName වෙත ඉල්ලීම යවන ලදී'
                                : 'Approval request sent to $_managerName',
                            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.bold, color: const Color(0xFF166534)),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isSi
                                ? 'අනුමැතිය ලැබුණු වහාම මුද්‍රණය ස්වයංක්‍රීයව ආරම්භ වේ.'
                                : 'Printing will start automatically once approved.',
                            style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF15803D)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (_isRejected) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Text(
                  isSi
                      ? '${_rejectedBy ?? 'Supervisor'} විසින් මෙම නැවත මුද්‍රණ ඉල්ලීම ප්‍රතික්ෂේප කරන ලදී.'
                      : 'This reprint request was rejected by ${_rejectedBy ?? 'Supervisor'}.',
                  style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF991B1B), fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_isRejected
              ? (isSi ? 'වසන්න' : 'Close')
              : LocalizationService.tr('cancel', lang: widget.lang)),
        ),
        if (!_isWaiting && !_isRejected)
          ElevatedButton.icon(
            icon: _isSending
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.send_rounded, size: 17),
            onPressed: _isSending ? null : _sendRequest,
            label: Text(isSi ? 'සුපර්වයිසර් වෙත යවන්න' : 'Send Request to Supervisor'),
          )
        else if (_isWaiting)
          ElevatedButton.icon(
            icon: const Icon(Icons.refresh_rounded, size: 17),
            onPressed: _checkStatus,
            label: Text(isSi ? 'දැන් පරීක්ෂා කරන්න' : 'Check Now'),
          )
        else if (_isRejected)
          ElevatedButton.icon(
            icon: const Icon(Icons.refresh_rounded, size: 17),
            onPressed: _sendRequest,
            label: Text(isSi ? 'නැවත යවන්න' : 'Send Again'),
          ),
      ],
    );
  }
}
