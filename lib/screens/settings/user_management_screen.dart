import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state.dart';
import '../../models/app_user.dart';
import '../../models/customer.dart';
import '../../theme/app_theme.dart';
import '../../services/localization_service.dart';

class UserManagementScreen extends StatefulWidget {
  const UserManagementScreen({super.key});

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchFilter = '';
  String? _expandedUserId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final lang = appState.currentLanguage;
    final isSi = lang == 'si';

    final allUsers = appState.allUsers.where((u) => u.collectorId.trim().isNotEmpty).toList();
    final filteredUsers = _searchFilter.trim().isEmpty
        ? allUsers
        : allUsers.where((u) {
            final q = _searchFilter.toLowerCase().trim();
            return u.fullName.toLowerCase().contains(q) ||
                u.username.toLowerCase().contains(q) ||
                u.collectorId.toLowerCase().contains(q) ||
                u.accessLevel.toLowerCase().contains(q);
          }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          LocalizationService.tr('user_mgmt', lang: lang),
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            tooltip: isSi ? 'යාවත්කාලීන කරන්න' : 'Refresh user list',
            onPressed: () => appState.fetchAllUsers(),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Header Card with User count & Add button
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.03),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(Icons.manage_accounts_rounded, color: Color(0xFF4F46E5), size: 26),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isSi ? 'පරිශීලක කළමනාකරණය' : 'System Users & Access',
                                    style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                  ),
                                  Text(
                                    isSi
                                        ? 'ලියාපදිංචි පරිශීලකයින් ${allUsers.length} ක් පද්ධතියේ ඇත'
                                        : '${allUsers.length} total registered accounts',
                                    style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                                label: Text(
                                  LocalizationService.tr('add_new_user', lang: lang),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF4F46E5),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  elevation: 0,
                                ),
                                onPressed: () => _showCreateUserDialog(context, appState),
                              ),
                            ),
                            if (appState.isAdmin) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: ElevatedButton.icon(
                                  icon: const Icon(Icons.supervisor_account_rounded, size: 18),
                                  label: Text(
                                    isSi ? 'සුපර්වයිසර් පැවරීම' : 'Assign Supervisors',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0F1E36),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    elevation: 0,
                                  ),
                                  onPressed: () => _showAssignSupervisorCollectorDialog(context, appState),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Search Bar
                  TextField(
                    controller: _searchController,
                    onChanged: (val) => setState(() => _searchFilter = val),
                    decoration: InputDecoration(
                      hintText: isSi ? 'නම, ID හෝ username මඟින් සොයන්න...' : 'Search by name, ID or username...',
                      hintStyle: GoogleFonts.inter(fontSize: 13, color: AppTheme.textMuted),
                      prefixIcon: const Icon(Icons.search, color: AppTheme.primaryBlue, size: 20),
                      suffixIcon: _searchFilter.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchFilter = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Users List
                  if (appState.isLoadingUsers)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 36),
                        child: CircularProgressIndicator(color: Color(0xFF4F46E5)),
                      ),
                    )
                  else if (filteredUsers.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Center(
                        child: Column(
                          children: [
                            const Icon(Icons.person_search_rounded, size: 40, color: Color(0xFF94A3B8)),
                            const SizedBox(height: 8),
                            Text(
                              isSi ? 'පරිශීලකයින් කිසිවෙක් හමු නොවීය.' : 'No users found matching search.',
                              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filteredUsers.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final user = filteredUsers[index];
                        return _buildUserTile(context, user, appState);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserTile(BuildContext context, AppUser user, AppState appState) {
    Color roleBgColor;
    Color roleTextColor;
    Color roleBorderColor;

    switch (user.accessLevel.toLowerCase()) {
      case 'admin':
        roleBgColor = const Color(0xFFF3E8FF);
        roleTextColor = const Color(0xFF7E22CE);
        roleBorderColor = const Color(0xFFE9D5FF);
        break;
      case 'supervisor':
      case 'manager':
        roleBgColor = const Color(0xFFEFF6FF);
        roleTextColor = const Color(0xFF1D4ED8);
        roleBorderColor = const Color(0xFFBFDBFE);
        break;
      case 'office':
        roleBgColor = const Color(0xFFE0F2FE);
        roleTextColor = const Color(0xFF0369A1);
        roleBorderColor = const Color(0xFFBAE6FD);
        break;
      case 'collector':
      default:
        roleBgColor = const Color(0xFFECFDF5);
        roleTextColor = const Color(0xFF047857);
        roleBorderColor = const Color(0xFFA7F3D0);
        break;
    }

    final initials = user.fullName.isNotEmpty
        ? user.fullName.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join('').toUpperCase()
        : user.username.isNotEmpty ? user.username.substring(0, 1).toUpperCase() : 'U';

    final lang = appState.currentLanguage;
    final isSi = lang == 'si';
    final isExpanded = _expandedUserId == user.collectorId;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isExpanded
              ? const Color(0xFF4F46E5)
              : (user.isActive ? const Color(0xFFE2E8F0) : const Color(0xFFCBD5E1)),
          width: isExpanded ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isExpanded ? 0.06 : 0.02),
            blurRadius: isExpanded ? 10 : 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () {
              setState(() {
                _expandedUserId = isExpanded ? null : user.collectorId;
              });
            },
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: roleBgColor,
                    child: Text(
                      initials,
                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: roleTextColor),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                user.fullName.isNotEmpty ? user.fullName : user.username,
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: user.isActive ? AppTheme.textDark : AppTheme.textMuted,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: roleBgColor,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: roleBorderColor, width: 0.8),
                              ),
                              child: Text(
                                isSi
                                    ? (user.isAdmin
                                        ? 'පරිපාලක'
                                        : user.isSupervisor
                                            ? 'සුපර්වයිසර්'
                                            : user.isOffice
                                                ? 'කාර්යාලය (Office)'
                                                : 'එකතුකරන්නා')
                                    : (user.isSupervisor
                                        ? 'Supervisor'
                                        : user.isOffice
                                            ? 'Office'
                                            : user.accessLevel),
                                style: GoogleFonts.inter(fontSize: 9.5, fontWeight: FontWeight.bold, color: roleTextColor),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'ID: ${user.collectorId} • @${user.username}${user.phone.isNotEmpty ? ' • 📞 ${user.phone}' : ''}',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  // Status Badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: user.isActive ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: user.isActive ? const Color(0xFF86EFAC) : const Color(0xFFCBD5E1)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: user.isActive ? const Color(0xFF16A34A) : Colors.grey,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          user.isActive ? LocalizationService.tr('active', lang: lang) : LocalizationService.tr('disabled', lang: lang),
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: user.isActive ? const Color(0xFF15803D) : AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: AppTheme.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Assigned Locations Chip with Edit Action
          InkWell(
            onTap: () => _showEditLocationsDialog(context, user, appState),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: user.hasAllLocations ? const Color(0xFFF0FDF4) : const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: user.hasAllLocations ? const Color(0xFFBBF7D0) : const Color(0xFFBFDBFE),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    user.hasAllLocations ? Icons.public : Icons.storefront_outlined,
                    size: 14,
                    color: user.hasAllLocations ? const Color(0xFF15803D) : const Color(0xFF1D4ED8),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _getUserLocationsLabel(user, appState),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: user.hasAllLocations ? const Color(0xFF15803D) : const Color(0xFF1D4ED8),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: user.hasAllLocations ? const Color(0xFFBBF7D0) : const Color(0xFFBFDBFE)),
                    ),
                    child: const Icon(Icons.edit_outlined, size: 12, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          ),
          // Hierarchy Affiliation (Supervisor for Collectors, Admin for Supervisors)
          if (user.isCollector) ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: appState.isAdmin
                  ? () => _showAssignSupervisorCollectorDialog(
                        context,
                        appState,
                        initialCollectorId: user.collectorId,
                        initialSupervisorId: user.managerId,
                      )
                  : null,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (user.managerId != null && user.managerId!.isNotEmpty)
                        ? const Color(0xFFCBD5E1)
                        : const Color(0xFFFCA5A5),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.supervisor_account,
                      size: 14,
                      color: (user.managerId != null && user.managerId!.isNotEmpty)
                          ? const Color(0xFF475569)
                          : const Color(0xFFDC2626),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        (user.managerName != null && user.managerName!.isNotEmpty)
                            ? (isSi ? 'සුපර්වයිසර්: ${user.managerName}' : 'Supervisor: ${user.managerName}')
                            : (user.managerId != null && user.managerId!.isNotEmpty)
                                ? (isSi ? 'සුපර්වයිසර් ID: ${user.managerId}' : 'Supervisor ID: ${user.managerId}')
                                : (isSi ? 'සුපර්වයිසර් කෙනෙකු පවරා නැත (Assign කරන්න)' : 'No Supervisor Assigned (Tap to Assign)'),
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: (user.managerId != null && user.managerId!.isNotEmpty)
                              ? const Color(0xFF334155)
                              : const Color(0xFFDC2626),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (appState.isAdmin) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: const Icon(Icons.edit_outlined, size: 12, color: Color(0xFF64748B)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ] else if (user.isSupervisor) ...[
            const SizedBox(height: 6),
            Builder(
              builder: (context) {
                final assignedCount = appState.allUsers.where((u) => u.managerId == user.collectorId).length;
                return InkWell(
                  onTap: appState.isAdmin
                      ? () => _showAssignSupervisorCollectorDialog(
                            context,
                            appState,
                            initialSupervisorId: user.collectorId,
                          )
                      : null,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFBFDBFE), width: 0.8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.manage_accounts_rounded, size: 14, color: Color(0xFF2563EB)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            isSi
                                ? 'පරිපාලක අධීක්ෂණය යටතේ • පවරා ඇති එකතුකරන්නන්: $assignedCount ක් ඇත'
                                : 'Supervised Under Admin • $assignedCount Assigned Collectors',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF1D4ED8),
                            ),
                          ),
                        ),
                        if (appState.isAdmin) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFBFDBFE)),
                            ),
                            child: const Icon(Icons.add_link_rounded, size: 12, color: Color(0xFF2563EB)),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
                  if (appState.isAdmin) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _showChangePasswordDialog(context, user, appState),
                          icon: const Icon(Icons.lock_reset_rounded, size: 15),
                          label: Text(
                            isSi ? 'මුරපදය වෙනස් කරන්න' : 'Change Password',
                            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF4F46E5),
                            side: const BorderSide(color: Color(0xFFC7D2FE)),
                            backgroundColor: const Color(0xFFEEF2FF),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _confirmToggleUser(context, user, appState),
                          icon: Icon(
                            user.isActive ? Icons.block_rounded : Icons.check_circle_outline_rounded,
                            size: 15,
                          ),
                          label: Text(
                            user.isActive
                                ? (isSi ? 'අක්‍රිය කරන්න' : 'Deactivate')
                                : (isSi ? 'සක්‍රිය කරන්න' : 'Activate'),
                            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: user.isActive ? const Color(0xFFB45309) : const Color(0xFF15803D),
                            side: BorderSide(
                              color: user.isActive ? const Color(0xFFFDE68A) : const Color(0xFFBBF7D0),
                            ),
                            backgroundColor: user.isActive ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDF4),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _confirmDeleteUser(context, user, appState),
                          icon: const Icon(Icons.delete_outline_rounded, size: 15),
                          label: Text(
                            isSi ? 'මකන්න' : 'Delete',
                            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFDC2626),
                            side: const BorderSide(color: Color(0xFFFECACA)),
                            backgroundColor: const Color(0xFFFEF2F2),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _getUserLocationsLabel(AppUser user, AppState appState) {
    final lang = appState.currentLanguage;
    final isSi = lang == 'si';
    if (user.hasAllLocations) {
      return isSi
          ? 'සියලුම ස්ථාන (${appState.customers.length} ෆාමසි)'
          : 'All Locations (${appState.customers.length} Pharmacies)';
    }
    final codes = user.locationList;
    if (codes.isEmpty) {
      return isSi ? 'ස්ථාන පවරා නැත' : 'No Locations Assigned';
    }

    final names = <String>[];
    for (final c in codes) {
      final cust = appState.customers.firstWhere(
        (item) => item.code.trim() == c.trim() || item.name.toLowerCase().contains(c.toLowerCase()),
        orElse: () => Customer(code: c, name: c),
      );
      final displayName = cust.name.contains('-') ? cust.name.split('-')[0].trim() : cust.name;
      names.add(displayName);
    }

    if (names.length <= 2) {
      return isSi ? '${codes.length}ක් පවරා ඇත: ${names.join(', ')}' : '${codes.length} Assigned: ${names.join(', ')}';
    } else {
      return isSi
          ? '${codes.length}ක් පවරා ඇත: ${names.take(2).join(', ')} +${codes.length - 2}'
          : '${codes.length} Assigned: ${names.take(2).join(', ')} +${codes.length - 2} more';
    }
  }

  void _showCreateUserDialog(BuildContext context, AppState appState) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CreateUserDialog(appState: appState),
    );
  }

  void _showEditLocationsDialog(BuildContext context, AppUser user, AppState appState) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _EditUserLocationsDialog(user: user, appState: appState),
    );
  }

  void _showAssignSupervisorCollectorDialog(
    BuildContext context,
    AppState appState, {
    String? initialSupervisorId,
    String? initialCollectorId,
  }) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => _AssignSupervisorCollectorDialog(
        appState: appState,
        initialSupervisorId: initialSupervisorId,
        initialCollectorId: initialCollectorId,
      ),
    );
  }

  void _confirmToggleUser(BuildContext context, AppUser user, AppState appState) {
    final lang = appState.currentLanguage;
    final isSi = lang == 'si';

    // 1. Strict Security Enforced: Only Admin accounts can delete or deactivate users
    if (!appState.isAdmin) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.gpp_bad_rounded, color: Color(0xFFDC2626), size: 24),
              const SizedBox(width: 8),
              Text(
                isSi ? 'පරිපාලක අවසර අවශ්‍යයි' : 'Admin Authorization Required',
                style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
              ),
            ],
          ),
          content: Text(
            isSi
                ? 'කිසිදු පරිශීලක ගිණුමක් මකා දැමීමට හෝ අක්‍රිය කිරීමට වෙනත් ගිණුම් වලට අවසර නැත. මෙය කළ හැක්කේ පද්ධති පරිපාලක (Admin) ගිණුම් වලින් OTP සත්‍යාපනය මඟින් පමණි.'
                : 'Unauthorized: No users or data can be deleted or deactivated without an Admin account. Modifying user access requires Admin OTP verification.',
            style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textMuted, height: 1.4),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: Text(isSi ? 'තේරුණා' : 'Understood'),
            ),
          ],
        ),
      );
      return;
    }

    // 2. Admin account authorized -> direct confirmation dialog (NO OTP)
    final isDeactivating = user.isActive;
    showDialog(
      context: context,
      builder: (ctx) {
        bool isSubmitting = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(
                  isDeactivating ? Icons.block_rounded : Icons.check_circle_outline_rounded,
                  color: isDeactivating ? const Color(0xFFD97706) : const Color(0xFF16A34A),
                  size: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isDeactivating
                        ? (isSi ? 'පරිශීලකයා අක්‍රිය කරන්නද?' : 'Deactivate User?')
                        : (isSi ? 'පරිශීලකයා සක්‍රිය කරන්නද?' : 'Activate User?'),
                    style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  ),
                ),
              ],
            ),
            content: Text(
              isDeactivating
                  ? (isSi
                      ? '${user.fullName} (@${user.username}) ගිණුම අක්‍රිය කිරීමට ඔබට විශ්වාසද?'
                      : 'Are you sure you want to deactivate ${user.fullName} (@${user.username})? They will not be able to sign in until reactivated.')
                  : (isSi
                      ? '${user.fullName} (@${user.username}) ගිණුම නැවත සක්‍රිය කිරීමට ඔබට විශ්වාසද?'
                      : 'Are you sure you want to activate ${user.fullName} (@${user.username})?'),
              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textMuted, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isDeactivating ? const Color(0xFFD97706) : const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        setDialogState(() => isSubmitting = true);
                        try {
                          await appState.toggleUserStatus(user.collectorId);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  isDeactivating
                                      ? (isSi ? 'පරිශීලකයා අක්‍රිය කරන ලදී' : 'User deactivated successfully')
                                      : (isSi ? 'පරිශීලකයා සක්‍රිය කරන ලදී' : 'User activated successfully'),
                                ),
                                backgroundColor: isDeactivating ? const Color(0xFFD97706) : const Color(0xFF16A34A),
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(e.toString().replaceAll('Exception: ', '')),
                                backgroundColor: const Color(0xFFDC2626),
                              ),
                            );
                          }
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(isDeactivating ? (isSi ? 'අක්‍රිය කරන්න' : 'Deactivate') : (isSi ? 'සක්‍රිය කරන්න' : 'Activate')),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmDeleteUser(BuildContext context, AppUser user, AppState appState) {
    final isSi = appState.currentLanguage == 'si';
    if (!appState.isAdmin) return;

    showDialog(
      context: context,
      builder: (ctx) {
        bool isSubmitting = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.delete_forever_rounded, color: Color(0xFFDC2626), size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isSi ? 'පරිශීලකයා මකා දමන්නද?' : 'Delete User Permanently?',
                    style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  ),
                ),
              ],
            ),
            content: Text(
              isSi
                  ? '${user.fullName} (@${user.username}) ගිණුම ස්ථිරවම මකා දැමීමට ඔබට විශ්වාසද? මෙය ආපසු හැරවිය නොහැක.'
                  : 'Are you sure you want to permanently delete ${user.fullName} (@${user.username})? This action cannot be undone.',
              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textMuted, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        setDialogState(() => isSubmitting = true);
                        try {
                          await appState.deleteUser(user.collectorId);
                          if (mounted && _expandedUserId == user.collectorId) {
                            setState(() => _expandedUserId = null);
                          }
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(isSi ? 'පරිශීලකයා මකා දමන ලදී' : 'User deleted permanently'),
                                backgroundColor: const Color(0xFFDC2626),
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(e.toString().replaceAll('Exception: ', '')),
                                backgroundColor: const Color(0xFFDC2626),
                              ),
                            );
                          }
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(isSi ? 'මකන්න' : 'Delete'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showChangePasswordDialog(BuildContext context, AppUser user, AppState appState) {
    final isSi = appState.currentLanguage == 'si';
    if (!appState.isAdmin) return;

    final newPasswordCtrl = TextEditingController();
    final confirmPasswordCtrl = TextEditingController();
    bool obscureNew = true;
    bool obscureConfirm = true;
    bool isSubmitting = false;
    String? errorMsg;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.lock_reset_rounded, color: Color(0xFF4F46E5), size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSi ? 'මුරපදය වෙනස් කරන්න' : 'Change Password',
                      style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                    ),
                    Text(
                      '${user.fullName} (@${user.username})',
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (errorMsg != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Text(
                    errorMsg!,
                    style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFFDC2626)),
                  ),
                ),
              ],
              TextField(
                controller: newPasswordCtrl,
                obscureText: obscureNew,
                decoration: InputDecoration(
                  labelText: isSi ? 'නව මුරපදය' : 'New Password',
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  suffixIcon: IconButton(
                    icon: Icon(obscureNew ? Icons.visibility_off : Icons.visibility, size: 18),
                    onPressed: () => setDialogState(() => obscureNew = !obscureNew),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmPasswordCtrl,
                obscureText: obscureConfirm,
                decoration: InputDecoration(
                  labelText: isSi ? 'නව මුරපදය තහවුරු කරන්න' : 'Confirm New Password',
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  suffixIcon: IconButton(
                    icon: Icon(obscureConfirm ? Icons.visibility_off : Icons.visibility, size: 18),
                    onPressed: () => setDialogState(() => obscureConfirm = !obscureConfirm),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
              child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final pw = newPasswordCtrl.text.trim();
                      final confirm = confirmPasswordCtrl.text.trim();
                      if (pw.length < 4) {
                        setDialogState(() => errorMsg = isSi
                            ? 'මුරපදය අවම වශයෙන් අක්ෂර 4 ක් විය යුතුය.'
                            : 'Password must be at least 4 characters.');
                        return;
                      }
                      if (pw != confirm) {
                        setDialogState(() => errorMsg = isSi
                            ? 'මුරපද දෙක නොගැලපේ.'
                            : 'Passwords do not match.');
                        return;
                      }
                      setDialogState(() {
                        isSubmitting = true;
                        errorMsg = null;
                      });
                      try {
                        await appState.updateUserPassword(user.collectorId, pw);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(isSi ? 'මුරපදය සාර්ථකව වෙනස් කරන ලදී' : 'Password updated successfully'),
                              backgroundColor: const Color(0xFF16A34A),
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          isSubmitting = false;
                          errorMsg = e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(isSi ? 'සුරකින්න' : 'Save Password'),
            ),
          ],
        ),
      ),
    );
  }
}

