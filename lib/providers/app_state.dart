import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/customer.dart';
import '../models/invoice.dart';
import '../models/receipt.dart';
import '../models/day_end_summary.dart';
import '../models/audit_log.dart';
import '../services/location_service.dart';
import '../services/sms_service.dart';
import '../services/bluetooth_printer_service.dart';

import '../models/app_user.dart';
import '../models/collector_access_request.dart';
import '../models/reprint_request.dart';
import '../models/statement_print_request.dart';

class DraftChequeItem {
  String bank;
  String branch;
  String chequeNumber;
  DateTime? chequeDate;
  double amount;

  DraftChequeItem({
    this.bank = '',
    this.branch = '',
    this.chequeNumber = '',
    this.chequeDate,
    this.amount = 0.0,
  });
}

class AppState extends ChangeNotifier {
  // Realtime Backend API
  String apiBaseUrl = _resolveInitialApiUrl();
  bool isLiveConnected = false;

  static String _resolveInitialApiUrl() {
    if (!kIsWeb) {
      // Mobile Android / iOS App: connect to remote public server IP
      return 'http://220.247.236.89:83/jaypharma-api/api';
    }
    try {
      final host = Uri.base.host;
      final port = Uri.base.port;
      if (host.contains('vercel.app')) {
        // Hosted on Vercel: proxy through /api rewrite to avoid mixed-content (HTTPS -> HTTP) and CORS
        return Uri.base.resolve('/api').toString();
      }
      if (host.isNotEmpty && (port == 83 || host == '220.247.236.89')) {
        return 'http://$host:83/jaypharma-api/api';
      }
      if (host == 'localhost' || host == '127.0.0.1') {
        return 'http://localhost:83/jaypharma-api/api';
      }
      if (host.isNotEmpty) {
        return 'http://$host:83/jaypharma-api/api';
      }
    } catch (_) {}
    return 'http://localhost:83/jaypharma-api/api';
  }

  Future<void> _autoDetectApiUrl() async {
    try {
      final candidates = <String>[];
      if (!kIsWeb) {
        candidates.add('http://220.247.236.89:83/jaypharma-api/api');
        candidates.add('http://localhost:83/jaypharma-api/api');
      } else {
        final host = Uri.base.host;
        final port = Uri.base.port;
        if (host.contains('vercel.app')) {
          candidates.add(Uri.base.resolve('/api').toString());
        }
        candidates.add('http://localhost:83/jaypharma-api/api');
        candidates.add('http://220.247.236.89:83/jaypharma-api/api');
        if (host.isNotEmpty && (port == 83 || host == '220.247.236.89')) {
          candidates.add('http://$host:83/jaypharma-api/api');
        }
      }

      for (final candidate in candidates) {
        try {
          final res = await http.get(Uri.parse('$candidate/health')).timeout(const Duration(milliseconds: 1500));
          if (res.statusCode == 200) {
            if (apiBaseUrl != candidate) {
              apiBaseUrl = candidate;
              isLiveConnected = true;
              notifyListeners();
              fetchRealtimeCustomers();
              fetchRealtimeReceipts();
            }
            break;
          }
        } catch (_) {}
      }
    } catch (_) {}
  }


  // Session & Current User
  AppUser currentUser = const AppUser(
    collectorId: '',
    username: '',
    fullName: '',
    phone: '',
    branch: '',
    accessLevel: '',
    assignedLocations: '',
  );

  String get collectorId => currentUser.collectorId;
  String get collectorName => currentUser.fullName;
  String get userAccessLevel => currentUser.accessLevel;
  String get userAssignedLocations => currentUser.assignedLocations;
  bool get isAdmin => currentUser.isAdmin;
  bool get isSupervisor => currentUser.isSupervisor;
  bool get isManager => currentUser.isManager;
  bool get isOffice => currentUser.isOffice;

  /// Prefix used for Manual Receipt Numbers based on User's Code / Collector ID (e.g. XXX-026470)
  String get userReceiptPrefix {
    String code = collectorId.trim();
    if (code.toUpperCase().startsWith('COL-') && code.length > 4) {
      code = code.substring(4).trim();
    }
    if (code.isEmpty) {
      code = currentUser.username.trim();
    }
    if (code.isEmpty) {
      code = 'MR';
    }
    return code.toUpperCase();
  }

  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final String deviceId = 'TAB-COL-042 (Samsung Tab Active 3)';
  bool isDeviceAuthorized = true;
  bool isLoggedIn = false;
  bool wasLoggedOutDueToInactivity = false;
  DateTime lastActivityTime = DateTime.now();
  int sessionTimeoutMinutes = 10;
  Timer? _inactivityTimer;

  // Users Directory (Admin/Manager accessible)
  List<AppUser> _allUsers = [];
  List<AppUser> get allUsers => List.unmodifiable(_allUsers);
  bool isLoadingUsers = false;
  bool _isFetchingUsers = false;
  DateTime? _lastUsersFetchTime;

  // Language & UI Preferences
  String currentLanguage = 'en'; // 'en' or 'si'

  // Sync Status
  DateTime lastSyncTime = DateTime.now().subtract(const Duration(hours: 2, minutes: 15));
  bool isSyncing = false;
  int pendingSyncCount = 0;

  // Day-End Finalization State & Day Start Freeze
  bool isDayEndFinalized = false;
  DateTime? dayEndFinalizedAt;
  String? dayStartLockReason; // 'NEW_DAY' or 'DAY_END_FINALIZED'
  bool isCheckingDayEndStatus = false;
  String? dayStartError;

  // Collector Day-Start Manager Access Request State
  bool isRequestingManagerApproval = false;
  bool isWaitingForManagerApproval = false;
  String? accessRequestStatus; // 'PENDING', 'APPROVED', 'REJECTED'
  String? accessRequestManagerName;
  DateTime? accessRequestSentAt;
  int? activeAccessRequestId;
  Timer? _accessStatusPollingTimer;

  // Manager / Supervisor Pending Access, Reprint & Statement Requests Lists
  List<CollectorAccessRequest> pendingAccessRequests = [];
  List<ReceiptReprintRequest> pendingReprintRequests = [];
  List<StatementPrintRequest> pendingStatementRequests = [];
  bool isLoadingAccessRequests = false;
  Timer? _managerAccessPollingTimer;

  // Master Data
  final List<Customer> _customers = [];
  final Map<String, List<Invoice>> _customerInvoicesMap = {};
  final List<Receipt> _receipts = [];
  final List<AuditLog> _auditLogs = [];

  bool _isFetchingCustomers = false;
  DateTime? _lastCustomersFetchTime;

  bool _isFetchingReceipts = false;
  DateTime? _lastReceiptsFetchTime;

  // Active Draft Payment State (Step 1 -> Step 2 -> Step 3)
  Customer? draftCustomer;
  double draftPaymentAmount = 0.0;
  PaymentMethod draftPaymentMethod = PaymentMethod.cash;
  String? draftBank;
  String? draftBranch;
  String? draftChequeNumber;
  DateTime? draftChequeDate;
  final List<DraftChequeItem> draftExtraCheques = [];
  String draftManualReceiptNo = '';
  String draftComments = '';
  List<Invoice> draftInvoices = [];
  bool draftIsAdvancePayment = false;

  // Real-time Device Hardware GPS Status
  GpsStatusResult gpsStatus = const GpsStatusResult(
    isServiceEnabled: false,
    permission: LocationPermission.denied,
    hasPermission: false,
    isReady: false,
  );
  StreamSubscription<ServiceStatus>? _gpsServiceSubscription;
  Timer? _gpsCheckTimer;

  bool get isGpsOnline => gpsStatus.isReady;
  bool get isGpsHardwareOn => gpsStatus.isServiceEnabled;
  bool get hasLocationPermission => gpsStatus.hasPermission;
  bool get isLocationPermissionNeeded => gpsStatus.isPermissionNeeded;

  AppState() {
    _initSampleData();
    _autoDetectApiUrl();
    _initGpsMonitoring();
    _initBluetoothPrinter();
    fetchRealtimeCustomers();
    fetchRealtimeReceipts();
  }

  void _initBluetoothPrinter() {
    // Attempt auto-connecting to saved Bluetooth printer on app launch
    Future.delayed(const Duration(seconds: 2), () async {
      try {
        await BluetoothPrinterService.autoConnectToSavedPrinter();
      } catch (_) {}
    });
  }

  bool isConnectingGps = false;

