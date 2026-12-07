import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../models/receipt.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import 'visited_locations_screen.dart';

class CollectorBreakdownSummary {
  final String collectorId;
  final String collectorName;
  final String? managerName;
  final double totalCash;
  final double totalCheque;
  final double totalAmount;
  final int receiptsCount;
  final List<Receipt> receipts;

  CollectorBreakdownSummary({
    required this.collectorId,
    required this.collectorName,
    this.managerName,
    required this.totalCash,
    required this.totalCheque,
    required this.totalAmount,
    required this.receiptsCount,
    required this.receipts,
  });
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _filterTodayOnly = true;
  String? _selectedCollectorId;
  final Set<String> _expandedCollectorIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final appState = Provider.of<AppState>(context, listen: false);
      appState.fetchRealtimeReceipts();
      appState.fetchRealtimeCustomers();
      appState.fetchAllUsers();
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final lang = appState.currentLanguage;
    final isSi = lang == 'si';
    final currency = NumberFormat('#,##0.00', 'en_US');

    final now = DateTime.now();

    // 1. Filter receipts based on date toggle (Today vs All-time)
    final allReceipts = appState.receipts;
    final timeframeReceipts = _filterTodayOnly
        ? allReceipts.where((r) {
            return r.createdAt.year == now.year &&
                r.createdAt.month == now.month &&
                r.createdAt.day == now.day;
          }).toList()
        : allReceipts;

    // 2. Identify collectors supervised under this user
    // Managers see collectors assigned to them (or unassigned), Admins see all collectors
    final allUsers = appState.allUsers;
    final Map<String, String> userNamesById = {};
    final Map<String, String> managerNamesById = {};
    final Set<String> supervisedCollectorIds = {};

    for (final u in allUsers) {
      userNamesById[u.collectorId] = u.fullName.isNotEmpty ? u.fullName : u.username;
      if (u.managerName != null && u.managerName!.isNotEmpty) {
        managerNamesById[u.collectorId] = u.managerName!;
      }

      if (appState.isAdmin) {
        if (u.isCollector) supervisedCollectorIds.add(u.collectorId);
      } else if (appState.isManager) {
        if (u.isCollector && (u.managerId == appState.collectorId || u.managerId == null || u.managerId!.isEmpty)) {
          supervisedCollectorIds.add(u.collectorId);
        }
      } else {
        if (u.collectorId == appState.collectorId) {
          supervisedCollectorIds.add(u.collectorId);
        }
      }
    }

    // Also include any collector IDs from real receipts so field records are never lost
    for (final r in timeframeReceipts) {
      if (r.collectorId.isNotEmpty) {
        if (appState.isAdmin) {
          supervisedCollectorIds.add(r.collectorId);
        } else if (appState.isManager) {
          // If collector is in supervised set or not assigned to another manager
          final user = allUsers.firstWhere(
            (u) => u.collectorId == r.collectorId,
            orElse: () => allUsers.firstWhere(
              (u) => u.fullName.toLowerCase() == r.collectorName.toLowerCase(),
              orElse: () => allUsers.first,
            ),
          );
          if (user.managerId == null || user.managerId!.isEmpty || user.managerId == appState.collectorId) {
            supervisedCollectorIds.add(r.collectorId);
          }
        } else {
          if (r.collectorId == appState.collectorId) supervisedCollectorIds.add(r.collectorId);
        }
      }
    }

    // 3. Build individual collector breakdown summaries
    final List<CollectorBreakdownSummary> collectorSummaries = [];
    for (final colId in supervisedCollectorIds) {
      final colReceipts = timeframeReceipts.where((r) => r.collectorId == colId).toList();
      double cashSum = 0.0;
      double chequeSum = 0.0;

      for (final r in colReceipts) {
        if (r.paymentMethod == PaymentMethod.cash) {
          cashSum += r.totalAmount;
        } else {
          chequeSum += r.totalAmount;
        }
      }

      final colName = userNamesById[colId] ??
          (colReceipts.isNotEmpty && colReceipts.first.collectorName.isNotEmpty
              ? colReceipts.first.collectorName
              : colId);

      collectorSummaries.add(CollectorBreakdownSummary(
        collectorId: colId,
        collectorName: colName,
        managerName: managerNamesById[colId],
        totalCash: cashSum,
        totalCheque: chequeSum,
        totalAmount: cashSum + chequeSum,
        receiptsCount: colReceipts.length,
        receipts: colReceipts,
      ));
    }

    // Sort: collectors with higher collection or receipts first
    collectorSummaries.sort((a, b) => b.totalAmount.compareTo(a.totalAmount));

    // 4. Receipts filtered by collector dropdown (if one selected)
    final displayedReceipts = _selectedCollectorId != null
        ? timeframeReceipts.where((r) => r.collectorId == _selectedCollectorId).toList()
        : timeframeReceipts;