// Dialog for Admins to assign or change a Collector's Supervising Account
class _AssignSupervisorCollectorDialog extends StatefulWidget {
  final AppState appState;
  final String? initialSupervisorId;
  final String? initialCollectorId;

  const _AssignSupervisorCollectorDialog({
    required this.appState,
    this.initialSupervisorId,
    this.initialCollectorId,
  });

  @override
  State<_AssignSupervisorCollectorDialog> createState() => _AssignSupervisorCollectorDialogState();
}

class _AssignSupervisorCollectorDialogState extends State<_AssignSupervisorCollectorDialog> {
  String? _selectedSupervisorId;
  String? _selectedCollectorId;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final supervisors = widget.appState.allUsers
        .where((u) => u.isActive && u.isSupervisor && u.collectorId.trim().isNotEmpty)
        .toList();
    if (widget.initialSupervisorId != null &&
        supervisors.any((s) => s.collectorId == widget.initialSupervisorId)) {
      _selectedSupervisorId = widget.initialSupervisorId;
    } else if (supervisors.isNotEmpty) {
      _selectedSupervisorId = supervisors.first.collectorId;
    }

    final collectors = widget.appState.allUsers
        .where((u) => u.isActive && u.isCollector && u.collectorId.trim().isNotEmpty)
        .toList();
    if (widget.initialCollectorId != null &&
        collectors.any((c) => c.collectorId == widget.initialCollectorId)) {
      _selectedCollectorId = widget.initialCollectorId;
    }
  }

  Future<void> _assignCollector(String supervisorId, String collectorId) async {
    final isSi = widget.appState.currentLanguage == 'si';
    if (supervisorId.trim().isEmpty) {
      setState(() => _errorMessage = isSi ? 'කරුණාකර සුපර්වයිසර් කෙනෙකු තෝරන්න.' : 'Please select a supervisor.');
      return;
    }
    if (collectorId.trim().isEmpty) {
      setState(() => _errorMessage = isSi ? 'කරුණාකර එකතුකරන්නෙකු තෝරන්න.' : 'Please select a collector.');
      return;
    }

    // Check single-supervisor policy
    final collectorMatches = widget.appState.allUsers.where((u) => u.collectorId == collectorId);
    if (collectorMatches.isEmpty) return;
    final collector = collectorMatches.first;

    if (collector.managerId != null &&
        collector.managerId!.isNotEmpty &&
        collector.managerId != supervisorId) {
      final oldSupName = collector.managerName ?? collector.managerId;
      setState(() => _errorMessage = isSi
          ? 'මෙම එකතුකරන්නා (${collector.fullName}) දැනටමත් "$oldSupName" වෙත පවරා ඇත. එක් සුපර්වයිසර් කෙනෙකුට පවරා ඇති එකතුකරන්නෙකු තවත් සුපර්වයිසර් කෙනෙකුට පැවරිය නොහැක.'
          : 'This collector (${collector.fullName}) is already assigned to "$oldSupName". A collector assigned to one supervisor cannot be assigned to another supervisor.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.appState.updateUserAssignedManager(collectorId, supervisorId);
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _selectedCollectorId = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi ? 'එකතුකරන්නා සුපර්වයිසර් වෙත සාර්ථකව පවරන ලදී!' : 'Collector assigned to supervisor successfully!',
            ),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _unassignCollector(String colId) async {
    final isSi = widget.appState.currentLanguage == 'si';
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.appState.updateUserAssignedManager(colId, null);
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          if (_selectedCollectorId == colId) _selectedCollectorId = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isSi ? 'එකතුකරන්නාගේ පැවරීම ඉවත් කරන ලදී.' : 'Collector unassigned.'),
            backgroundColor: const Color(0xFF475569),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.appState.currentLanguage;
    final isSi = lang == 'si';

    // 1. Available Supervisors: ONLY accounts where isSupervisor is true (NEVER Admin!)
    final supervisors = widget.appState.allUsers
        .where((u) => u.isActive && u.isSupervisor && u.collectorId.trim().isNotEmpty)
        .toList();

    // 2. Available Collectors
    final collectors = widget.appState.allUsers
        .where((u) => u.isActive && u.isCollector && u.collectorId.trim().isNotEmpty)
        .toList();

    // Safe validated IDs
    final validSupervisorId = supervisors.any((s) => s.collectorId == _selectedSupervisorId)
        ? _selectedSupervisorId
        : (supervisors.isNotEmpty ? supervisors.first.collectorId : null);

    final validCollectorId = collectors.any((c) => c.collectorId == _selectedCollectorId)
        ? _selectedCollectorId
        : null;

    // Collectors currently assigned to the selected supervisor
    final assignedUnderThisSupervisor = validSupervisorId != null
        ? collectors.where((c) => c.managerId == validSupervisorId).toList()
        : <AppUser>[];

    // Check if the currently selected collector is assigned to another supervisor
    AppUser? selectedCollectorUser;
    if (validCollectorId != null) {
      final matches = collectors.where((c) => c.collectorId == validCollectorId);
      if (matches.isNotEmpty) {
        selectedCollectorUser = matches.first;
      }
    }

    final isAssignedToOther = selectedCollectorUser != null &&
        selectedCollectorUser.managerId != null &&
        selectedCollectorUser.managerId!.isNotEmpty &&
        selectedCollectorUser.managerId != validSupervisorId;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.supervisor_account_rounded, color: Color(0xFF2563EB), size: 22),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isSi ? 'සුපර්වයිසර් සහ එකතුකරන්නන් පැවරීම' : 'Assign Supervisors & Collectors',
                                style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                isSi ? 'පරිපාලක (Admin) කළමනාකරණ මෙවලම' : 'Admin Supervisory Assignment Tool',
                                style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20, color: Color(0xFF94A3B8)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),

              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Rule banner
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFBBF7D0)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.verified_user_outlined, size: 16, color: Color(0xFF16A34A)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isSi
                                    ? 'නීතිය: එක් සුපර්වයිසර් කෙනෙකුට පවරා ඇති එකතුකරන්නෙකු (Collector) තවත් සුපර්වයිසර් කෙනෙකුට පැවරිය නොහැක.'
                                    : 'Policy: A collector assigned to one supervisor cannot be assigned to another supervisor.',
                                style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF15803D), height: 1.3),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, color: Color(0xFFDC2626), size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF991B1B)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // 1. DROPDOWN 1: SUPERVISOR ACCOUNTS
                      Text(
                        isSi ? '1. සුපර්වයිසර් ගිණුම (Supervisor Account) *' : '1. Supervisor Account *',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                      ),
                      const SizedBox(height: 6),
                      if (supervisors.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Text(
                            isSi
                                ? 'පද්ධතියේ සුපර්වයිසර් (Supervisor) ගිණුම් නැත. කරුණාකර පළමුව Supervisor ගිණුමක් සාදන්න.'
                                : 'No Supervisor accounts registered in system. Please add a Supervisor account first.',
                            style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFFDC2626)),
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          value: validSupervisorId,
                          isExpanded: true,
                          decoration: InputDecoration(
                            isDense: true,
                            prefixIcon: const Icon(Icons.manage_accounts_rounded, size: 18, color: Color(0xFF2563EB)),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          items: supervisors.map((s) {
                            final name = s.fullName.isNotEmpty ? s.fullName : s.username;
                            return DropdownMenuItem(
                              value: s.collectorId,
                              child: Text(
                                '$name (${s.username})',
                                style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            setState(() {
                              _selectedSupervisorId = val;
                              _errorMessage = null;
                            });
                          },
                        ),
                      const SizedBox(height: 14),

                      // 2. DROPDOWN 2: COLLECTORS USER ACCOUNTS
                      Text(
                        isSi ? '2. එකතුකරන්නාගේ ගිණුම (Collector Account) *' : '2. Collector User Account *',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                      ),
                      const SizedBox(height: 6),
                      if (collectors.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Text(
                            isSi ? 'එකතුකරන්නන්ගේ ගිණුම් හමු නොවීය.' : 'No Collector accounts found.',
                            style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.textMuted),
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          value: validCollectorId,
                          isExpanded: true,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: isSi ? 'පැවරීම සඳහා එකතුකරන්නෙකු තෝරන්න...' : 'Select a Collector to assign...',
                            prefixIcon: const Icon(Icons.person_pin, size: 18, color: Color(0xFF047857)),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          items: collectors.map((c) {
                            final isUnassigned = c.managerId == null || c.managerId!.isEmpty;
                            final isAssignedToThis = c.managerId == validSupervisorId;

                            String statusLabel;
                            Color statusColor;
                            if (isUnassigned) {
                              statusLabel = isSi ? 'පවරා නැත (Ready)' : 'Unassigned (Ready)';
                              statusColor = const Color(0xFF16A34A);
                            } else if (isAssignedToThis) {
                              statusLabel = isSi ? 'මෙම අයට පවරා ඇත' : 'Assigned here';
                              statusColor = const Color(0xFF2563EB);
                            } else {
                              statusLabel = isSi ? 'වෙනත් අයට: ${c.managerName ?? c.managerId}' : 'Locked: ${c.managerName ?? c.managerId}';
                              statusColor = const Color(0xFFDC2626);
                            }

                            final displayName = c.fullName.isNotEmpty ? c.fullName : (c.username.isNotEmpty ? c.username : c.collectorId);

                            return DropdownMenuItem<String>(
                              value: c.collectorId,
                              child: Text.rich(
                                TextSpan(
                                  text: '$displayName (${c.collectorId})  ',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.textDark,
                                  ),
                                  children: [
                                    TextSpan(
                                      text: '• $statusLabel',
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: statusColor,
                                      ),
                                    ),
                                  ],
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            setState(() {
                              _selectedCollectorId = val;
                              _errorMessage = null;
                            });
                          },
                        ),

                      if (isAssignedToOther) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.lock, size: 14, color: Color(0xFFD97706)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      isSi
                                          ? 'අවවාදයයි: මෙම එකතුකරන්නා දැනටමත් "${selectedCollectorUser!.managerName ?? selectedCollectorUser.managerId}" වෙත පවරා ඇත.'
                                          : 'Locked: This collector is already assigned to "${selectedCollectorUser!.managerName ?? selectedCollectorUser.managerId}".',
                                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: const Color(0xFFB45309)),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isSi
                                    ? 'නීතිය අනුව එකතුකරන්නෙකු තවත් සුපර්වයිසර් කෙනෙකුට පැවරිය නොහැක. මොහු වෙනස් කිරීමට අවශ්‍ය නම් පහත බොත්තම ඔබා පෙර සුපර්වයිසර් වෙතින් ඉවත් කරන්න.'
                                    : 'A collector cannot be assigned to another supervisor. To reassign, unassign from previous supervisor first.',
                                style: GoogleFonts.inter(fontSize: 10.5, color: const Color(0xFF92400E)),
                              ),
                              const SizedBox(height: 6),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.link_off, size: 14, color: Color(0xFFDC2626)),
                                label: Text(
                                  isSi ? 'පෙර සුපර්වයිසර් වෙතින් ඉවත් කරන්න (Unassign)' : 'Unassign from current supervisor',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFFDC2626), fontWeight: FontWeight.bold),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                ),
                                onPressed: () => _unassignCollector(selectedCollectorUser!.collectorId),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),

                      // Currently assigned collectors under this supervisor
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  isSi ? 'මෙම සුපර්වයිසර් යටතේ සිටින එකතුකරන්නන්' : 'Collectors Supervised under this Account',
                                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${assignedUnderThisSupervisor.length} assigned',
                                    style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.bold, color: const Color(0xFF2563EB)),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (assignedUnderThisSupervisor.isEmpty)
                              Text(
                                isSi ? 'තවමත් කිසිදු එකතුකරන්නෙකු පවරා නැත.' : 'No collectors assigned yet.',
                                style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                              )
                            else
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: assignedUnderThisSupervisor.map((c) {
                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFCBD5E1)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.person, size: 14, color: Color(0xFF047857)),
                                        const SizedBox(width: 4),
                                        Text(
                                          '${c.fullName.isNotEmpty ? c.fullName : c.username} (${c.collectorId})',
                                          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(width: 4),
                                        InkWell(
                                          onTap: () => _unassignCollector(c.collectorId),
                                          child: const Icon(Icons.cancel, size: 14, color: Color(0xFF94A3B8)),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Action buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: Text(LocalizationService.tr('cancel', lang: lang)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                    ),
                    onPressed: (_isSubmitting || isAssignedToOther || validCollectorId == null || validSupervisorId == null)
                        ? null
                        : () => _assignCollector(validSupervisorId, validCollectorId),
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : Text(
                            isSi ? 'සුපර්වයිසර්ට පවරන්න' : 'Assign to Supervisor',
                            style: const TextStyle(fontWeight: FontWeight.bold),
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
}

// Dialog requiring Admin Security OTP for user deletion or deactivation
class _AdminOtpVerificationDialog extends StatefulWidget {
  final AppUser user;
  final AppState appState;

  const _AdminOtpVerificationDialog({required this.user, required this.appState});

  @override
  State<_AdminOtpVerificationDialog> createState() => _AdminOtpVerificationDialogState();
}

class _AdminOtpVerificationDialogState extends State<_AdminOtpVerificationDialog> {
  final _otpController = TextEditingController();
  bool _isRequestingOtp = true;
  bool _isSubmitting = false;
  bool _otpDispatched = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _requestOtp();
  }

  @override
  void dispose() {
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _requestOtp() async {
    setState(() {
      _isRequestingOtp = true;
      _errorMessage = null;
    });
    try {
      final ok = await widget.appState.requestAdminDeleteOtp();
      setState(() {
        _isRequestingOtp = false;
        _otpDispatched = ok;
      });
    } catch (e) {
      setState(() {
        _isRequestingOtp = false;
        _errorMessage = 'Failed to generate security OTP.';
      });
    }
  }

  Future<void> _verifyAndExecute() async {
    final enteredOtp = _otpController.text.trim();
    final isSi = widget.appState.currentLanguage == 'si';

    if (enteredOtp.isEmpty) {
      setState(() => _errorMessage = isSi ? 'කරුණාකර ඉලක්කම් 6ක OTP අංකය ඇතුළත් කරන්න.' : 'Please enter the 6-digit OTP.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.appState.toggleUserStatus(widget.user.collectorId);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? 'පරිශීලක තත්ත්වය සාර්ථකව වෙනස් කරන ලදී!'
                  : 'User status successfully updated!',
            ),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.appState.currentLanguage;
    final isSi = lang == 'si';
    final isDeactivating = widget.user.isActive;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDeactivating ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isDeactivating ? Icons.delete_forever_rounded : Icons.verified_user_rounded,
                      color: isDeactivating ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isDeactivating
                              ? (isSi ? 'පරිශීලක ගිණුම අක්‍රිය කිරීම' : 'Deactivate / Delete User')
                              : (isSi ? 'පරිශීලක ගිණුම සක්‍රිය කිරීම' : 'Activate User Account'),
                          style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        ),
                        Text(
                          '${widget.user.fullName} (${widget.user.username})',
                          style: GoogleFonts.inter(fontSize: 11.5, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),

              // Security notice
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.shield_outlined, color: Color(0xFFD97706), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isSi
                            ? 'ආරක්ෂිත පියවර: පරිශීලක ගිණුම් මකා දැමීම හෝ අක්‍රිය කිරීම පරිපාලක (Admin) OTP මඟින් තහවුරු කළ යුතුය.'
                            : 'Security Policy: Modifying or deactivating user accounts requires mandatory Admin OTP verification.',
                        style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF92400E), height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // OTP Dispatched notice (OTP code is NEVER shown inside the app)
              if (_isRequestingOtp)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF4F46E5)),
                    ),
                  ),
                )
              else if (_otpDispatched)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFC7D2FE)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.send_rounded, size: 16, color: Color(0xFF4338CA)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isSi
                              ? 'පරිපාලක ආරක්ෂක OTP අංකය Management / Server වෙත යොමු කරන ලදී. කරුණාකර ලැබෙන අංක 6 ඇතුළත් කරන්න.'
                              : 'Admin Security OTP has been dispatched to Management. Please obtain and enter the 6-digit code below.',
                          style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: const Color(0xFF3730A3)),
                        ),
                      ),
                    ],
                  ),
                ),

              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF991B1B)),
                  ),
                ),
              ],
              const SizedBox(height: 14),

              Text(
                isSi ? 'ඉලක්කම් 6ක OTP අංකය ඇතුළත් කරන්න *' : 'Enter 6-Digit OTP *',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _otpController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textAlign: TextAlign.center,
                style: GoogleFonts.robotoMono(fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 4),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: '••••••',
                  hintStyle: GoogleFonts.robotoMono(fontSize: 18, letterSpacing: 4, color: AppTheme.textMuted),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 18),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: Text(LocalizationService.tr('cancel', lang: lang)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isDeactivating ? AppTheme.dangerRed : AppTheme.successGreen,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                    onPressed: _isSubmitting ? null : _verifyAndExecute,
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : Text(
                            isDeactivating
                                ? (isSi ? 'තහවුරු කර අක්‍රිය කරන්න' : 'Verify & Deactivate')
                                : (isSi ? 'තහවුරු කර සක්‍රිය කරන්න' : 'Verify & Activate'),
                            style: const TextStyle(fontWeight: FontWeight.bold),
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
}

// Dialog to create a new user with access level and assigned customer locations
class _CreateUserDialog extends StatefulWidget {
  final AppState appState;

  const _CreateUserDialog({required this.appState});

  @override
  State<_CreateUserDialog> createState() => _CreateUserDialogState();
}

class _CreateUserDialogState extends State<_CreateUserDialog> {
  final _fullNameController = TextEditingController();
  final _collectorIdController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _phoneController = TextEditingController();
  final _searchLocationController = TextEditingController();

  String _accessLevel = 'Collector';
  String? _selectedManagerId;
  bool _allLocationsChecked = true;
  final Set<String> _selectedCustomerCodes = {};
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  String? _errorMessage;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _allLocationsChecked = true;
    _selectedCustomerCodes.addAll(widget.appState.customers.map((c) => c.code.trim()));
    final availableSupervisors = widget.appState.allUsers
        .where((u) => u.isActive && u.isSupervisor)
        .toList();
    if (availableSupervisors.isNotEmpty) {
      _selectedManagerId = availableSupervisors.first.collectorId;
    }
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _collectorIdController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _phoneController.dispose();
    _searchLocationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final fullName = _fullNameController.text.trim();
    final collectorId = _collectorIdController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();

    final isSi = widget.appState.currentLanguage == 'si';

    if (fullName.isEmpty) {
      setState(() => _errorMessage = isSi ? 'කරුණාකර සම්පූර්ණ නම ඇතුළත් කරන්න.' : 'Please enter user full name.');
      return;
    }
    if (collectorId.isNotEmpty && collectorId.length > 20) {
      setState(() => _errorMessage = isSi
          ? 'පරිශීලක ID / කේතය උපරිම අක්ෂර 20ක් විය යුතුය.'
          : 'User ID / Code cannot exceed 20 characters.');
      return;
    }
    if (username.isEmpty) {
      setState(() => _errorMessage = isSi ? 'කරුණාකර පරිශීලක නාමය ඇතුළත් කරන්න.' : 'Please enter username.');
      return;
    }
    if (password.length < 4) {
      setState(() => _errorMessage = isSi ? 'මුරපදය අවම වශයෙන් අක්ෂර 4ක් විය යුතුය.' : 'Password must be at least 4 characters.');
      return;
    }

    if (_accessLevel == 'Collector' && (_selectedManagerId == null || _selectedManagerId!.isEmpty)) {
      setState(() => _errorMessage = isSi
          ? 'කරුණාකර මෙම එකතුකරන්නාට අදාළ සුපර්වයිසර් තෝරන්න.'
          : 'Please select an assigned Supervisor for this Collector.');
      return;
    }

    String assignedLocationsString;
    if (_allLocationsChecked || _selectedCustomerCodes.length == widget.appState.customers.length) {
      assignedLocationsString = 'ALL';
    } else {
      if (_selectedCustomerCodes.isEmpty) {
        setState(() => _errorMessage = isSi ? 'කරුණාකර අවම වශයෙන් එක් ස්ථානයක් හෝ තෝරන්න.' : 'Please select at least one customer location.');
        return;
      }
      assignedLocationsString = _selectedCustomerCodes.join(',');
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.appState.createNewUser(
        collectorId: collectorId,
        fullName: fullName,
        username: username,
        password: password,
        accessLevel: _accessLevel,
        managerId: _accessLevel == 'Collector' ? _selectedManagerId : null,
        phone: _phoneController.text.trim(),
        assignedLocations: assignedLocationsString,
      );

      if (mounted) {
        setState(() => _isSubmitting = false);
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isSi ? 'පරිශීලකයා සාර්ථකව ලියාපදිංචි කරන ලදී!' : 'User created successfully!'),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.appState.currentLanguage;
    final isSi = lang == 'si';
    final customers = widget.appState.customers;

    final filteredCustomers = _searchQuery.isEmpty
        ? customers
        : customers.where((c) =>
            c.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            c.code.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            c.town.toLowerCase().contains(_searchQuery.toLowerCase())).toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 700),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEF2FF),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.person_add_rounded, color: Color(0xFF4F46E5), size: 22),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        LocalizationService.tr('add_new_user', lang: lang),
                        style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20, color: Color(0xFF94A3B8)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),

              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, color: Color(0xFFDC2626), size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF991B1B)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      // Full Name
                      Text(isSi ? 'සම්පූර්ණ නම *' : 'Full Name *', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      TextField(
                        controller: _fullNameController,
                        decoration: InputDecoration(
                          hintText: isSi ? 'උදා. කමල් පෙරේරා' : 'e.g. Kamal Perera',
                          hintStyle: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                          prefixIcon: const Icon(Icons.badge_outlined, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Collector ID & Role Row
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(isSi ? 'පරිශීලක ID (Collector Code)' : 'Collector / User ID', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 4),
                                TextField(
                                  controller: _collectorIdController,
                                  decoration: InputDecoration(
                                    hintText: isSi ? 'හිස්ව තැබුවහොත් ස්වයංක්‍රීයව සෑදේ' : 'Auto if left blank',
                                    hintStyle: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(isSi ? 'භූමිකාව (Role / Access) *' : 'Access Level *', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 4),
                                DropdownButtonFormField<String>(
                                  value: _accessLevel,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  items: ['Collector', 'Supervisor', 'Admin', 'Office']
                                      .map((r) => DropdownMenuItem(
                                            value: r,
                                            child: Text(
                                              isSi
                                                  ? (r == 'Admin'
                                                      ? 'පරිපාලක (Admin)'
                                                      : r == 'Supervisor'
                                                          ? 'සුපර්වයිසර් (Supervisor)'
                                                          : r == 'Office'
                                                              ? 'කාර්යාලය (Office)'
                                                              : 'එකතුකරන්නා (Collector)')
                                                  : r,
                                              style: GoogleFonts.inter(fontSize: 12.5),
                                            ),
                                          ))
                                      .toList(),
                                  onChanged: (val) {
                                    if (val != null) setState(() => _accessLevel = val);
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (_accessLevel == 'Collector') ...[
                        const SizedBox(height: 12),
                        Text(
                          isSi ? 'පවරන ලද සුපර්වයිසර් (Assigned Supervisor) *' : 'Assigned Supervisor *',
                          style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Builder(
                          builder: (context) {
                            final availableSupervisors = widget.appState.allUsers
                                .where((u) => u.isActive && u.isSupervisor)
                                .toList();

                            if (availableSupervisors.isEmpty) {
                              return Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFFFCA5A5)),
                                ),
                                child: Text(
                                  isSi
                                      ? 'සුපර්වයිසර් (Supervisor) ගිණුම් පද්ධතියේ නැත. කරුණාකර පළමුව Supervisor ගිණුමක් සාදන්න.'
                                      : 'No Supervisor accounts registered. Please add a Supervisor account first.',
                                  style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFFDC2626)),
                                ),
                              );
                            }

                            return DropdownButtonFormField<String>(
                              value: availableSupervisors.any((s) => s.collectorId == _selectedManagerId)
                                  ? _selectedManagerId
                                  : availableSupervisors.first.collectorId,
                              decoration: InputDecoration(
                                isDense: true,
                                prefixIcon: const Icon(Icons.supervisor_account, size: 18, color: Color(0xFF2563EB)),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              items: availableSupervisors
                                  .map((m) => DropdownMenuItem(
                                        value: m.collectorId,
                                        child: Text(
                                          '${m.fullName} (${m.username})',
                                          style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (val) => setState(() => _selectedManagerId = val),
                            );
                          },
                        ),
                      ],
                      const SizedBox(height: 12),

                      // Username & Password Row
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(isSi ? 'පරිශීලක නාමය (Username) *' : 'Username *', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 4),
                                TextField(
                                  controller: _usernameController,
                                  decoration: InputDecoration(
                                    hintText: 'e.g. kamalp',
                                    hintStyle: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                                    prefixIcon: const Icon(Icons.person_outline, size: 18),
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(isSi ? 'මුරපදය (Password) *' : 'Password *', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 4),
                                TextField(
                                  controller: _passwordController,
                                  obscureText: _obscurePassword,
                                  decoration: InputDecoration(
                                    hintText: '••••••••',
                                    isDense: true,
                                    prefixIcon: const Icon(Icons.lock_outline, size: 18),
                                    suffixIcon: IconButton(
                                      icon: Icon(_obscurePassword ? Icons.visibility_off : Icons.visibility, size: 18),
                                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                                    ),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Phone Number
                      Text(isSi ? 'දුරකථන අංකය' : 'Phone Number (Optional)', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      TextField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        decoration: InputDecoration(
                          hintText: '077 123 4567',
                          hintStyle: GoogleFonts.inter(fontSize: 12, color: AppTheme.textMuted),
                          prefixIcon: const Icon(Icons.phone_outlined, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Assigned Customer Locations Section
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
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
                                    const Icon(Icons.storefront_rounded, size: 18, color: Color(0xFF4F46E5)),
                                    const SizedBox(width: 6),
                                    Text(
                                      isSi ? 'පවරන ලද ෆාමසි / ස්ථාන' : 'Assigned Locations',
                                      style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                    ),
                                  ],
                                ),
                                Switch(
                                  value: _allLocationsChecked,
                                  activeColor: const Color(0xFF4F46E5),
                                  onChanged: (val) {
                                    setState(() {
                                      _allLocationsChecked = val;
                                      if (val) {
                                        _selectedCustomerCodes.addAll(customers.map((c) => c.code.trim()));
                                      } else {
                                        _selectedCustomerCodes.clear();
                                      }
                                    });
                                  },
                                ),
                              ],
                            ),
                            Text(
                              _allLocationsChecked
                                  ? (isSi ? 'සියලුම ෆාමසි වෙත පිවිසීමට අවසර ඇත (${customers.length})' : 'All ${customers.length} customer locations assigned')
                                  : (isSi ? 'තෝරාගත් ෆාමසි ${_selectedCustomerCodes.length} ක් පමණි' : '${_selectedCustomerCodes.length} locations selected'),
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: _allLocationsChecked ? const Color(0xFF16A34A) : const Color(0xFF4F46E5),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (!_allLocationsChecked) ...[
                              const SizedBox(height: 10),
                              TextField(
                                controller: _searchLocationController,
                                onChanged: (val) => setState(() => _searchQuery = val),
                                decoration: InputDecoration(
                                  hintText: isSi ? 'ෆාමසි නම හෝ නගරය මඟින් සොයන්න...' : 'Filter pharmacies by name / town...',
                                  hintStyle: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                                  prefixIcon: const Icon(Icons.search, size: 16),
                                  isDense: true,
                                  filled: true,
                                  fillColor: Colors.white,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                height: 160,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: ListView.builder(
                                  itemCount: filteredCustomers.length,
                                  itemBuilder: (context, i) {
                                    final cust = filteredCustomers[i];
                                    final isSelected = _selectedCustomerCodes.contains(cust.code.trim());
                                    return CheckboxListTile(
                                      value: isSelected,
                                      dense: true,
                                      visualDensity: VisualDensity.compact,
                                      title: Text(cust.name, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                                      subtitle: Text('${cust.code} • ${cust.town}', style: GoogleFonts.inter(fontSize: 10, color: AppTheme.textMuted)),
                                      activeColor: const Color(0xFF4F46E5),
                                      onChanged: (checked) {
                                        setState(() {
                                          if (checked == true) {
                                            _selectedCustomerCodes.add(cust.code.trim());
                                          } else {
                                            _selectedCustomerCodes.remove(cust.code.trim());
                                          }
                                        });
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Actions
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: Text(LocalizationService.tr('cancel', lang: lang)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4F46E5),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _isSubmitting ? null : _submit,
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : Text(LocalizationService.tr('save_changes', lang: lang), style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Dialog to edit existing user's assigned customer locations
class _EditUserLocationsDialog extends StatefulWidget {
  final AppUser user;
  final AppState appState;

  const _EditUserLocationsDialog({required this.user, required this.appState});

  @override
  State<_EditUserLocationsDialog> createState() => _EditUserLocationsDialogState();
}

class _EditUserLocationsDialogState extends State<_EditUserLocationsDialog> {
  final _searchLocationController = TextEditingController();
  late bool _allLocationsChecked;
  final Set<String> _selectedCustomerCodes = {};
  bool _isSubmitting = false;
  String? _errorMessage;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _allLocationsChecked = widget.user.hasAllLocations;
    if (_allLocationsChecked) {
      _selectedCustomerCodes.addAll(widget.appState.customers.map((c) => c.code.trim()));
    } else {
      _selectedCustomerCodes.addAll(widget.user.locationList.map((e) => e.trim()));
    }
  }

  @override
  void dispose() {
    _searchLocationController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final isSi = widget.appState.currentLanguage == 'si';

    String assignedLocationsString;
    if (_allLocationsChecked || _selectedCustomerCodes.length == widget.appState.customers.length) {
      assignedLocationsString = 'ALL';
    } else {
      if (_selectedCustomerCodes.isEmpty) {
        setState(() => _errorMessage = isSi ? 'කරුණාකර අවම වශයෙන් එක් ස්ථානයක් හෝ තෝරන්න.' : 'Please select at least one customer location.');
        return;
      }
      assignedLocationsString = _selectedCustomerCodes.join(',');
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.appState.updateUserLocations(
        widget.user.collectorId,
        assignedLocationsString,
      );

      if (mounted) {
        setState(() => _isSubmitting = false);
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isSi ? 'ස්ථාන පැවරීම සාර්ථකව යාවත්කාලීන කරන ලදී!' : 'Locations updated successfully!'),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.appState.currentLanguage;
    final isSi = lang == 'si';
    final customers = widget.appState.customers;

    final filteredCustomers = _searchQuery.isEmpty
        ? customers
        : customers.where((c) =>
            c.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            c.code.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            c.town.toLowerCase().contains(_searchQuery.toLowerCase())).toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEF2FF),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.edit_location_alt_rounded, color: Color(0xFF4F46E5), size: 22),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isSi ? 'ස්ථාන පැවරීම සංස්කරණය' : 'Edit Assigned Locations',
                            style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                          ),
                          Text(
                            '${widget.user.fullName} (${widget.user.collectorId})',
                            style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20, color: Color(0xFF94A3B8)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF991B1B)),
                  ),
                ),
              ],

              // All Locations Toggle
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isSi ? 'සියලුම ස්ථාන (All Locations)' : 'Assign All Locations',
                          style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          isSi ? 'පද්ධතියේ ඇති සියලුම ෆාමසි (${customers.length})' : 'All ${customers.length} registered customers',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                    Switch(
                      value: _allLocationsChecked,
                      activeColor: const Color(0xFF4F46E5),
                      onChanged: (val) {
                        setState(() {
                          _allLocationsChecked = val;
                          if (val) {
                            _selectedCustomerCodes.addAll(customers.map((c) => c.code.trim()));
                          } else {
                            _selectedCustomerCodes.clear();
                          }
                        });
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (!_allLocationsChecked) ...[
                TextField(
                  controller: _searchLocationController,
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: InputDecoration(
                    hintText: isSi ? 'ෆාමසි නම හෝ නගරය මඟින් සොයන්න...' : 'Filter pharmacies...',
                    hintStyle: GoogleFonts.inter(fontSize: 11, color: AppTheme.textMuted),
                    prefixIcon: const Icon(Icons.search, size: 16),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: ListView.builder(
                      itemCount: filteredCustomers.length,
                      itemBuilder: (context, i) {
                        final cust = filteredCustomers[i];
                        final isSelected = _selectedCustomerCodes.contains(cust.code.trim());
                        return CheckboxListTile(
                          value: isSelected,
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          title: Text(cust.name, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                          subtitle: Text('${cust.code} • ${cust.town}', style: GoogleFonts.inter(fontSize: 10, color: AppTheme.textMuted)),
                          activeColor: const Color(0xFF4F46E5),
                          onChanged: (checked) {
                            setState(() {
                              if (checked == true) {
                                _selectedCustomerCodes.add(cust.code.trim());
                              } else {
                                _selectedCustomerCodes.remove(cust.code.trim());
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ),
              ] else
                const Spacer(),

              const SizedBox(height: 16),

              // Actions
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: Text(LocalizationService.tr('cancel', lang: lang)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4F46E5),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _isSubmitting ? null : _save,
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : Text(LocalizationService.tr('save_changes', lang: lang), style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
