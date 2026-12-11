import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state.dart';
import '../../services/localization_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/jay_pharma_logo.dart';
import 'collector_deliveries_view.dart';
import 'head_office_delivery_view.dart';

class DeliveryManagementScreen extends StatefulWidget {
  final bool isStandaloneHome;
  final VoidCallback? onSignOut;

  const DeliveryManagementScreen({
    super.key,
    this.isStandaloneHome = false,
    this.onSignOut,
  });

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
    final lang = appState.currentLanguage;
    final isSi = lang == 'si';
    final isHeadOffice =
        appState.isAdmin || appState.isSupervisor || appState.isManager || appState.isOffice;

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

    final isWide = MediaQuery.of(context).size.width >= 800;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isStandaloneHome,
        backgroundColor: AppTheme.primaryNavy,
        foregroundColor: Colors.white,
        title: widget.isStandaloneHome
            ? Row(
                children: [
                  const JayPharmaLogo(size: 36, isDark: true, showText: true),
                  if (isWide) ...[
                    const SizedBox(width: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.local_shipping_outlined, size: 14, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 6),
                          Text(
                            isSi ? 'Office • Delivery Management' : 'Office • Delivery Management',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              )
            : Text(
                isSi ? 'Delivery Management' : 'Delivery Management',
                style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.bold),
              ),
        actions: [
          if (widget.isStandaloneHome && isWide)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.person_outline, size: 16, color: Colors.white70),
                    const SizedBox(width: 5),
                    Text(
                      appState.collectorName.isNotEmpty
                          ? appState.collectorName
                          : appState.currentUser.username,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (widget.isStandaloneHome)
            TextButton(
              onPressed: () {
                appState.toggleLanguage(lang == 'en' ? 'si' : 'en');
              },
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.language, size: 16, color: Color(0xFF38BDF8)),
                  const SizedBox(width: 4),
                  Text(
                    lang == 'en' ? 'සිංහල' : 'English',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          IconButton(
            tooltip: isSi ? 'නැවුම් කරන්න' : 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _headOfficeKey.currentState?.refreshReconciliation();
            },
          ),
          if (widget.isStandaloneHome && widget.onSignOut != null)
            IconButton(
              icon: const Icon(Icons.logout, color: Colors.white70),
              tooltip: LocalizationService.tr('sign_out', lang: lang),
              onPressed: widget.onSignOut,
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