    final totalCollected = displayedReceipts.fold<double>(0.0, (sum, r) => sum + r.totalAmount);
    final totalCash = displayedReceipts
        .where((r) => r.paymentMethod == PaymentMethod.cash)
        .fold<double>(0.0, (sum, r) => sum + r.totalAmount);
    final totalCheque = displayedReceipts
        .where((r) => r.paymentMethod == PaymentMethod.cheque)
        .fold<double>(0.0, (sum, r) => sum + r.totalAmount);

    final activeCollectorCount = collectorSummaries.where((c) => c.receiptsCount > 0).length;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F1E36),
        iconTheme: const IconThemeData(color: Colors.white),
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSi ? 'දළ විශ්ලේෂණ පුවරුව' : 'Operations Dashboard',
              style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            Text(
              isSi ? 'සජීවී ක්ෂේත්‍ර දත්ත සහ කළමනාකරණ නිරීක්ෂණ' : 'Live Field Progress & Collector Monitoring',
              style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF94A3B8)),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white70),
            tooltip: isSi ? 'නැවත පූරණය කරන්න' : 'Refresh Realtime Data',
            onPressed: () {
              appState.fetchRealtimeReceipts();
              appState.fetchRealtimeCustomers();
              appState.fetchAllUsers();
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Pending Day-Start Requests Card
                if (appState.pendingAccessRequests.isNotEmpty) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFF86EFAC), width: 1.2),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.how_to_reg_rounded, color: Color(0xFF15803D), size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  isSi ? 'දින ආරම්භක අවසර ඉල්ලීම්' : 'Pending Day-Start Requests',
                                  style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.bold, color: const Color(0xFF14532D)),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDCFCE7),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFF86EFAC)),
                              ),
                              child: Text(
                                '${appState.pendingAccessRequests.length} ${isSi ? 'අපේක්ෂිතයි' : 'Pending'}',
                                style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: const Color(0xFF15803D)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ...appState.pendingAccessRequests.map((req) {
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Icon(Icons.person, color: Color(0xFF2563EB), size: 16),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${req.collectorName} (${req.collectorId})',
                                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.bold),
                                      ),
                                      Text(
                                        '${DateFormat('hh:mm a').format(req.createdAt)} • ${isSi ? 'දින ආරම්භය Unlock කරන්න' : 'Day Start Unlock Request'}',
                                        style: GoogleFonts.inter(fontSize: 10.5, color: AppTheme.textMuted),
                                      ),
                                      if (appState.isAdmin && (req.managerName != null || req.managerId != null))
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Text(
                                            isSi
                                                ? 'Supervisor: ${req.managerName ?? req.managerId} • තවම අනුමත කර නැත'
                                                : 'Supervisor: ${req.managerName ?? req.managerId} • Pending Supervisor Approval',
                                            style: GoogleFonts.inter(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: const Color(0xFFD97706),
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.check, size: 14),
                                  label: Text(
                                    isSi ? 'අවසර දෙන්න' : 'Approve',
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    elevation: 0,
                                  ),
                                  onPressed: () async {
                                    final ok = await appState.approveCollectorAccessRequest(req.id);
                                    if (ok && context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            isSi
                                                ? '${req.collectorName} හට සාර්ථකව අවසර ලබා දෙන ලදී!'
                                                : 'Access approved for ${req.collectorName}!',
                                          ),
                                          backgroundColor: const Color(0xFF16A34A),
                                        ),
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],

                // -------------------------------------------------------------
                // 1ST BUTTON / PRIMARY FEATURE CARD: "VIEW VISITED LOCATIONS"
                // -------------------------------------------------------------
                Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1E3A8A), Color(0xFF3B82F6)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF1E3A8A).withOpacity(0.3),
                        blurRadius: 16,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VisitedLocationsScreen(
                              initialCollectorId: _selectedCollectorId,
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.18),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: Colors.white.withOpacity(0.25)),
                                  ),
                                  child: const Icon(
                                    Icons.map_rounded,
                                    color: Colors.white,
                                    size: 28,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.touch_app, size: 14, color: Colors.white),
                                      const SizedBox(width: 4),
                                      Text(
                                        isSi ? 'සිතියම විවෘත කරන්න' : 'View on Map',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              isSi ? 'පිවිසි ස්ථාන සහ මාර්ග නිරීක්ෂණය' : 'View Visited Locations & Routes',
                              style: GoogleFonts.outfit(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isSi
                                  ? 'මුදල් එකතුකරන්නන් ගමන් කළ මාර්ගය, පිවිසි ස්ථාන අනුපිළිවෙල (1, 2, 3...) සහ බිල්පත් කළ දත්ත සිතියමෙන් බලන්න.'
                                  : 'Explore collector routes, sequence of visited places (1, 2, 3...) and detailed billing receipts on interactive map.',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: const Color(0xFFDBEAFE),
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.timeline, color: Color(0xFF93C5FD), size: 16),
                                  const SizedBox(width: 8),
                                  Text(
                                    isSi
                                        ? '${displayedReceipts.length} ක් පිවිසි ස්ථාන සටහන්ව ඇත'
                                        : '${displayedReceipts.length} Visited Stops Recorded',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(Icons.arrow_forward, color: Colors.white, size: 14),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // -------------------------------------------------------------
                // FILTER BAR: TIMEFRAME (Today vs All) & COLLECTOR SELECTOR
                // -------------------------------------------------------------
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.tune_rounded, size: 18, color: Color(0xFF4F46E5)),
                              const SizedBox(width: 6),
                              Text(
                                isSi ? 'දත්ත පෙරහන' : 'Filter Collections',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.textDark,
                                ),
                              ),
                            ],
                          ),
                          // Today vs All Toggle
                          Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            padding: const EdgeInsets.all(2),
                            child: Row(
                              children: [
                                InkWell(
                                  onTap: () => setState(() => _filterTodayOnly = true),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: _filterTodayOnly ? const Color(0xFF0F1E36) : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      isSi ? 'අද දින' : 'Today',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: _filterTodayOnly ? Colors.white : const Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap: () => setState(() => _filterTodayOnly = false),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: !_filterTodayOnly ? const Color(0xFF0F1E36) : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      isSi ? 'සියලු දින' : 'All Time',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: !_filterTodayOnly ? Colors.white : const Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (appState.isManager || appState.isAdmin) ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String?>(
                          value: _selectedCollectorId,
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            prefixIcon: const Icon(Icons.person_pin_rounded, size: 18, color: Color(0xFF4F46E5)),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                            ),
                          ),
                          hint: Text(
                            isSi ? 'සියලුම මුදල් එකතුකරන්නන් (All Collectors)' : 'All Collectors Under Management',
                            style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textDark),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(
                                isSi ? 'සියලුම මුදල් එකතුකරන්නන් (All Collectors)' : 'All Collectors Under Management',
                                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                            ),
                            ...collectorSummaries.map((c) => DropdownMenuItem<String?>(
                                  value: c.collectorId,
                                  child: Text(
                                    '${c.collectorName} (${c.collectorId})',
                                    style: GoogleFonts.inter(fontSize: 12),
                                  ),
                                )),
                          ],
                          onChanged: (val) => setState(() => _selectedCollectorId = val),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // -------------------------------------------------------------
                // STAT CARDS (COLLECTION OVERVIEW)
                // -------------------------------------------------------------
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricCard(
                        title: isSi ? 'මුළු එකතු කිරීම' : 'Total Collected',
                        value: 'Rs. ${currency.format(totalCollected)}',
                        icon: Icons.payments,
                        color: const Color(0xFF10B981),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildMetricCard(
                        title: isSi ? 'නිකුත් කළ රිසිට්පත්' : 'Receipts Issued',
                        value: '${displayedReceipts.length}',
                        icon: Icons.receipt_long,
                        color: const Color(0xFF0284C7),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricCard(
                        title: isSi ? 'මුදලින් (Cash)' : 'Cash Collected',
                        value: 'Rs. ${currency.format(totalCash)}',
                        icon: Icons.local_atm,
                        color: const Color(0xFF059669),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildMetricCard(
                        title: isSi ? 'චෙක්පත් (Cheque)' : 'Cheque Collected',
                        value: 'Rs. ${currency.format(totalCheque)}',
                        icon: Icons.assignment_outlined,
                        color: const Color(0xFF8B5CF6),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),

                // -------------------------------------------------------------
                // CASH COLLECTORS BREAKDOWN SECTION (වෙන වෙනම)
                // User requirement: "Manager ta pennanna ona data cash collectorslage wena wenama"
                // -------------------------------------------------------------
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.people_alt_rounded, color: Color(0xFF4F46E5), size: 18),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isSi ? 'මුදල් එකතුකරන්නන්ගේ විස්තර (වෙන වෙනම)' : 'Cash Collectors Breakdown',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.textDark,
                              ),
                            ),
                            Text(
                              isSi
                                  ? 'සක්‍රීය එකතුකරන්නන් $activeCollectorCount ක් යටතේ දත්ත'
                                  : '$activeCollectorCount active collectors under management',
                              style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: Text(
                        '${collectorSummaries.length} Total',
                        style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: const Color(0xFF1D4ED8)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                if (collectorSummaries.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Center(
                      child: Text(
                        isSi ? 'පවරා ඇති එකතුකරන්නන් කිසිවෙක් හමු නොවීය.' : 'No collectors found under your management.',
                        style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                      ),
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: collectorSummaries.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final item = collectorSummaries[index];
                      return _buildCollectorCard(context, item, currency, isSi);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCollectorCard(
    BuildContext context,
    CollectorBreakdownSummary item,
    NumberFormat currency,
    bool isSi,
  ) {
    final isExpanded = _expandedCollectorIds.contains(item.collectorId);
    final initials = item.collectorName.isNotEmpty
        ? item.collectorName.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join('').toUpperCase()
        : 'C';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Avatar, Name, ID & Route View Button
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: const Color(0xFFEEF2FF),
                  child: Text(
                    initials,
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: const Color(0xFF4F46E5)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.collectorName,
                        style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'ID: ${item.collectorId}${item.managerName != null ? ' • Mgr: ${item.managerName}' : ''}',
                        style: GoogleFonts.inter(fontSize: 10.5, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                // Action: View Map Route
                ElevatedButton.icon(
                  icon: const Icon(Icons.map_outlined, size: 14),
                  label: Text(isSi ? 'මාර්ගය' : 'View Route', style: const TextStyle(fontSize: 11)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F1E36),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => VisitedLocationsScreen(initialCollectorId: item.collectorId),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Separate Cash vs Cheque vs Total Breakdown
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  // Cash
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.local_atm, size: 12, color: Color(0xFF16A34A)),
                            const SizedBox(width: 4),
                            Text(
                              isSi ? 'මුදලින් (Cash)' : 'Cash',
                              style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF16A34A), fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Rs. ${currency.format(item.totalCash)}',
                          style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.bold, color: const Color(0xFF15803D)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Container(height: 24, width: 1, color: const Color(0xFFCBD5E1)),
                  const SizedBox(width: 8),
                  // Cheque
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.assignment_outlined, size: 12, color: Color(0xFF2563EB)),
                            const SizedBox(width: 4),
                            Text(
                              isSi ? 'චෙක්පත්' : 'Cheques',
                              style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF2563EB), fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Rs. ${currency.format(item.totalCheque)}',
                          style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.bold, color: const Color(0xFF1D4ED8)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Container(height: 24, width: 1, color: const Color(0xFFCBD5E1)),
                  const SizedBox(width: 8),
                  // Total
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.payments, size: 12, color: Color(0xFF475569)),
                            const SizedBox(width: 4),
                            Text(
                              isSi ? 'එකතුව' : 'Total',
                              style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF475569), fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Rs. ${currency.format(item.totalAmount)}',
                          style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: const Color(0xFF0F172A)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Receipts details toggle button
            InkWell(
              onTap: () {
                setState(() {
                  if (isExpanded) {
                    _expandedCollectorIds.remove(item.collectorId);
                  } else {
                    _expandedCollectorIds.add(item.collectorId);
                  }
                });
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.receipt_long, size: 14, color: Color(0xFF64748B)),
                        const SizedBox(width: 6),
                        Text(
                          isSi
                              ? 'රිසිට්පත් ${item.receiptsCount} ක් නිකුත් කර ඇත'
                              : '${item.receiptsCount} Receipts Issued',
                          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF475569)),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text(
                          isExpanded ? (isSi ? 'සඟවන්න' : 'Hide') : (isSi ? 'බලන්න' : 'Details'),
                          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: const Color(0xFF4F46E5)),
                        ),
                        Icon(
                          isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                          size: 16,
                          color: const Color(0xFF4F46E5),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Expanded Receipts List
            if (isExpanded) ...[
              const Divider(height: 14),
              if (item.receipts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: Text(
                      isSi ? 'තෝරාගත් කාල සීමාව තුළ රිසිට්පත් නිකුත් කර නැත.' : 'No receipts recorded for this timeframe.',
                      style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: item.receipts.length,
                  separatorBuilder: (_, __) => const Divider(height: 10, color: Color(0xFFF1F5F9)),
                  itemBuilder: (context, i) {
                    final r = item.receipts[i];
                    final isCash = r.paymentMethod == PaymentMethod.cash;
                    final timeFormatted = DateFormat('hh:mm a').format(r.createdAt);

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: isCash ? const Color(0xFFDCFCE7) : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(
                              isCash ? Icons.local_atm : Icons.assignment_outlined,
                              size: 12,
                              color: isCash ? const Color(0xFF16A34A) : const Color(0xFF2563EB),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.customerName.isNotEmpty ? r.customerName : r.customerCode,
                                  style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '${r.manualReceiptNo} • $timeFormatted',
                                  style: GoogleFonts.inter(fontSize: 10, color: AppTheme.textMuted),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            'Rs. ${currency.format(r.totalAmount)}',
                            style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: const Color(0xFF0F172A)),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ],
        ),
      ),
    );
  }
}