  void _initGpsMonitoring() {
    checkGpsStatus();
    // Auto-prompt and connect device hardware GPS on app setup/startup (only for collectors, not Admin/Office)
    if (!isAdmin && !isOffice) {
      requestAndConnectGps();
    }

    try {
      _gpsServiceSubscription = Geolocator.getServiceStatusStream().listen((status) {
        checkGpsStatus();
      });
    } catch (_) {}

    // Safe periodic check every 4 seconds without prompting permissions in background
    _gpsCheckTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      checkGpsStatus();
    });
  }

  Future<void> checkGpsStatus() async {
    try {
      final status = await LocationService.checkStatus();
      if (gpsStatus.isReady != status.isReady ||
          gpsStatus.isServiceEnabled != status.isServiceEnabled ||
          gpsStatus.hasPermission != status.hasPermission) {
        gpsStatus = status;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Actively connect to device hardware GPS (prompts permission, gets real coordinates)
  Future<LocationData?> requestAndConnectGps() async {
    if (isConnectingGps) return LocationService.lastKnownLocation;
    isConnectingGps = true;
    notifyListeners();

    try {
      final loc = await LocationService.requestAndConnectGps();
      final status = await LocationService.checkStatus();
      gpsStatus = status;
      return loc;
    } catch (e) {
      debugPrint('requestAndConnectGps failed: $e');
      return null;
    } finally {
      isConnectingGps = false;
      notifyListeners();
    }
  }

  Future<void> requestGpsPermission() async {
    await requestAndConnectGps();
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _inactivityTimer?.cancel();
    _accessStatusPollingTimer?.cancel();
    _managerAccessPollingTimer?.cancel();
    _gpsServiceSubscription?.cancel();
    _gpsCheckTimer?.cancel();
    super.dispose();
  }

  List<Customer> get customers => List.unmodifiable(_customers);

  // Filtered customers accessible by current user's assigned locations
  List<Customer> get accessibleCustomers {
    if (isAdmin || currentUser.hasAllLocations) {
      return _customers;
    }
    return _customers.where((c) {
      return currentUser.canAccessCustomer(
        code: c.code,
        name: c.name,
        town: c.town,
        address: c.address,
      );
    }).toList();
  }

  // Receipts filtered by user's assigned locations (or all if ALL locations assigned)
  List<Receipt> get receipts {
    if (isAdmin || currentUser.hasAllLocations) {
      return List.unmodifiable(_receipts);
    }
    final scoped = _receipts.where((r) {
      return currentUser.canAccessCustomer(
        code: r.customerCode,
        name: r.customerName,
        address: r.customerAddress,
      );
    }).toList();
    return List.unmodifiable(scoped);
  }
  List<AuditLog> get auditLogs => List.unmodifiable(_auditLogs);

  // Inactivity session timer (Auto sign-out after 10 minutes of inactivity)
  void _startInactivityTimer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      checkInactivityTimeout();
    });
  }

  /// Checks whether the idle duration has reached [sessionTimeoutMinutes] and signs out if so.
  void checkInactivityTimeout() {
    if (!isLoggedIn) {
      _inactivityTimer?.cancel();
      return;
    }
    if (DateTime.now().difference(lastActivityTime) >= Duration(minutes: sessionTimeoutMinutes)) {
      logoutDueToInactivity();
    }
  }

  void userInteracted() {
    if (!isLoggedIn) return;
    if (DateTime.now().difference(lastActivityTime) >= Duration(minutes: sessionTimeoutMinutes)) {
      logoutDueToInactivity();
      return;
    }
    lastActivityTime = DateTime.now();
  }

  void clearInactivityNotice() {
    if (wasLoggedOutDueToInactivity) {
      wasLoggedOutDueToInactivity = false;
      notifyListeners();
    }
  }

  void _performLogout({bool dueToInactivity = false}) {
    stopAccessStatusPolling();
    stopManagerAccessPolling();
    _inactivityTimer?.cancel();
    isLoggedIn = false;
    wasLoggedOutDueToInactivity = dueToInactivity;
    isWaitingForManagerApproval = false;
    activeAccessRequestId = null;
    pendingAccessRequests.clear();
    pendingReprintRequests.clear();
    pendingStatementRequests.clear();
    dayStartError = null;
    currentUser = const AppUser(
      collectorId: '',
      username: '',
      fullName: '',
      phone: '',
      branch: '',
      accessLevel: '',
      assignedLocations: '',
    );
    navigatorKey.currentState?.popUntil((route) => route.isFirst);
    notifyListeners();
  }

  void logoutDueToInactivity() {
    if (!isLoggedIn) {
      _inactivityTimer?.cancel();
      return;
    }
    _performLogout(dueToInactivity: true);
  }

  void logout() {
    _performLogout(dueToInactivity: false);
  }

  // Real Backend Authentication
  Future<bool> loginWithCredentials(String username, String password) async {
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username.trim(),
          'password': password.trim(),
        }),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        currentUser = AppUser(
          collectorId: data['collectorId'] ?? username.trim(),
          username: data['username'] ?? username.trim(),
          fullName: data['fullName'] ?? 'Collector',
          phone: data['phone'] ?? '',
          branch: data['branch'] ?? 'Jay Pharma',
          accessLevel: data['accessLevel'] ?? 'Collector',
          assignedLocations: data['assignedLocations'] ?? 'ALL',
          managerId: data['managerId']?.toString(),
          managerName: data['managerName']?.toString(),
        );
        final serverTimeout = int.tryParse(data['sessionTimeoutMinutes']?.toString() ?? '');
        sessionTimeoutMinutes = (serverTimeout != null && serverTimeout > 0 && serverTimeout <= 10)
            ? serverTimeout
            : 10;
        wasLoggedOutDueToInactivity = false;
        isLoggedIn = true;
        lastActivityTime = DateTime.now();
        _startInactivityTimer();
        
        // Refresh users, customers & receipts for the logged-in user
        fetchAllUsers(force: true);
        fetchRealtimeCustomers(force: true);
        fetchRealtimeReceipts(force: true);

        // Auto-connect device hardware GPS immediately upon login for field collectors (Admin does not require GPS)
        if (!currentUser.isAdmin) {
          requestAndConnectGps();
          // Check Day-End status & Freeze for field collector
          await checkDayEndStatus();
        }

        // Audit Log entry
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'LOGIN',
          referenceNo: currentUser.collectorId,
          collectorId: currentUser.collectorId,
          collectorName: currentUser.fullName,
          details: 'User logged in successfully (${currentUser.accessLevel} - Areas: ${currentUser.assignedLocations})',
          timestamp: DateTime.now(),
        ));

        notifyListeners();
        return true;
      } else if (response.statusCode == 401) {
        throw Exception('Invalid Username or Password.');
      } else {
        throw Exception('Server returned status: ${response.statusCode}');
      }
    } catch (e) {
      rethrow;
    }
  }

  // --- User Management Methods (Settings Screen) ---
  Future<void> fetchAllUsers({bool force = false}) async {
    if (!force && _lastUsersFetchTime != null && _allUsers.isNotEmpty) {
      if (DateTime.now().difference(_lastUsersFetchTime!).inSeconds < 60) {
        return;
      }
    }
    if (_isFetchingUsers) return;
    _isFetchingUsers = true;

    try {
      isLoadingUsers = true;
      final response = await http.get(Uri.parse('$apiBaseUrl/users')).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(response.body);
        _allUsers = list.map((json) => AppUser.fromJson(json)).toList();
        _lastUsersFetchTime = DateTime.now();
      }
    } catch (e) {
      debugPrint('[Fetch Users Error]: $e');
    } finally {
      isLoadingUsers = false;
      _isFetchingUsers = false;
      notifyListeners();
    }
  }

  Future<void> createNewUser({
    required String username,
    required String password,
    required String fullName,
    String? phone,
    String? branch,
    required String accessLevel,
    required String assignedLocations,
    String? collectorId,
    String? managerId,
  }) async {
    try {
      final payload = {
        'username': username.trim(),
        'password': password.trim(),
        'fullName': fullName.trim(),
        'phone': phone?.trim() ?? '',
        'branch': branch?.trim() ?? 'Jay Pharma',
        'accessLevel': accessLevel,
        'assignedLocations': assignedLocations.trim(),
        'collectorId': collectorId?.trim(),
        'managerId': managerId?.trim(),
      };

      final response = await http.post(
        Uri.parse('$apiBaseUrl/users'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        // Audit Log
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'CREATE_USER',
          referenceNo: username.trim(),
          collectorId: collectorId ?? this.collectorId,
          collectorName: collectorName,
          details: 'Created user $fullName ($accessLevel) with locations: $assignedLocations${managerId != null && managerId.isNotEmpty ? ' under Manager $managerId' : ''}',
          timestamp: DateTime.now(),
        ));

        await fetchAllUsers();
      } else {
        final data = jsonDecode(response.body);
        throw Exception(data['error'] ?? 'Failed to create user (${response.statusCode})');
      }
    } catch (e) {
      debugPrint('[Create User Error]: $e');
      rethrow;
    }
  }

  // Activate / Deactivate User (no OTP required)
  Future<void> toggleUserStatus(String colId) async {
    if (!isAdmin) {
      throw Exception('Unauthorized: Only Admin accounts can activate or deactivate users.');
    }
    try {
      final response = await http.put(
        Uri.parse('$apiBaseUrl/users/$colId/status'),
      ).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'TOGGLE_USER_STATUS',
          referenceNo: colId,
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Admin updated active status for user: $colId',
          timestamp: DateTime.now(),
        ));
        await fetchAllUsers(force: true);
      } else {
        final data = jsonDecode(response.body);
        throw Exception(data['error'] ?? 'Failed to update user status.');
      }
    } catch (e) {
      debugPrint('[Toggle User Status Error]: $e');
      rethrow;
    }
  }

  // Permanently Delete User (no OTP required)
  Future<void> deleteUser(String colId) async {
    if (!isAdmin) {
      throw Exception('Unauthorized: Only Admin accounts can delete users.');
    }
    try {
      final response = await http.delete(
        Uri.parse('$apiBaseUrl/users/$colId'),
      ).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'DELETE_USER',
          referenceNo: colId,
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Admin permanently deleted user: $colId',
          timestamp: DateTime.now(),
        ));
        await fetchAllUsers(force: true);
      } else {
        final data = jsonDecode(response.body);
        throw Exception(data['error'] ?? 'Failed to delete user.');
      }
    } catch (e) {
      debugPrint('[Delete User Error]: $e');
      rethrow;
    }
  }

  // Change User Password (no OTP required)
  Future<void> updateUserPassword(String colId, String newPassword) async {
    if (!isAdmin) {
      throw Exception('Unauthorized: Only Admin accounts can change user passwords.');
    }
    try {
      final response = await http.put(
        Uri.parse('$apiBaseUrl/users/$colId/password'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'password': newPassword.trim()}),
      ).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'CHANGE_USER_PASSWORD',
          referenceNo: colId,
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Admin changed password for user: $colId',
          timestamp: DateTime.now(),
        ));
      } else {
        final data = jsonDecode(response.body);
        throw Exception(data['error'] ?? 'Failed to update password.');
      }
    } catch (e) {
      debugPrint('[Update User Password Error]: $e');
      rethrow;
    }
  }

  Future<void> updateUserAssignedManager(String colId, String? managerId) async {
    try {
      final response = await http.put(
        Uri.parse('$apiBaseUrl/users/$colId/manager'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'managerId': managerId?.trim()}),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        await fetchAllUsers();
      } else {
        final data = jsonDecode(response.body);
        throw Exception(data['error'] ?? 'Failed to update assigned supervisor.');
      }
    } catch (e) {
      debugPrint('[Update Manager Error]: $e');
      rethrow;
    }
  }

  Future<void> updateUserLocations(String colId, String assignedLocations) async {
    try {
      final response = await http.put(
        Uri.parse('$apiBaseUrl/users/$colId/locations'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'assignedLocations': assignedLocations.trim()}),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'UPDATE_LOCATIONS',
          referenceNo: colId,
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Updated assigned locations for user $colId: $assignedLocations',
          timestamp: DateTime.now(),
        ));
        await fetchAllUsers(force: true);
        if (currentUser.collectorId == colId) {
          currentUser = AppUser(
            collectorId: currentUser.collectorId,
            username: currentUser.username,
            fullName: currentUser.fullName,
            phone: currentUser.phone,
            branch: currentUser.branch,
            accessLevel: currentUser.accessLevel,
            assignedLocations: assignedLocations.trim(),
            isActive: currentUser.isActive,
            createdAt: currentUser.createdAt,
          );
        }
        notifyListeners();
      } else {
        final data = jsonDecode(response.body);
        throw Exception(data['error'] ?? 'Failed to update locations');
      }
    } catch (e) {
      debugPrint('[Update Locations Error]: $e');
      rethrow;
    }
  }

  void login(String id, String password) {
    loginWithCredentials(id, password);
  }

  void toggleLanguage(String lang) {
    currentLanguage = lang;
    notifyListeners();
  }

  // --- Initial Master Data Matching PDF ---
  void _initSampleData() {
    _customers.addAll([
      const Customer(
        code: 'C1001',
        name: 'City Pharmacy',
        address: '123 Galle Road, Colombo 07',
        phone: '011 234 5678',
        email: 'citypharmacy@gmail.com',
        town: 'Colombo 07',
        creditLimit: 1500000.0,
      ),
      const Customer(
        code: 'C1002',
        name: 'HealthPlus Pharmacy',
        address: '45 Negombo Road, Negombo',
        phone: '031 223 8890',
        email: 'healthplus.negombo@gmail.com',
        town: 'Negombo',
        creditLimit: 800000.0,
      ),
      const Customer(
        code: 'C1003',
        name: 'MediCare Pharmacy',
        address: '88 Peradeniya Road, Kandy',
        phone: '081 223 4455',
        email: 'medicare.kandy@gmail.com',
        town: 'Kandy',
        creditLimit: 1200000.0,
      ),
      const Customer(
        code: 'C1004',
        name: 'Sunshine Pharmacy',
        address: '12 Colombo Road, Kurunegala',
        phone: '037 222 1144',
        email: 'sunshine.pharma@gmail.com',
        town: 'Kurunegala',
        creditLimit: 750000.0,
      ),
      const Customer(
        code: 'C1005',
        name: 'WellCare Pharmacy',
        address: '99 Main Street, Gampaha',
        phone: '033 222 7788',
        email: 'wellcare.gampaha@gmail.com',
        town: 'Gampaha',
        creditLimit: 900000.0,
      ),
      const Customer(
        code: 'C1006',
        name: 'New Life Pharmacy',
        address: '24 Station Road, Ja-Ela',
        phone: '011 224 9911',
        email: 'newlife.jaela@gmail.com',
        town: 'Ja-Ela',
        creditLimit: 600000.0,
      ),
      const Customer(
        code: 'C1007',
        name: 'Lanka Medicals',
        address: '67 Duplication Road, Colombo 03',
        phone: '011 257 6633',
        email: 'lankamedicals@gmail.com',
        town: 'Colombo 03',
        creditLimit: 2000000.0,
      ),
    ]);

    // Sample invoices for C1001 (Matching page 2, 3, 4 of PDF)
    _customerInvoicesMap['C1001'] = [
      Invoice(
        invoiceNo: 'INV-1045',
        customerCode: 'C1001',
        invoiceDate: DateTime(2026, 9, 12),
        deliveryDate: DateTime(2026, 9, 12),
        totalAmount: 125000.0,
        outstandingBalance: 125000.0,
      ),
      Invoice(
        invoiceNo: 'INV-1048',
        customerCode: 'C1001',
        invoiceDate: DateTime(2026, 9, 18),
        deliveryDate: DateTime(2026, 9, 18),
        totalAmount: 87650.0,
        outstandingBalance: 87650.0,
      ),
      Invoice(
        invoiceNo: 'INV-1051',
        customerCode: 'C1001',
        invoiceDate: DateTime(2026, 9, 25),
        deliveryDate: DateTime(2026, 9, 25),
        totalAmount: 210000.0,
        outstandingBalance: 210000.0,
      ),
      Invoice(
        invoiceNo: 'INV-1055',
        customerCode: 'C1001',
        invoiceDate: DateTime(2026, 10, 2),
        deliveryDate: DateTime(2026, 10, 2),
        totalAmount: 65000.0,
        outstandingBalance: 65000.0,
      ),
    ];

    // Invoices for C1002
    _customerInvoicesMap['C1002'] = [
      Invoice(
        invoiceNo: 'INV-1060',
        customerCode: 'C1002',
        invoiceDate: DateTime(2026, 9, 20),
        deliveryDate: DateTime(2026, 9, 20),
        totalAmount: 95000.0,
        outstandingBalance: 95000.0,
      ),
      Invoice(
        invoiceNo: 'INV-1064',
        customerCode: 'C1002',
        invoiceDate: DateTime(2026, 10, 5),
        deliveryDate: DateTime(2026, 10, 5),
        totalAmount: 140000.0,
        outstandingBalance: 140000.0,
      ),
    ];

    // Invoices for C1003
    _customerInvoicesMap['C1003'] = [
      Invoice(
        invoiceNo: 'INV-1070',
        customerCode: 'C1003',
        invoiceDate: DateTime(2026, 9, 15),
        deliveryDate: DateTime(2026, 9, 15),
        totalAmount: 180000.0,
        outstandingBalance: 180000.0,
      ),
    ];
  }

  bool isLoadingInvoices = false;

  // --- Realtime API Synchronization ---
  Future<void> fetchRealtimeCustomers({String? search, bool force = false}) async {
    final isGeneralFetch = search == null || search.isEmpty;
    if (isGeneralFetch && !force && _lastCustomersFetchTime != null && _customers.isNotEmpty) {
      if (DateTime.now().difference(_lastCustomersFetchTime!).inSeconds < 30) {
        return;
      }
    }
    if (_isFetchingCustomers) return;
    _isFetchingCustomers = true;

    try {
      final uri = Uri.parse('$apiBaseUrl/customers${search != null && search.isNotEmpty ? '?search=${Uri.encodeComponent(search)}' : ''}');
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(res.body);
        if (list.isNotEmpty) {
          final liveCustomers = list.map((item) => Customer(
            code: item['code'].toString(),
            name: item['name'].toString(),
            address: item['address']?.toString() ?? '',
            phone: item['phone']?.toString() ?? '',
            email: item['email']?.toString() ?? '',
            town: item['town']?.toString() ?? '',
            creditLimit: (item['creditLimit'] as num?)?.toDouble() ?? 1000000.0,
            pendingInvoiceCount: (item['pendingInvoiceCount'] as num?)?.toInt() ?? 0,
            pendingCount: (item['pendingCount'] as num?)?.toInt() ?? 0,
            partSettledCount: (item['partSettledCount'] as num?)?.toInt() ?? 0,
            totalOutstanding: (item['totalOutstanding'] as num?)?.toDouble() ?? 0.0,
          )).toList();

          _customers.clear();
          _customers.addAll(liveCustomers);
          isLiveConnected = true;
          if (isGeneralFetch) _lastCustomersFetchTime = DateTime.now();
          notifyListeners();
        }
      }
    } catch (_) {
      // Offline fallback: retain initial sample data
    } finally {
      _isFetchingCustomers = false;
    }
  }

  Future<void> fetchInvoicesForCustomerRealtime(String customerCode) async {
    // If we already have invoices cached locally, initialize draft immediately so there's 0 lag
    if (_customerInvoicesMap.containsKey(customerCode) && _customerInvoicesMap[customerCode]!.isNotEmpty) {
      final cached = _customerInvoicesMap[customerCode]!;
      if (draftCustomer?.code == customerCode) {
        draftInvoices = cached.map((inv) => inv.copyWith(allocatedAmount: 0.0, isSelected: false)).toList();
        isLoadingInvoices = false;
        notifyListeners();
      }
    } else {
      isLoadingInvoices = true;
      notifyListeners();
    }

    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/customers/$customerCode/invoices')).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(res.body);
        final invoices = list.map((item) => Invoice(
          invoiceNo: item['invoiceNo'].toString(),
          customerCode: item['customerCode'].toString(),
          invoiceDate: DateTime.tryParse(item['invoiceDate'].toString()) ?? DateTime.now(),
          deliveryDate: DateTime.tryParse(item['deliveryDate'].toString()) ?? DateTime.now(),
          totalAmount: (item['totalAmount'] as num).toDouble(),
          setAmt: (item['setAmt'] as num?)?.toDouble() ?? 0.0,
          outstandingBalance: (item['outstandingBalance'] as num).toDouble(),
          status: item['status']?.toString() ?? 'Pending',
        )).toList();

        _customerInvoicesMap[customerCode] = invoices;
        if (draftCustomer?.code == customerCode) {
          draftInvoices = invoices.map((inv) => inv.copyWith(allocatedAmount: 0.0, isSelected: false)).toList();
        }
      }
    } catch (_) {
      // Retain fallback data
    } finally {
      isLoadingInvoices = false;
      notifyListeners();
    }
  }

  // Retrieve invoices for a customer
  List<Invoice> getCustomerInvoices(String customerCode) {
    return _customerInvoicesMap[customerCode] ?? [];
  }

  // Fetch real recorded receipts from JayPharmaApp backend
  Future<void> fetchRealtimeReceipts({bool force = false}) async {
    if (!force && _lastReceiptsFetchTime != null && _receipts.isNotEmpty) {
      if (DateTime.now().difference(_lastReceiptsFetchTime!).inSeconds < 20) {
        return;
      }
    }
    if (_isFetchingReceipts) return;
    _isFetchingReceipts = true;

    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/receipts')).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(res.body);
        _receipts.clear();
        for (final item in list) {
          try {
            _receipts.add(Receipt.fromJson(item as Map<String, dynamic>));
          } catch (e) {
            debugPrint('[Receipt parse error]: $e');
          }
        }
        _lastReceiptsFetchTime = DateTime.now();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[Fetch receipts error]: $e');
    } finally {
      _isFetchingReceipts = false;
    }
  }

  // --- Payment Draft Flow Management ---
  void startNewPayment(Customer customer) {
    draftCustomer = customer;
    draftPaymentAmount = 0.0;
    draftPaymentMethod = PaymentMethod.cash;
    draftBank = null;
    draftBranch = null;
    draftChequeNumber = null;
    draftChequeDate = null;
    draftExtraCheques.clear();
    // Suggest next available sequential manual receipt number
    draftManualReceiptNo = _generateSuggestedManualReceiptNo();
    draftComments = '';
    draftIsAdvancePayment = false;

    // Fetch live next receipt number from server
    fetchNextSuggestedReceiptNo();

    // Clone any existing invoices or prepare empty while fetching
    final existing = getCustomerInvoices(customer.code);
    draftInvoices = existing.map((inv) => inv.copyWith(allocatedAmount: 0.0, isSelected: false)).toList();
    isLoadingInvoices = true;
    notifyListeners();

    // Immediately fetch live invoices from Realtime API
    fetchInvoicesForCustomerRealtime(customer.code);
  }

  Future<void> fetchNextSuggestedReceiptNo() async {
    try {
      final prefix = userReceiptPrefix;
      final response = await http.get(Uri.parse('$apiBaseUrl/receipts/next-number?prefix=$prefix')).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final serverNo = data['nextReceiptNo']?.toString().trim() ?? '';
        // Only adopt server number if it matches the new hyphen-free format (e.g. CEYLON001)
        final validPattern = RegExp('^${RegExp.escape(prefix)}(\\d+)\$', caseSensitive: false);
        if (validPattern.hasMatch(serverNo)) {
          draftManualReceiptNo = serverNo;
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  String _generateSuggestedManualReceiptNo() {
    final prefix = userReceiptPrefix;
    final prefixRegex = RegExp('^${RegExp.escape(prefix)}(\\d+)\$', caseSensitive: false);
    int maxNum = 0;
    for (final r in _receipts) {
      final match = prefixRegex.firstMatch(r.manualReceiptNo.trim());
      if (match != null) {
        final parsed = int.tryParse(match.group(1)!);
        if (parsed != null && parsed > maxNum) {
          maxNum = parsed;
        }
      }
    }
    final nextNum = maxNum + 1;
    return '$prefix${nextNum.toString().padLeft(3, '0')}';
  }

  void setDraftPaymentAmount(double amount) {
    draftPaymentAmount = amount;
    // Reset any allocations when total amount is changed
    for (final inv in draftInvoices) {
      inv.isSelected = false;
      inv.allocatedAmount = 0.0;
    }
    notifyListeners();
  }

  void setDraftPaymentMethod(PaymentMethod method) {
    draftPaymentMethod = method;
    notifyListeners();
  }

  void setDraftChequeDetails({
    required String? bank,
    required String? branch,
    required String? chequeNumber,
    required DateTime? chequeDate,
  }) {
    draftChequeNumber = chequeNumber;
    draftChequeDate = chequeDate;

    // Auto-extract bank and branch codes from full cheque number if available
    if (chequeNumber != null && chequeNumber.isNotEmpty) {
      final digits = chequeNumber.replaceAll(RegExp(r'\D'), '');
      if (digits.length > 6) {
        draftBank = digits.substring(6, digits.length.clamp(6, 10));
      } else {
        draftBank = bank;
      }
      if (digits.length > 10) {
        draftBranch = digits.substring(10, digits.length.clamp(10, 13));
      } else {
        draftBranch = branch;
      }
    } else {
      draftBank = bank;
      draftBranch = branch;
    }
    notifyListeners();
  }

  void setDraftManualReceiptNo(String no) {
    draftManualReceiptNo = no.trim();
    notifyListeners();
  }

  void setDraftComments(String comments) {
    draftComments = comments;
    notifyListeners();
  }

  // --- Dynamic Allocation Logic (Strictly Following Pages 3 & 4) ---
  double get totalAllocatedAmount {
    return draftInvoices.where((i) => i.isSelected).fold(0.0, (sum, i) => sum + i.allocatedAmount);
  }

  double get remainingPaymentAmount {
    final rem = draftPaymentAmount - totalAllocatedAmount;
    return rem >= 0 ? rem : 0.0;
  }

  String? toggleInvoice(Invoice inv) {
    if (inv.outstandingBalance <= 0 || inv.status == 'Settled') {
      return 'This invoice is already fully settled.';
    }

    if (inv.isSelected) {
      // Deselecting: clear allocation and return to available pool
      inv.isSelected = false;
      inv.allocatedAmount = 0.0;
      notifyListeners();
      return null;
    }

    // Selecting: check if remaining payment amount is 0
    final available = remainingPaymentAmount;
    if (available <= 0) {
      // Prevent selection as per Page 3 & 4: "Prevent users from selecting additional invoices because the entire payment amount has been allocated. Display an appropriate message."
      return 'Entire payment amount has already been allocated. You cannot select additional invoices.';
    }

    // Allocate automatically
    inv.isSelected = true;
    if (available >= inv.outstandingBalance) {
      // Full settlement of this invoice
      inv.allocatedAmount = inv.outstandingBalance;
    } else {
      // Partial payment
      inv.allocatedAmount = available;
    }

    notifyListeners();
    return null;
  }

  /// Custom allocation for a specific invoice (partial or custom amount)
  String? setInvoiceAllocatedAmount(Invoice inv, double newAmount) {
    if (newAmount < 0) {
      return currentLanguage == 'si'
          ? 'මුදල සෘණ අගයක් විය නොහැක.'
          : 'Amount cannot be negative.';
    }
    if (newAmount > inv.outstandingBalance + 0.01) {
      return currentLanguage == 'si'
          ? 'වෙන් කරන මුදල ඉන්වොයිසියේ හිඟ මුදලට වඩා වැඩි විය නොහැක (උපරිම: රු. ${inv.outstandingBalance.toStringAsFixed(2)}).'
          : 'Allocated amount cannot exceed invoice due balance (Max: Rs. ${inv.outstandingBalance.toStringAsFixed(2)}).';
    }

    final otherAllocated = draftInvoices
        .where((i) => i.isSelected && i.invoiceNo != inv.invoiceNo)
        .fold(0.0, (sum, i) => sum + i.allocatedAmount);

    final maxPossibleForThis = (draftPaymentAmount - otherAllocated).clamp(0.0, inv.outstandingBalance);

    if (newAmount > maxPossibleForThis + 0.01) {
      return currentLanguage == 'si'
          ? 'වෙන් කරන මුදල ඉතිරි ගෙවීම් මුදලට වඩා වැඩි විය නොහැක (උපරිම: රු. ${maxPossibleForThis.toStringAsFixed(2)}).'
          : 'Allocated amount cannot exceed available payment amount (Max: Rs. ${maxPossibleForThis.toStringAsFixed(2)}).';
    }

    if (newAmount <= 0.01) {
      inv.isSelected = false;
      inv.allocatedAmount = 0.0;
    } else {
      inv.isSelected = true;
      inv.allocatedAmount = newAmount;
    }

    notifyListeners();
    return null;
  }

  /// Returns null on success, or an error message if selection is prevented
  String? toggleInvoiceSelection(int index) {
    if (index < 0 || index >= draftInvoices.length) return 'Invalid invoice index';
    return toggleInvoice(draftInvoices[index]);
  }

  // Static pure validator for multi-cheque entries (used by validateDraftPayment and unit tests)
  static String? validateMultiChequeDetails({
    required String currentChequeNumber,
    required DateTime? currentChequeDate,
    required double totalPaymentAmount,
    required List<DraftChequeItem> extraCheques,
    required String baseManualReceiptNo,
    required Iterable<String> existingReceiptNos,
    bool isSinhala = false,
  }) {
    final digits = currentChequeNumber.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      return isSinhala
          ? 'චෙක්පත් ගෙවීම් සඳහා චෙක්පත් අංකය ඇතුළත් කිරීම අනිවාර්ය වේ.'
          : 'Cheque number is mandatory for cheque payment.';
    }
    if (digits.length != 13) {
      return isSinhala
          ? 'චෙක්පත් අංකය සම්පූර්ණයෙන්ම ඇතුළත් කළ යුතුය (ඉලක්කම් 13ක්: චෙක්පත් අංකය, බැංකු කේතය, ශාඛා කේතය). දැනට ඇතුළත් කර ඇත්තේ ඉලක්කම් ${digits.length} කි.'
          : 'Cheque number must be fully entered (13 digits: Cheque No, Bank Code, Branch Code). Currently entered: ${digits.length}/13 digits.';
    }
    if (currentChequeDate == null) {
      return isSinhala
          ? 'චෙක්පත් දිනය තෝරාගැනීම අනිවාර්ය වේ.'
          : 'Cheque date is mandatory for cheque payment.';
    }

    final seenCheques = <String>{digits};
    double extraSum = 0.0;
    for (int i = 0; i < extraCheques.length; i++) {
      final extra = extraCheques[i];
      final extraDigits = extra.chequeNumber.replaceAll(RegExp(r'\D'), '');
      if (extraDigits.length != 13) {
        return isSinhala
            ? 'චෙක්පත #${i + 2}: ඉලක්කම් 13ක චෙක්පත් අංකය අනිවාර්ය වේ.'
            : 'Cheque #${i + 2}: 13-digit cheque number is required.';
      }
      if (!seenCheques.add(extraDigits)) {
        return isSinhala
            ? 'එකම චෙක්පත් අංකය ($extraDigits) දෙවරක් ඇතුළත් කර ඇත.'
            : 'Duplicate cheque number ($extraDigits) detected in this payment.';
      }
      if (extra.chequeDate == null) {
        return isSinhala
            ? 'චෙක්පත #${i + 2}: චෙක්පත් දිනය තෝරාගැනීම අනිවාර්ය වේ.'
            : 'Cheque #${i + 2}: Cheque date is required.';
      }
      if (extra.amount <= 0.01) {
        return isSinhala
            ? 'චෙක්පත #${i + 2}: මුදල රු. 0.00 ට වැඩි විය යුතුය.'
            : 'Cheque #${i + 2}: Amount must be greater than Rs. 0.00.';
      }
      extraSum += extra.amount;
    }

    if (extraCheques.isNotEmpty) {
      final currentChequeAmt = totalPaymentAmount - extraSum;
      if (currentChequeAmt <= 0.01) {
        return isSinhala
            ? 'වත්මන් චෙක්පත සඳහා රු. 0.00 ට වැඩි වලංගු මුදලක් ඇතුළත් කරන්න.'
            : 'Please enter a valid amount (greater than Rs. 0.00) for the current cheque.';
      }
    }

    final cleanBase = baseManualReceiptNo.trim();
    if (cleanBase.isNotEmpty) {
      final existingUpper = existingReceiptNos
          .map((e) => e.trim().toUpperCase())
          .where((e) => e.isNotEmpty)
          .toSet();
      final totalCheques = extraCheques.length + 1;
      for (int idx = 0; idx < totalCheques; idx++) {
        final rcptNo = _incrementReceiptNoStatic(cleanBase, idx);
        if (existingUpper.contains(rcptNo.trim().toUpperCase())) {
          return isSinhala
              ? 'රිසිට්පත් අංකය "$rcptNo" දැනටමත් භාවිතා කර ඇත. කරුණාකර අංකය refresh කර නැවත උත්සාහ කරන්න.'
              : 'Receipt number "$rcptNo" has already been used. Please refresh receipt numbers and try again.';
        }
      }
    }

    return null;
  }

  static String _incrementReceiptNoStatic(String baseNo, int offset) {
    if (offset == 0) return baseNo;
    final m = RegExp(r'^(.*?)(\d+)$').firstMatch(baseNo);
    if (m == null) return '$baseNo$offset';
    final prefix = m.group(1) ?? '';
    final numStr = m.group(2) ?? '0';
    final nextNum = (int.tryParse(numStr) ?? 0) + offset;
    return '$prefix${nextNum.toString().padLeft(numStr.length, '0')}';
  }

  String _formatReceiptSubmitError(Object error) {
    final lower = error.toString().toLowerCase();
    final isNetworkIssue = error is TimeoutException ||
        error is http.ClientException ||
        lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection timed out') ||
        lower.contains('failed to fetch') ||
        lower.contains('xmlhttprequest error');

    if (isNetworkIssue) {
      return currentLanguage == 'si'
          ? 'සර්වර් එකට සම්බන්ධ වීමට නොහැකි විය (Internet / Signal නැත). බිල්පත සුරැකුණේ හෝ print වුණේ නැත. කරුණාකර signal පරීක්ෂා කර නැවත උත්සාහ කරන්න.'
          : 'Unable to connect to server (No Internet / Signal timeout). Receipt was NOT saved or printed. Please check signal and try again.';
    }

    final clean = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    return clean.isNotEmpty
        ? clean
        : (currentLanguage == 'si'
            ? 'බිල්පත සුරැකීම අසාර්ථක විය. නැවත උත්සාහ කරන්න.'
            : 'Failed to save receipt. Please try again.');
  }

  // Validation before proceeding to Review Screen (Step 3)
  String? validateDraftPayment() {
    if (!isAdmin && isDayEndFinalized) {
      return 'Day-end process has been completed for today. No further payments can be recorded.';
    }
    if (draftCustomer == null) {
      return 'Please select a customer.';
    }
    if (draftPaymentAmount <= 0) {
      return 'Please enter a valid payment amount greater than zero.';
    }
    if (draftManualReceiptNo.trim().isEmpty) {
      return 'Manual receipt number is mandatory.';
    }
    if (draftPaymentMethod == PaymentMethod.cheque) {
      final chqErr = validateMultiChequeDetails(
        currentChequeNumber: draftChequeNumber ?? '',
        currentChequeDate: draftChequeDate,
        totalPaymentAmount: draftPaymentAmount,
        extraCheques: draftExtraCheques,
        baseManualReceiptNo: draftManualReceiptNo,
        existingReceiptNos: _receipts.map((r) => r.manualReceiptNo),
        isSinhala: currentLanguage == 'si',
      );
      if (chqErr != null) return chqErr;
    } else if (!isReceiptNumberUnique(draftManualReceiptNo)) {
      return 'Manual receipt number "$draftManualReceiptNo" has already been used. Numbers must be unique and cannot be reused.';
    }
    return null; // Valid
  }

  String _incrementReceiptNo(String baseNo, int offset) => _incrementReceiptNoStatic(baseNo, offset);

  bool isReceiptNumberUnique(String receiptNo) {
    final cleanNo = receiptNo.trim().toUpperCase();
    return !_receipts.any((r) => r.manualReceiptNo.trim().toUpperCase() == cleanNo);
  }

  // Confirm and Generate Final Receipt (Section 2.2 Page 5)
  Future<Receipt> confirmAndGenerateReceipt() async {
    final validation = validateDraftPayment();
    if (validation != null) {
      throw Exception(validation);
    }

    // GPS validation — mandatory hardware GPS lock for field collectors; optional for Admin
    LocationData? loc;
    if (!isAdmin) {
      final gpsCheck = await LocationService.checkStatus();
      if (!gpsCheck.isReady) {
        if (!gpsCheck.isServiceEnabled) {
          throw Exception(
            'බිල්පතක් නිකුත් කිරීමට දුරකථනයේ GPS සක්‍රීය කර තිබීම අනිවාර්ය වේ. කරුණාකර ඔබගේ දුරකථනයේ GPS සක්‍රීය කරන්න. (Device GPS is OFF)',
          );
        } else {
          throw Exception(
            'බිල්පතක් නිකුත් කිරීමට App එකට Location අවසරය ලබා දිය යුතුය. කරුණාකර Location අවසරය ලබා දෙන්න. (Location permission required)',
          );
        }
      }

      loc = await LocationService.getCurrentLocation();
      if (!loc.isValid) {
        throw Exception(
          'වලංගු GPS සංඥාවක් ලබා ගැනීමට නොහැකි විය. කරුණාකර GPS සංඥා ලැබෙන ස්ථානයක සිට නැවත උත්සාහ කරන්න.',
        );
      }
    } else {
      // Admin account: GPS is optional. If available, capture it; otherwise graceful fallback
      try {
        if (LocationService.lastKnownLocation != null && LocationService.lastKnownLocation!.isValid) {
          loc = LocationService.lastKnownLocation;
        } else {
          loc = await LocationService.getCurrentLocation().timeout(const Duration(seconds: 2));
        }
      } catch (_) {
        loc = null;
      }
    }

    final effectiveLat = (loc != null && loc.isValid)
        ? loc.latitude
        : 6.927079;
    final effectiveLng = (loc != null && loc.isValid)
        ? loc.longitude
        : 79.861244;
    final effectiveLocationAddress = (loc != null && loc.address.isNotEmpty)
        ? loc.address
        : (draftCustomer?.address.isNotEmpty == true
            ? draftCustomer!.address
            : 'Admin Head Office / Field Operations');
    final effectiveBranch = (draftBranch != null && draftBranch!.trim().isNotEmpty)
        ? draftBranch!.trim()
        : (draftCustomer?.town.isNotEmpty == true
            ? draftCustomer!.town
            : 'Colombo');

    // Multi-Cheque Batch Mode: 1 combined printed receipt, N separate DB/AppInvoice receipts saved ATOMICALLY
    if (draftPaymentMethod == PaymentMethod.cheque && draftExtraCheques.isNotEmpty) {
      final extraSum = draftExtraCheques.fold<double>(0.0, (s, c) => s + c.amount);
      final firstAmt = draftPaymentAmount - extraSum;
      if (firstAmt <= 0.01) {
        throw Exception(
          currentLanguage == 'si'
              ? 'වත්මන් චෙක්පත සඳහා රු. 0.00 ට වැඩි වලංගු මුදලක් ඇතුළත් කරන්න.'
              : 'Please enter a valid amount (greater than Rs. 0.00) for the current cheque.',
        );
      }

      final cheques = <DraftChequeItem>[
        DraftChequeItem(
          bank: draftBank ?? '',
          branch: effectiveBranch,
          chequeNumber: draftChequeNumber ?? '',
          chequeDate: draftChequeDate,
          amount: firstAmt,
        ),
        ...draftExtraCheques,
      ];

      final selectedInvoices = draftInvoices.where((i) => i.isSelected && i.allocatedAmount > 0).toList();
      final runningRemaining = <String, double>{
        for (final inv in selectedInvoices) inv.invoiceNo: inv.outstandingBalance,
      };
      final createdReceipts = <Receipt>[];
      final payloads = <Map<String, dynamic>>[];

      for (int cIdx = 0; cIdx < cheques.length; cIdx++) {
        final chq = cheques[cIdx];
        if (chq.amount <= 0.01) {
          throw Exception('Cheque #${cIdx + 1} amount must be greater than Rs. 0.00.');
        }

        final rcptNo = _incrementReceiptNo(draftManualReceiptNo.trim(), cIdx);
        double remainingChequeAmt = chq.amount;
        final chqItems = <ReceiptInvoiceItem>[];

        for (int i = 0; i < selectedInvoices.length; i++) {
          final inv = selectedInvoices[i];
          final avail = runningRemaining[inv.invoiceNo] ?? 0.0;
          if (avail <= 0.01 && remainingChequeAmt <= 0.01) continue;

          final settle = remainingChequeAmt >= avail ? avail : remainingChequeAmt;
          if (settle > 0.001 || (i == selectedInvoices.length - 1 && remainingChequeAmt > 0.01)) {
            final newRem = (avail - settle).clamp(0.0, double.infinity);
            runningRemaining[inv.invoiceNo] = newRem;
            remainingChequeAmt = (remainingChequeAmt - settle).clamp(0.0, double.infinity);
            final double invExcess = (i == selectedInvoices.length - 1 && remainingChequeAmt > 0.01) ? remainingChequeAmt : 0.0;
            chqItems.add(ReceiptInvoiceItem(
              itemIndex: chqItems.length + 1,
              invoiceNo: inv.invoiceNo,
              invoiceDate: inv.invoiceDate,
              invoiceAmount: inv.totalAmount,
              amountSettled: settle,
              remainingBalance: newRem,
              excessAmount: invExcess,
            ));
          }
        }

        final r = Receipt(
          manualReceiptNo: rcptNo,
          customerCode: draftCustomer!.code,
          customerName: draftCustomer!.name,
          customerAddress: draftCustomer!.address,
          customerPhone: draftCustomer!.phone,
          paymentMethod: PaymentMethod.cheque,
          bank: chq.bank.isNotEmpty ? chq.bank : draftBank,
          branch: chq.branch.isNotEmpty ? chq.branch : effectiveBranch,
          chequeNumber: chq.chequeNumber,
          chequeDate: chq.chequeDate,
          totalAmount: chq.amount,
          allocatedInvoices: chqItems,
          comments: draftComments.trim(),
          isAdvancePayment: chqItems.isEmpty,
          collectorId: collectorId,
          collectorName: collectorName,
          latitude: effectiveLat,
          longitude: effectiveLng,
          locationAddress: effectiveLocationAddress,
          createdAt: DateTime.now(),
          syncStatus: SyncStatus.synced,
        );

        createdReceipts.add(r);
        payloads.add({
          'manualReceiptNo': r.manualReceiptNo,
          'customerCode': r.customerCode,
          'customerName': r.customerName,
          'customerAddress': r.customerAddress,
          'customerPhone': r.customerPhone,
          'paymentMethod': 'CHEQUE',
          'bank': r.bank,
          'branch': r.branch,
          'chequeNumber': r.chequeNumber,
          'chequeDate': r.chequeDate?.toIso8601String(),
          'totalAmount': r.totalAmount,
          'comments': r.comments,
          'collectorId': r.collectorId,
          'collectorName': r.collectorName,
          'latitude': r.latitude,
          'longitude': r.longitude,
          'locationAddress': r.locationAddress,
          'allocatedInvoices': r.allocatedInvoices.map((e) => e.toJson()).toList(),
        });
      }

      // Send ONE atomic batch request BEFORE mutating local state or allowing print!
      bool serverRejected = false;
      try {
        final response = await http
            .post(
              Uri.parse('$apiBaseUrl/receipts/batch'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'receipts': payloads}),
            )
            .timeout(const Duration(seconds: 30));

        Map<String, dynamic>? body;
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic>) body = decoded;
        } catch (_) {}

        if (response.statusCode != 200 || body?['success'] != true) {
          serverRejected = true;
          final errMsg = body?['error']?.toString() ??
              body?['message']?.toString() ??
              'Server rejected batch receipts (HTTP ${response.statusCode}).';
          final errLower = errMsg.toLowerCase();
          if (errLower.contains('already used') || errLower.contains('unique')) {
            fetchRealtimeReceipts();
            fetchNextSuggestedReceiptNo();
          }
          throw Exception(errMsg);
        }
      } catch (e) {
        debugPrint('[Batch API Post Failed]: $e');
        if (serverRejected) rethrow;
        throw Exception(_formatReceiptSubmitError(e));
      }

      // ONLY AFTER server confirms atomic commit: update local state & allow printing
      final combined = Receipt(
        manualReceiptNo: createdReceipts.first.manualReceiptNo,
        customerCode: draftCustomer!.code,
        customerName: draftCustomer!.name,
        customerAddress: draftCustomer!.address,
        customerPhone: draftCustomer!.phone,
        paymentMethod: PaymentMethod.cheque,
        bank: draftBank,
        branch: effectiveBranch,
        chequeNumber: draftChequeNumber,
        chequeDate: draftChequeDate,
        totalAmount: draftPaymentAmount,
        allocatedInvoices: selectedInvoices.asMap().entries.map((e) {
          final inv = e.value;
          return ReceiptInvoiceItem(
            itemIndex: e.key + 1,
            invoiceNo: inv.invoiceNo,
            invoiceDate: inv.invoiceDate,
            invoiceAmount: inv.totalAmount,
            amountSettled: inv.allocatedAmount,
            remainingBalance: (inv.outstandingBalance - inv.allocatedAmount).clamp(0.0, double.infinity),
          );
        }).toList(),
        comments: draftComments.trim(),
        isAdvancePayment: selectedInvoices.isEmpty,
        collectorId: collectorId,
        collectorName: collectorName,
        latitude: effectiveLat,
        longitude: effectiveLng,
        locationAddress: effectiveLocationAddress,
        createdAt: DateTime.now(),
        syncStatus: SyncStatus.synced,
        groupedReceipts: createdReceipts,
      );

      for (final inv in selectedInvoices) {
        final originalList = _customerInvoicesMap[draftCustomer!.code] ?? [];
        final match = originalList.where((element) => element.invoiceNo == inv.invoiceNo);
        if (match.isNotEmpty) {
          final masterInv = match.first;
          masterInv.outstandingBalance -= inv.allocatedAmount;
          if (masterInv.outstandingBalance < 0.01) masterInv.outstandingBalance = 0.0;
        }
      }

      for (final r in createdReceipts) {
        _receipts.insert(0, r);
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}-${r.manualReceiptNo}',
          action: 'CREATE_RECEIPT',
          referenceNo: r.manualReceiptNo,
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Created cheque receipt for ${r.customerName} - Rs. ${r.totalAmount} (Chq: ${r.chequeNumber ?? ""})',
          timestamp: DateTime.now(),
        ));
      }

      draftExtraCheques.clear();

      try {
        await SmsService.sendCustomerPaymentSms(combined);
      } catch (smsErr) {
        debugPrint('[SMS Notification Warning]: $smsErr');
      }

      fetchRealtimeReceipts();
      notifyListeners();
      return combined;
    }

    // Prepare allocated invoice items (do NOT mutate local master data until server confirms!)
    final selectedInvoices = draftInvoices.where((i) => i.isSelected && i.allocatedAmount > 0).toList();
    final items = <ReceiptInvoiceItem>[];
    final totalAllocated = selectedInvoices.fold<double>(0.0, (sum, i) => sum + i.allocatedAmount);
    final overallExcess = (draftPaymentAmount - totalAllocated) > 0.01 ? (draftPaymentAmount - totalAllocated) : 0.0;

    for (int i = 0; i < selectedInvoices.length; i++) {
      final inv = selectedInvoices[i];
      final double invExcess = (i == selectedInvoices.length - 1 && overallExcess > 0.01) ? overallExcess : 0.0;
      items.add(ReceiptInvoiceItem(
        itemIndex: i + 1,
        invoiceNo: inv.invoiceNo,
        invoiceDate: inv.invoiceDate,
        invoiceAmount: inv.totalAmount,
        amountSettled: inv.allocatedAmount,
        remainingBalance: (inv.outstandingBalance - inv.allocatedAmount).clamp(0.0, double.infinity),
        excessAmount: invExcess,
      ));
    }

    final newReceipt = Receipt(
      manualReceiptNo: draftManualReceiptNo.trim(),
      customerCode: draftCustomer!.code,
      customerName: draftCustomer!.name,
      customerAddress: draftCustomer!.address,
      customerPhone: draftCustomer!.phone,
      paymentMethod: draftPaymentMethod,
      bank: draftBank,
      branch: effectiveBranch,
      chequeNumber: draftChequeNumber,
      chequeDate: draftChequeDate,
      totalAmount: draftPaymentAmount,
      allocatedInvoices: items,
      comments: draftComments.trim(),
      isAdvancePayment: items.isEmpty,
      collectorId: collectorId,
      collectorName: collectorName,
      latitude: effectiveLat,
      longitude: effectiveLng,
      locationAddress: effectiveLocationAddress,
      createdAt: DateTime.now(),
      syncStatus: SyncStatus.synced,
    );

    // Realtime API Post to JayPharmaApp & Main ERP BEFORE mutating local state or allowing print!
    bool serverRejected = false;
    try {
      final payload = {
        'manualReceiptNo': newReceipt.manualReceiptNo,
        'customerCode': newReceipt.customerCode,
        'customerName': newReceipt.customerName,
        'customerAddress': newReceipt.customerAddress,
        'customerPhone': newReceipt.customerPhone,
        'paymentMethod': newReceipt.paymentMethod.name.toUpperCase(),
        'bank': newReceipt.bank,
        'branch': newReceipt.branch,
        'chequeNumber': newReceipt.chequeNumber,
        'chequeDate': newReceipt.chequeDate?.toIso8601String(),
        'totalAmount': newReceipt.totalAmount,
        'comments': newReceipt.comments,
        'collectorId': newReceipt.collectorId,
        'collectorName': newReceipt.collectorName,
        'latitude': newReceipt.latitude,
        'longitude': newReceipt.longitude,
        'locationAddress': newReceipt.locationAddress,
        'allocatedInvoices': items.map((i) => {
          'invoiceNo': i.invoiceNo,
          'invoiceDate': i.invoiceDate.toIso8601String(),
          'invoiceAmount': i.invoiceAmount,
          'amountSettled': i.amountSettled,
          'remainingBalance': i.remainingBalance,
          'excessAmount': i.excessAmount,
          'exAmount': i.excessAmount,
        }).toList(),
      };

      final response = await http
          .post(
            Uri.parse('$apiBaseUrl/receipts'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      Map<String, dynamic>? body;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) body = decoded;
      } catch (_) {}

      if (response.statusCode != 200 || body?['success'] != true) {
        serverRejected = true;
        final errMsg = body?['error']?.toString() ??
            body?['message']?.toString() ??
            'Server error ${response.statusCode}';
        final errLower = errMsg.toLowerCase();
        if (errLower.contains('already used') || errLower.contains('unique')) {
          fetchRealtimeReceipts();
          fetchNextSuggestedReceiptNo();
        }
        throw Exception(errMsg);
      }
    } catch (e) {
      debugPrint('[API Post Failed]: $e');
      if (serverRejected) rethrow;
      throw Exception(_formatReceiptSubmitError(e));
    }

    // ONLY AFTER server confirms save: update local master data, receipts, and audit log
    for (final inv in selectedInvoices) {
      final originalList = _customerInvoicesMap[draftCustomer!.code] ?? [];
      final match = originalList.where((element) => element.invoiceNo == inv.invoiceNo);
      if (match.isNotEmpty) {
        final masterInv = match.first;
        masterInv.outstandingBalance -= inv.allocatedAmount;
        if (masterInv.outstandingBalance < 0.01) masterInv.outstandingBalance = 0.0;
      }
    }

    _receipts.insert(0, newReceipt);
    _auditLogs.insert(0, AuditLog(
      id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
      action: 'CREATE_RECEIPT',
      referenceNo: newReceipt.manualReceiptNo,
      collectorId: collectorId,
      collectorName: collectorName,
      details: 'Created receipt for ${newReceipt.customerName} - Rs. ${newReceipt.totalAmount} (${newReceipt.paymentMethodDisplay})',
      timestamp: DateTime.now(),
    ));

    try {
      await SmsService.sendCustomerPaymentSms(newReceipt);
    } catch (smsErr) {
      debugPrint('[SMS Notification Warning]: $smsErr');
    }

    // Refresh live receipts
    fetchRealtimeReceipts();

    notifyListeners();
    return newReceipt;
  }

  // --- Controlled Reprint with Supervisor Approval ---
  bool recordAuthorizedReprint({
    required String receiptNo,
    required String approvedBy,
    required String reason,
  }) {
    final index = _receipts.indexWhere((r) => r.manualReceiptNo == receiptNo);
    if (index == -1) return false;

    final receipt = _receipts[index];
    receipt.reprintCount += 1;
    receipt.reprintHistory.add(ReprintRecord(
      timestamp: DateTime.now(),
      collectorId: collectorId,
      otpUsed: 'SUP:$approvedBy',
      reason: reason,
    ));

    _auditLogs.insert(0, AuditLog(
      id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
      action: 'REPRINT_RECEIPT',
      referenceNo: receiptNo,
      collectorId: collectorId,
      collectorName: collectorName,
      details: 'Reprinted receipt #$receiptNo (Approved by $approvedBy). Reason: $reason',
      timestamp: DateTime.now(),
    ));

    notifyListeners();
    return true;
  }

  Future<Map<String, dynamic>> requestReprintApproval({
    required Receipt receipt,
    required String copyMode,
    required String reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/receipts/reprint-requests'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'collectorId': currentUser.collectorId,
          'receiptNo': receipt.manualReceiptNo,
          'customerName': receipt.customerName,
          'receiptAmount': receipt.totalAmount,
          'copyMode': copyMode,
          'reason': reason,
        }),
      ).timeout(const Duration(seconds: 8));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) return data;
      return {'success': false, 'error': data['error'] ?? 'Request failed'};
    } catch (e) {
      debugPrint('[requestReprintApproval Error]: $e');
      return {'success': false, 'error': 'Network error: $e'};
    }
  }

  Future<Map<String, dynamic>> checkReprintRequestStatus(int requestId) async {
    try {
      final response = await http.get(
        Uri.parse('$apiBaseUrl/receipts/reprint-requests/status/$requestId'),
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[checkReprintRequestStatus Error]: $e');
    }
    return {'status': 'PENDING', 'isApproved': false, 'isRejected': false};
  }

  Future<void> consumeReprintApproval(int requestId) async {
    try {
      await http.post(
        Uri.parse('$apiBaseUrl/receipts/reprint-requests/$requestId/consume'),
      ).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<bool> approveReprintRequest(int requestId) async {
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/receipts/reprint-requests/$requestId/approve'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'approverId': currentUser.fullName.isNotEmpty ? currentUser.fullName : currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        pendingReprintRequests.removeWhere((r) => r.id == requestId);
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'REPRINT_REQUEST_APPROVED',
          referenceNo: 'REP-$requestId',
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Approved receipt reprint request #$requestId',
          timestamp: DateTime.now(),
        ));
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[approveReprintRequest Error]: $e');
    }
    return false;
  }

  Future<bool> rejectReprintRequest(int requestId) async {
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/receipts/reprint-requests/$requestId/reject'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'approverId': currentUser.fullName.isNotEmpty ? currentUser.fullName : currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        pendingReprintRequests.removeWhere((r) => r.id == requestId);
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[rejectReprintRequest Error]: $e');
    }
    return false;
  }

  // --- Day-End Calculation & Submission (Section 3) ---
  DayEndSummary calculateDayEndSummary(DateTime targetDate) {
    final startOfDay = DateTime(targetDate.year, targetDate.month, targetDate.day);
    final endOfDay = DateTime(targetDate.year, targetDate.month, targetDate.day, 23, 59, 59);

    final dayReceipts = _receipts.where((r) {
      if (r.isCancelled) return false;
      if (r.createdAt.isBefore(startOfDay) || r.createdAt.isAfter(endOfDay)) return false;

      // Normal collectors can ONLY calculate day-end for their own collections
      if (!isAdmin) {
        final myId = collectorId.trim().toLowerCase();
        final myUsername = currentUser.username.trim().toLowerCase();
        final rId = r.collectorId.trim().toLowerCase();
        return rId == myId || rId == myUsername;
      }

      // Filter by user's assigned locations (if ALL locations assigned, display all payments)
      if (currentUser.hasAllLocations) {
        return true;
      }
      return currentUser.canAccessCustomer(
        code: r.customerCode,
        name: r.customerName,
        address: r.customerAddress,
      );
    }).toList();

    double totalCash = 0.0;
    double totalCheque = 0.0;
    final List<ChequeSummaryItem> cheques = [];

    for (final r in dayReceipts) {
      if (r.paymentMethod == PaymentMethod.cash) {
        totalCash += r.totalAmount;
      } else {
        totalCheque += r.totalAmount;
        cheques.add(ChequeSummaryItem(
          chequeNumber: r.chequeNumber ?? 'N/A',
          bank: r.bank ?? 'N/A',
          customerCode: r.customerCode,
          customerName: r.customerName,
          amount: r.totalAmount,
          chequeDate: r.chequeDate ?? r.createdAt,
        ));
      }
    }

    return DayEndSummary(
      date: targetDate,
      collectorId: collectorId,
      collectorName: collectorName,
      totalCash: totalCash,
      totalCheque: totalCheque,
      chequesList: cheques,
      totalIncome: totalCash + totalCheque,
      totalReceiptsCount: dayReceipts.length,
      isFinalized: isDayEndFinalized,
      finalizedAt: dayEndFinalizedAt,
    );
  }

  // Check if Day-End was previously finalized or if today is a New Day requiring OTP
  // Only applies to Collector accounts (Admin, Supervisor, and Office bypass Day-Start lock)
  Future<void> checkDayEndStatus({bool forceServer = false}) async {
    if (!currentUser.isCollector) {
      isDayEndFinalized = false;
      dayEndFinalizedAt = null;
      dayStartLockReason = null;
      notifyListeners();
      if (currentUser.isAdmin || currentUser.isSupervisor) {
        startManagerAccessPolling();
      }
      return;
    }

    isCheckingDayEndStatus = true;
    try {
      final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final prefs = await SharedPreferences.getInstance();

      // 1. First check local storage
      final lastUnlockedDay = prefs.getString('last_unlocked_day_${currentUser.collectorId}');
      final localFinalized = prefs.getBool('day_end_finalized_${currentUser.collectorId}') ?? false;
      final localFinalizedAtStr = prefs.getString('day_end_finalized_at_${currentUser.collectorId}');

      // If local cache indicates finalized today, or today is a new day that hasn't been unlocked yet
      if (localFinalized || (lastUnlockedDay != null && lastUnlockedDay != todayStr)) {
        isDayEndFinalized = true;
        dayStartLockReason = (localFinalized && lastUnlockedDay == todayStr) ? 'DAY_END_FINALIZED' : 'NEW_DAY';
        if (localFinalizedAtStr != null) {
          dayEndFinalizedAt = DateTime.tryParse(localFinalizedAtStr) ?? DateTime.now();
        }
        notifyListeners();
      }

      // 2. Query backend API status
      final response = await http.get(
        Uri.parse('$apiBaseUrl/dayend/status/${currentUser.collectorId}'),
      ).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final bool serverFinalized = (data['isFinalized'] == true || data['isLocked'] == true);
        isDayEndFinalized = serverFinalized;
        dayStartLockReason = data['lockReason']?.toString();

        if (data['finalizedAt'] != null) {
          dayEndFinalizedAt = DateTime.tryParse(data['finalizedAt'].toString()) ?? DateTime.now();
        } else if (!serverFinalized) {
          dayEndFinalizedAt = null;
        }

        // Update local cache
        await prefs.setBool('day_end_finalized_${currentUser.collectorId}', serverFinalized);
        if (serverFinalized) {
          if (dayEndFinalizedAt != null) {
            await prefs.setString('day_end_finalized_at_${currentUser.collectorId}', dayEndFinalizedAt!.toIso8601String());
          }
        } else {
          // Authorized for today
          await prefs.setString('last_unlocked_day_${currentUser.collectorId}', todayStr);
          await prefs.remove('day_end_finalized_at_${currentUser.collectorId}');
        }
      }
    } catch (e) {
      debugPrint('[checkDayEndStatus Error]: $e');
    } finally {
      isCheckingDayEndStatus = false;
      notifyListeners();
    }
  }

  // Finalize Day-End: locks payment recording and freezes app for this user
  Future<void> finalizeDayEndSummary(String notes) async {
    stopAccessStatusPolling();
    isDayEndFinalized = true;
    dayStartLockReason = 'DAY_END_FINALIZED';
    dayEndFinalizedAt = DateTime.now();
    isWaitingForManagerApproval = false;
    accessRequestStatus = null;
    activeAccessRequestId = null;
    dayStartError = null;

    final summary = calculateDayEndSummary(dayEndFinalizedAt!);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('day_end_finalized_${currentUser.collectorId}', true);
      await prefs.setString('day_end_finalized_at_${currentUser.collectorId}', dayEndFinalizedAt!.toIso8601String());
    } catch (_) {}

    _auditLogs.insert(0, AuditLog(
      id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
      action: 'DAY_END_FINALIZED',
      referenceNo: 'DAY-END-${dayEndFinalizedAt!.millisecondsSinceEpoch}',
      collectorId: collectorId,
      collectorName: collectorName,
      details: 'Finalized Day-End reconciliation. Cashier notes: $notes. Payment collection locked.',
      timestamp: DateTime.now(),
    ));

    notifyListeners();

    // Call backend API to record finalized status in SQL Server
    try {
      await http.post(
        Uri.parse('$apiBaseUrl/dayend/finalize'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'date': dayEndFinalizedAt!.toIso8601String(),
          'collectorId': currentUser.collectorId,
          'collectorName': currentUser.fullName,
          'totalCash': summary.totalCash,
          'totalCheque': summary.totalCheque,
          'totalIncome': summary.totalIncome,
          'totalReceiptsCount': summary.totalReceiptsCount,
          'cashierNotes': notes,
        }),
      ).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('[finalizeDayEndSummary Backend Error]: $e');
    }
  }

  // Common local unlock helper
  Future<void> _unlockDaySessionLocally([String method = 'Supervisor / Manager Approval']) async {
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    isDayEndFinalized = false;
    dayEndFinalizedAt = null;
    dayStartLockReason = null;
    dayStartError = null;
    isWaitingForManagerApproval = false;
    accessRequestStatus = 'APPROVED';
    activeAccessRequestId = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_unlocked_day_${currentUser.collectorId}', todayStr);
    await prefs.setBool('day_end_finalized_${currentUser.collectorId}', false);
    await prefs.remove('day_end_finalized_at_${currentUser.collectorId}');

    _auditLogs.insert(0, AuditLog(
      id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
      action: 'DAY_START_AUTHORIZED',
      referenceNo: 'DAY-START-${DateTime.now().millisecondsSinceEpoch}',
      collectorId: collectorId,
      collectorName: collectorName,
      details: 'Day started and unlocked via $method.',
      timestamp: DateTime.now(),
    ));
  }

  // --- Day-Start Manager Access Request Methods ---

  // Request access from assigned Supervisor/Manager (NEVER auto-unlocks; always waits for explicit approval)
  Future<bool> requestDayStartAccess() async {
    isRequestingManagerApproval = true;
    dayStartError = null;
    notifyListeners();

    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/dayend/request-access'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'collectorId': currentUser.collectorId,
          'reason': 'Day Start Authorization',
        }),
      ).timeout(const Duration(seconds: 8));

      isRequestingManagerApproval = false;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        accessRequestManagerName = data['managerName']?.toString() ?? currentUser.managerName ?? 'Management';
        accessRequestStatus = 'PENDING';
        accessRequestSentAt = DateTime.now();
        activeAccessRequestId = data['requestId'] is int
            ? data['requestId'] as int
            : int.tryParse(data['requestId']?.toString() ?? '');
        isWaitingForManagerApproval = true;
        notifyListeners();
        startAccessStatusPolling();
        return true;
      } else {
        dayStartError = 'Failed to submit access request to manager.';
        notifyListeners();
        return false;
      }
    } catch (e) {
      isRequestingManagerApproval = false;
      dayStartError = 'Error submitting access request: $e';
      notifyListeners();
      return false;
    }
  }

  // Poll / check status of access request for collector
  Future<bool> checkAccessRequestStatus() async {
    try {
      final reqParam = activeAccessRequestId != null ? '?requestId=$activeAccessRequestId' : '';
      final response = await http.get(
        Uri.parse('$apiBaseUrl/dayend/access-requests/status/${currentUser.collectorId}$reqParam'),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final bool isApproved = data['isApproved'] == true;
        final String status = (data['status']?.toString() ?? 'NONE').toUpperCase();
        final int? reqId = data['requestId'] is int
            ? data['requestId'] as int
            : int.tryParse(data['requestId']?.toString() ?? '');
        accessRequestStatus = status;

        if (data['managerName'] != null) {
          accessRequestManagerName = data['managerName'].toString();
        }

        if (status == 'PENDING') {
          isWaitingForManagerApproval = true;
          startAccessStatusPolling();
          notifyListeners();
        } else if (isApproved &&
            status == 'APPROVED' &&
            (activeAccessRequestId == null || reqId == activeAccessRequestId)) {
          stopAccessStatusPolling();
          if (reqId != null) {
            try {
              await http
                  .post(Uri.parse('$apiBaseUrl/dayend/access-requests/$reqId/consume'))
                  .timeout(const Duration(seconds: 4));
            } catch (_) {}
          }
          isWaitingForManagerApproval = false;
          accessRequestStatus = 'APPROVED';
          await _unlockDaySessionLocally('Supervisor / Manager Approval');
          notifyListeners();
          return true;
        } else if (status == 'REJECTED') {
          stopAccessStatusPolling();
          isWaitingForManagerApproval = false;
          activeAccessRequestId = null;
          accessRequestStatus = 'REJECTED';
          dayStartError = 'Your access request was rejected by Management.';
          notifyListeners();
          return false;
        } else if (status == 'EXPIRED' || status == 'CONSUMED' || status == 'NONE') {
          stopAccessStatusPolling();
          isWaitingForManagerApproval = false;
          activeAccessRequestId = null;
          notifyListeners();
          return false;
        }
      }
    } catch (e) {
      debugPrint('[checkAccessRequestStatus Error]: $e');
    }
    return false;
  }

  void startAccessStatusPolling() {
    _accessStatusPollingTimer?.cancel();
    _accessStatusPollingTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (isDayEndFinalized && isWaitingForManagerApproval) {
        checkAccessRequestStatus();
      } else {
        stopAccessStatusPolling();
      }
    });
  }

  void stopAccessStatusPolling() {
    _accessStatusPollingTimer?.cancel();
    _accessStatusPollingTimer = null;
  }

  // Fetch pending access & reprint requests for Manager / Supervisor / Admin
  Future<void> fetchPendingAccessRequests() async {
    if (!isManager && !isAdmin && !isSupervisor) return;

    isLoadingAccessRequests = true;
    notifyListeners();

    final queryParam = isAdmin ? '' : '?managerId=${Uri.encodeComponent(currentUser.collectorId)}';
    try {
      final response = await http.get(
        Uri.parse('$apiBaseUrl/dayend/access-requests$queryParam'),
      ).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(response.body);
        pendingAccessRequests = list.map((e) => CollectorAccessRequest.fromJson(e)).toList();
      }
    } catch (e) {
      debugPrint('[fetchPendingAccessRequests Error]: $e');
    }

    try {
      final repRes = await http.get(
        Uri.parse('$apiBaseUrl/receipts/reprint-requests$queryParam'),
      ).timeout(const Duration(seconds: 6));

      if (repRes.statusCode == 200) {
        final List<dynamic> repList = jsonDecode(repRes.body);
        pendingReprintRequests = repList.map((e) => ReceiptReprintRequest.fromJson(e)).toList();
      }
    } catch (e) {
      debugPrint('[fetchPendingReprintRequests Error]: $e');
    }

    try {
      final stmtRes = await http.get(
        Uri.parse('$apiBaseUrl/customers/statement-requests$queryParam'),
      ).timeout(const Duration(seconds: 6));

      if (stmtRes.statusCode == 200) {
        final List<dynamic> stmtList = jsonDecode(stmtRes.body);
        pendingStatementRequests = stmtList.map((e) => StatementPrintRequest.fromJson(e)).toList();
      }
    } catch (e) {
      debugPrint('[fetchPendingStatementRequests Error]: $e');
    }

    isLoadingAccessRequests = false;
    notifyListeners();
  }

  void startManagerAccessPolling() {
    _managerAccessPollingTimer?.cancel();
    if (!isManager && !isAdmin && !isSupervisor) return;
    fetchPendingAccessRequests();
    _managerAccessPollingTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (isManager || isAdmin || isSupervisor) {
        fetchPendingAccessRequests();
      } else {
        stopManagerAccessPolling();
      }
    });
  }

  void stopManagerAccessPolling() {
    _managerAccessPollingTimer?.cancel();
    _managerAccessPollingTimer = null;
  }

  // Manager approves collector access request
  Future<bool> approveCollectorAccessRequest(int requestId) async {
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/dayend/access-requests/$requestId/approve'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'approverId': currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        pendingAccessRequests.removeWhere((r) => r.id == requestId);
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'ACCESS_REQUEST_APPROVED',
          referenceNo: 'REQ-$requestId',
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Approved collector day-start access request #$requestId',
          timestamp: DateTime.now(),
        ));
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[approveCollectorAccessRequest Error]: $e');
    }
    return false;
  }

  // Manager rejects collector access request
  Future<bool> rejectCollectorAccessRequest(int requestId) async {
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/dayend/access-requests/$requestId/reject'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'approverId': currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        pendingAccessRequests.removeWhere((r) => r.id == requestId);
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[rejectCollectorAccessRequest Error]: $e');
    }
    return false;
  }

  // Manual unlock for admin/testing
  Future<void> unlockDayEndForTesting() async {
    isDayEndFinalized = false;
    dayEndFinalizedAt = null;
    dayStartError = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('day_end_finalized_${currentUser.collectorId}');
      await prefs.remove('day_end_finalized_at_${currentUser.collectorId}');
      await http.post(
        Uri.parse('$apiBaseUrl/dayend/start'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'collectorId': currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 6));
    } catch (_) {}
    notifyListeners();
  }

  // --- Offline Sync Action ---
  Future<void> syncData() async {
    isSyncing = true;
    notifyListeners();

    await Future.delayed(const Duration(seconds: 2));

    lastSyncTime = DateTime.now();
    pendingSyncCount = 0;
    isSyncing = false;

    _auditLogs.insert(0, AuditLog(
      id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
      action: 'SYNC',
      referenceNo: 'SYNC-${lastSyncTime.millisecondsSinceEpoch}',
      collectorId: collectorId,
      collectorName: collectorName,
      details: 'Offline synchronization completed with SQL Server database.',
      timestamp: DateTime.now(),
    ));

    notifyListeners();
  }

  // --- Supervisor Approval for Customer Statement Print (Replaces OTP) ---
  Future<Map<String, dynamic>> requestStatementApproval({
    required Customer customer,
    required String reason,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/customers/statement-requests'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'collectorId': currentUser.collectorId,
          'customerCode': customer.code,
          'customerName': customer.name,
          'reason': reason,
        }),
      ).timeout(const Duration(seconds: 8));
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode == 200) return data;
      return {'success': false, 'error': data['error'] ?? 'Request failed'};
    } catch (e) {
      debugPrint('[requestStatementApproval Error]: $e');
      return {'success': false, 'error': 'Network error: $e'};
    }
  }

  Future<Map<String, dynamic>> checkStatementRequestStatus(int requestId) async {
    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/customers/statement-requests/status/$requestId'),
      ).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[checkStatementRequestStatus Error]: $e');
    }
    return {'status': 'PENDING', 'isApproved': false, 'isRejected': false};
  }

  Future<void> consumeStatementApproval(int requestId) async {
    try {
      await http.post(
        Uri.parse('$apiBaseUrl/customers/statement-requests/$requestId/consume'),
      ).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<bool> approveStatementRequest(int requestId) async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/customers/statement-requests/$requestId/approve'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'approverId': currentUser.fullName.isNotEmpty ? currentUser.fullName : currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        pendingStatementRequests.removeWhere((r) => r.id == requestId);
        _auditLogs.insert(0, AuditLog(
          id: 'AUD-${DateTime.now().millisecondsSinceEpoch}',
          action: 'STATEMENT_REQUEST_APPROVED',
          referenceNo: 'STMT-$requestId',
          collectorId: collectorId,
          collectorName: collectorName,
          details: 'Approved customer statement print request #$requestId',
          timestamp: DateTime.now(),
        ));
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[approveStatementRequest Error]: $e');
    }
    return false;
  }

  Future<bool> rejectStatementRequest(int requestId) async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/customers/statement-requests/$requestId/reject'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'approverId': currentUser.fullName.isNotEmpty ? currentUser.fullName : currentUser.collectorId,
        }),
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        pendingStatementRequests.removeWhere((r) => r.id == requestId);
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[rejectStatementRequest Error]: $e');
    }
    return false;
  }
}
