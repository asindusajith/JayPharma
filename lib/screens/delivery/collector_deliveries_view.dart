import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../models/delivery_models.dart';
import '../../providers/app_state.dart';
import '../../services/delivery_offline_queue.dart';
import '../../theme/app_theme.dart';
import 'delivery_invoice_scan_screen.dart';

class CollectorDeliveriesView extends StatefulWidget {
  const CollectorDeliveriesView({super.key});

  @override
  State<CollectorDeliveriesView> createState() => _CollectorDeliveriesViewState();
}

class _CollectorDeliveriesViewState extends State<CollectorDeliveriesView> {
  bool _isLoading = true;
  bool _isSyncingQueue = false;
  List<DeliveryAssignment> _assignments = [];
  List<QueuedDeliveryScan> _queuedScans = [];
  String _filterTab = 'PENDING'; // PENDING, UPLOADED, ALL
  String _search = '';
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    _loadAll();
    _autoSyncTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && _queuedScans.isNotEmpty) {
        _flushOfflineQueue(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await _flushOfflineQueue(silent: true);
    await _fetchDeliveries();
  }

  Future<void> _flushOfflineQueue({bool silent = false}) async {
    final appState = Provider.of<AppState>(context, listen: false);
    final queued = await DeliveryOfflineQueueService.getQueuedScans();
    if (mounted) setState(() => _queuedScans = queued);
    if (queued.isEmpty || _isSyncingQueue) return;

    if (mounted) setState(() => _isSyncingQueue = true);
    final uploaded = await DeliveryOfflineQueueService.flushQueue(appState.apiBaseUrl);
    final remaining = await DeliveryOfflineQueueService.getQueuedScans();
    if (mounted) {
      setState(() {
        _queuedScans = remaining;
        _isSyncingQueue = false;
      });
      if (uploaded > 0) {
        await _fetchDeliveries();
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Synced $uploaded offline scan(s) to Google Drive!'),
              backgroundColor: const Color(0xFF16A34A),
            ),
          );
        }
      }
    }
  }

  Future<void> _fetchDeliveries() async {
    final appState = Provider.of<AppState>(context, listen: false);
    if (mounted) setState(() => _isLoading = true);
    try {
      final url =
          '${appState.apiBaseUrl}/delivery/collector/${Uri.encodeComponent(appState.collectorId)}?fullName=${Uri.encodeComponent(appState.currentUser.fullName)}';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final List<dynamic> list = jsonDecode(res.body);
        setState(() {
          _assignments = list
              .map((e) => DeliveryAssignment.fromJson(e as Map<String, dynamic>))
              .where((a) => !a.isRemoved)
              .toList();
          _isLoading = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _openScanner(DeliveryAssignment a) async {
    if (a.isUploaded) return; // Strict duplicate prevention
    final resultMsg = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => DeliveryInvoiceScanScreen(assignment: a),
      ),
    );
    if (resultMsg != null && mounted) {
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(resultMsg),
            backgroundColor: const Color(0xFF16A34A),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  Future<void> _updateDeliveryStatus(DeliveryAssignment a, String status) async {
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';
    final reasonController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          status == 'NOT_DELIVERED'
              ? (isSi ? 'භාර නොදුන් බව සටහන් කරන්න' : 'Mark as Not Delivered')
              : (isSi ? 'අත්සන් රහිතව භාර දුන් බව' : 'Mark Delivered (Missing Proof)'),
          style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Invoice #${a.invoiceNo} • ${a.customerName}', style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted)),
            const SizedBox(height: 10),
            TextField(
              controller: reasonController,
              decoration: InputDecoration(
                labelText: isSi ? 'හේතුව / සටහන *' : 'Reason / Notes *',
                hintText: status == 'NOT_DELIVERED' ? 'e.g. Shop closed, customer refused' : 'e.g. Stamp unavailable at counter',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isSi ? 'අවලංගු' : 'Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isSi ? 'සුරකින්න' : 'Save'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await http
          .post(
            Uri.parse('${appState.apiBaseUrl}/delivery/assignments/${a.id}/status'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'deliveryStatus': status,
              'notes': reasonController.text.trim(),
            }),
          )
          .timeout(const Duration(seconds: 8));
      await _fetchDeliveries();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isSi = appState.currentLanguage == 'si';
    final currency = NumberFormat('#,##0.00', 'en_US');

    final queuedIds = _queuedScans.map((q) => q.assignmentId).toSet();

    final filtered = _assignments.where((a) {
      if (_filterTab == 'PENDING' && a.isUploaded) return false;
      if (_filterTab == 'UPLOADED' && !a.isUploaded) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.toLowerCase().trim();
        return a.invoiceNo.toLowerCase().contains(q) ||
            a.customerName.toLowerCase().contains(q) ||
            a.town.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    final pendingCount = _assignments.where((a) => !a.isUploaded).length;
    final uploadedCount = _assignments.where((a) => a.isUploaded).length;

    return RefreshIndicator(
      onRefresh: _loadAll,
      child: Column(
        children: [
          // Offline Pending Sync Banner
          if (_queuedScans.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_rounded, color: Color(0xFFD97706), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isSi
                          ? 'Offline Scan ${_queuedScans.length}ක් upload වීමට පොරොත්තුවෙන් ඇත.'
                          : '${_queuedScans.length} scanned invoice(s) queued offline for auto-upload.',
                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF92400E)),
                    ),
                  ),
                  TextButton(
                    onPressed: _isSyncingQueue ? null : () => _flushOfflineQueue(),
                    child: _isSyncingQueue
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(isSi ? 'දැන් Upload' : 'Sync Now', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),

          // Filter & Search Bar
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            color: Colors.white,
            child: Column(
              children: [
                TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: isSi ? 'ඉන්වොයිස් අංකය හෝ පාරිභෝගිකයා සොයන්න...' : 'Search invoice #, customer or town...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _tabChip('PENDING', isSi ? 'බಾಕි ($pendingCount)' : 'Pending ($pendingCount)'),
                    const SizedBox(width: 8),
                    _tabChip('UPLOADED', isSi ? 'Upload වූ ($uploadedCount)' : 'Uploaded ($uploadedCount)'),
                    const SizedBox(width: 8),
                    _tabChip('ALL', isSi ? 'සියල්ල (${_assignments.length})' : 'All (${_assignments.length})'),
                  ],
                ),
              ],
            ),
          ),

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 80),
                          Icon(Icons.local_shipping_outlined, size: 54, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          Center(
                            child: Text(
                              isSi ? 'ඔබට පවරා ඇති Deliveries හමු නොවීය.' : 'No assigned deliveries found.',
                              style: GoogleFonts.inter(fontSize: 13.5, color: AppTheme.textMuted),
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: filtered.length,
                        itemBuilder: (ctx, idx) {
                          final a = filtered[idx];
                          final isQueuedOffline = queuedIds.contains(a.id);
                          return _buildCollectorDeliveryCard(a, currency, isSi, isQueuedOffline);
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _tabChip(String key, String label) {
    final selected = _filterTab == key;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _filterTab = key),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppTheme.primaryNavy : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: selected ? Colors.white : AppTheme.textDark,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCollectorDeliveryCard(DeliveryAssignment a, NumberFormat currency, bool isSi, bool isQueuedOffline) {
    Color badgeBg = const Color(0xFFEFF6FF);
    Color badgeFg = const Color(0xFF1D4ED8);
    String badgeText = isSi ? 'Scan අපේක්ෂිතයි' : 'Awaiting Scan';

    if (a.isUploaded) {
      badgeBg = const Color(0xFFDCFCE7);
      badgeFg = const Color(0xFF15803D);
      badgeText = isSi ? 'Upload සාර්ථකයි ✓' : 'Uploaded ✓';
    } else if (isQueuedOffline) {
      badgeBg = const Color(0xFFFEF3C7);
      badgeFg = const Color(0xFFB45309);
      badgeText = isSi ? 'Offline සුරැකිණි (Sync Pending)' : 'Saved Offline';
    } else if (a.isPendingManualVerification) {
      badgeBg = const Color(0xFFFEF3C7);
      badgeFg = const Color(0xFFB45309);
      badgeText = isSi ? 'අනුමැතිය අපේක්ෂිතයි' : 'Pending Verification';
    } else if (a.deliveryStatus == 'NOT_DELIVERED') {
      badgeBg = const Color(0xFFFEE2E2);
      badgeFg = const Color(0xFFB91C1C);
      badgeText = isSi ? 'භාර නොදෙන ලදී' : 'Not Delivered';
    } else if (a.deliveryStatus == 'DELIVERED_NO_PROOF') {
      badgeBg = const Color(0xFFFFEDD5);
      badgeFg = const Color(0xFFC2410C);
      badgeText = isSi ? 'අත්සන් පිටපත නැත' : 'No Signed Proof';
    } else if (a.deliveryStatus == 'SCAN_UPLOAD_ERROR') {
      badgeBg = const Color(0xFFFEE2E2);
      badgeFg = const Color(0xFFDC2626);
      badgeText = isSi ? 'දෝෂයකි • නැවත Scan' : 'Error • Rescan';
    } else if (a.deliveryStatus == 'AUTHORISED_EXCEPTION') {
      badgeBg = const Color(0xFFF3E8FF);
      badgeFg = const Color(0xFF7E22CE);
      badgeText = isSi ? 'විශේෂ අනුමැතිය' : 'Authorised Exception';
    }

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: a.isUploaded ? const Color(0xFF86EFAC) : const Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Invoice #${a.invoiceNo}',
                    style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.primaryNavy),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(8)),
                  child: Text(badgeText, style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.bold, color: badgeFg)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              a.customerName,
              style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textDark),
            ),
            const SizedBox(height: 2),
            Text(
              '${a.deliveryDate}${a.town.isNotEmpty ? ' • ${a.town}' : ''}${a.routeName.isNotEmpty ? ' • Route: ${a.routeName}' : ''}',
              style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
            ),
            if (a.remarks.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('Remarks: ${a.remarks}', style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF475569))),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Rs. ${currency.format(a.invoiceAmount)}',
                  style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                ),
                if (!a.isUploaded && !isQueuedOffline && a.deliveryStatus != 'AUTHORISED_EXCEPTION')
                  Row(
                    children: [
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, size: 20, color: AppTheme.textMuted),
                        onSelected: (val) => _updateDeliveryStatus(a, val),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'DELIVERED_NO_PROOF',
                            child: Text(isSi ? 'අත්සන් නොමැතිව භාර දුන් බව' : 'Delivered (Missing Signed Proof)'),
                          ),
                          PopupMenuItem(
                            value: 'NOT_DELIVERED',
                            child: Text(isSi ? 'භාර නොදුන් බව' : 'Not Delivered'),
                          ),
                        ],
                      ),
                      const SizedBox(width: 4),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.document_scanner_rounded, size: 16),
                        label: Text(
                          isSi ? 'Scan කරන්න' : 'Scan Invoice',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => _openScanner(a),
                      ),
                    ],
                  )
                else if (a.isUploaded)
                  // Strict Section 6: Collectors can ONLY see upload confirmation (no view/download/edit/delete)
                  Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 14, color: Color(0xFF15803D)),
                      const SizedBox(width: 4),
                      Text(
                        '${a.invoiceNo}.pdf ${isSi ? 'සුරැකිණි' : 'Archived'}',
                        style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF15803D)),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
