import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import 'collector_deliveries_view.dart';
import 'head_office_delivery_view.dart';

class DeliveryManagementScreen extends StatefulWidget {
  const DeliveryManagementScreen({super.key});

  @override
  State<DeliveryManagementScreen> createState() => _DeliveryManagementScreenState();
}

class _DeliveryManagementScreenState extends State<DeliveryManagementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final GlobalKey<HeadOfficeDeliveryViewState> _headOfficeKey =
      GlobalKey<HeadOfficeDeliveryViewState>();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isSi = appState.currentLanguage == 'si';
    final isHeadOffice =
        appState.isAdmin || appState.isSupervisor || appState.isManager;

    if (!isHeadOffice) {
      return Scaffold(
        backgroundColor: AppTheme.backgroundLight,
        appBar: AppBar(
          backgroundColor: AppTheme.primaryNavy,
          foregroundColor: Colors.white,
          title: Text(
            isSi ? 'Deliveries (බෙදාහැරීම්)' : 'Deliveries',
            style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ),
        body: const CollectorDeliveriesView(),
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.primaryNavy,
        foregroundColor: Colors.white,
        title: Text(
          isSi ? 'Delivery Management' : 'Delivery Management',
          style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: isSi ? 'නැවුම් කරන්න' : 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _headOfficeKey.currentState?.refreshReconciliation();
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppTheme.accentCyan,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          labelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
          tabs: [
            Tab(
              icon: const Icon(Icons.upload_file, size: 18),
              text: isSi ? 'Truck Sheet උඩුගත' : 'Truck Sheet Upload',
            ),
            Tab(
              icon: const Icon(Icons.fact_check, size: 18),
              text: isSi ? 'Reconciliation සහ ලේඛන' : 'Reconciliation & Archive',
            ),
          ],
        ),
      ),
      body: HeadOfficeDeliveryView(
        key: _headOfficeKey,
        tabController: _tabController,
      ),
    );
  }
}
