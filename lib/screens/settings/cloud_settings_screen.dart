import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';

class CloudSettingsScreen extends StatefulWidget {
  const CloudSettingsScreen({super.key});

  @override
  State<CloudSettingsScreen> createState() => _CloudSettingsScreenState();
}

class _CloudSettingsScreenState extends State<CloudSettingsScreen> {
  final _emailController = TextEditingController();
  final _folderIdController = TextEditingController();
  final _clientIdController = TextEditingController();
  final _clientSecretController = TextEditingController();
  final _appsScriptUrlController = TextEditingController();
  final _serviceAccountController = TextEditingController();

  String _authMode = 'OAUTH2'; // 'OAUTH2', 'APPS_SCRIPT', 'SERVICE_ACCOUNT'
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isTesting = false;
  bool _isConnected = false;
  bool _hasClientSecret = false;
  bool _hasRefreshToken = false;
  bool _hasServiceAccountJson = false;
  bool _obscureSecret = true;
  String? _lastError;
  String? _statusMessage;

  static const String _appsScriptTemplate = r'''function doPost(e) {
  try {
    var data = JSON.parse(e.postData.contents);
    if (data.action === "ping") {
      return ContentService.createTextOutput(JSON.stringify({ success: true, message: "Connected" }))
        .setMimeType(ContentService.MimeType.JSON);
    }
    if (data.action === "download") {
      var dlFile = DriveApp.getFileById(data.fileId);
      var dlBlob = dlFile.getBlob();
      return ContentService.createTextOutput(JSON.stringify({
        success: true,
        fileName: dlFile.getName(),
        mimeType: dlBlob.getContentType(),
        fileBase64: Utilities.base64Encode(dlBlob.getBytes())
      })).setMimeType(ContentService.MimeType.JSON);
    }
    var folder = (data.folderId && data.folderId.trim() !== "")
      ? DriveApp.getFolderById(data.folderId.trim())
      : DriveApp.getRootFolder();
    var bytes = Utilities.base64Decode(data.fileBase64);
    var blob = Utilities.newBlob(bytes, data.mimeType || "application/pdf", data.fileName);
    var file = folder.createFile(blob);
    return ContentService.createTextOutput(JSON.stringify({
      success: true,
      fileId: file.getId(),
      fileName: file.getName(),
      webViewLink: file.getUrl()
    })).setMimeType(ContentService.MimeType.JSON);
  } catch (err) {
    return ContentService.createTextOutput(JSON.stringify({
      success: false,
      error: err.toString()
    })).setMimeType(ContentService.MimeType.JSON);
  }
}''';

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _folderIdController.dispose();
    _clientIdController.dispose();
    _clientSecretController.dispose();
    _appsScriptUrlController.dispose();
    _serviceAccountController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final appState = Provider.of<AppState>(context, listen: false);
    setState(() => _isLoading = true);
    try {
      final res = await http
          .get(Uri.parse('${appState.apiBaseUrl}/cloud/settings'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body);
        setState(() {
          _authMode = (data['authMode']?.toString() ?? 'OAUTH2').toUpperCase();
          _emailController.text = data['accountEmail']?.toString() ?? '';
          _folderIdController.text = data['driveFolderId']?.toString() ?? '';
          _clientIdController.text = data['clientId']?.toString() ?? '';
          _appsScriptUrlController.text = data['appsScriptUrl']?.toString() ?? '';
          _hasClientSecret = data['hasClientSecret'] == true;
          _hasRefreshToken = data['hasRefreshToken'] == true;
          _hasServiceAccountJson = data['hasServiceAccountJson'] == true;
          _isConnected = data['isConnected'] == true;
          _lastError = data['lastError']?.toString();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _lastError = 'Failed to load settings: $e');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<bool> _saveSettings({bool silent = false}) async {
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';

    setState(() {
      _isSaving = true;
      _statusMessage = null;
      _lastError = null;
    });

    try {
      final res = await http
          .post(
            Uri.parse('${appState.apiBaseUrl}/cloud/settings'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'authMode': _authMode,
              'accountEmail': _emailController.text.trim(),
              'driveFolderId': _folderIdController.text.trim(),
              'clientId': _clientIdController.text.trim(),
              'clientSecret': _clientSecretController.text.trim(),
              'appsScriptUrl': _appsScriptUrlController.text.trim(),
              'serviceAccountJson': _serviceAccountController.text.trim(),
            }),
          )
          .timeout(const Duration(seconds: 10));

      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        await _loadSettings();
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isSi ? 'Cloud Settings සාර්ථකව සුරැකිණි!' : 'Cloud Settings saved successfully!',
              ),
              backgroundColor: const Color(0xFF16A34A),
            ),
          );
        }
        return true;
      } else {
        setState(() => _lastError = body['error']?.toString() ?? 'Failed to save settings.');
        return false;
      }
    } catch (e) {
      setState(() => _lastError = 'Error saving settings: $e');
      return false;
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _connectGoogleOAuth() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';

    final saved = await _saveSettings(silent: true);
    if (!saved) return;

    try {
      final res = await http
          .get(Uri.parse('${appState.apiBaseUrl}/cloud/oauth/url'))
          .timeout(const Duration(seconds: 8));
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['authUrl'] != null) {
        final uri = Uri.parse(body['authUrl'].toString());
        final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!launched && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(isSi ? 'Google Login පිටුව විවෘත කළ නොහැක.' : 'Could not open Google Sign-In URL.'),
              backgroundColor: AppTheme.dangerRed,
            ),
          );
        } else if (mounted) {
          setState(() {
            _statusMessage = isSi
                ? 'Google Login සම්පූර්ණ කර පසුව පහළ "Refresh / Test Connection" ඔබන්න. (Callback URL: ${body['callbackUrl']})'
                : 'Complete Google Sign-In in the browser window, then tap "Test Connection". (Redirect URI: ${body['callbackUrl']})';
          });
        }
      } else {
        setState(() => _lastError = body['error']?.toString() ?? 'Could not initialize OAuth flow.');
      }
    } catch (e) {
      setState(() => _lastError = 'OAuth error: $e');
    }
  }

  Future<void> _testConnection() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final isSi = appState.currentLanguage == 'si';

    await _saveSettings(silent: true);
    setState(() {
      _isTesting = true;
      _lastError = null;
      _statusMessage = null;
    });

    try {
      final res = await http
          .post(Uri.parse('${appState.apiBaseUrl}/cloud/test'))
          .timeout(const Duration(seconds: 20));
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        await _loadSettings();
        if (mounted) {
          setState(() {
            _isConnected = true;
            _statusMessage = isSi
                ? 'Google Drive සම්බන්ධතාවය සාර්ථකව තහවුරු විය!'
                : (body['message']?.toString() ?? 'Google Drive connection verified!');
          });
        }
      } else {
        setState(() {
          _isConnected = false;
          _lastError = body['error']?.toString() ?? 'Connection test failed.';
        });
      }
    } catch (e) {
      setState(() => _lastError = 'Test failed: $e');
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  void _showAppsScriptDialog(bool isSi) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          isSi ? 'Google Apps Script සකසන ආකාරය' : 'Google Apps Script Setup (Free Gmail)',
          style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isSi
                    ? '1. ඔබේ Google Drive Gmail ගිණුමෙන් script.google.com වෙත පිවිස "New Project" සාදන්න.\n'
                      '2. පහත Code එක Paste කර Save කරන්න.\n'
                      '3. Deploy -> New deployment -> Web app තෝරන්න.\n'
                      '4. Execute as: "Me" සහ Who has access: "Anyone" තෝරා Deploy කරන්න.\n'
                      '5. ලැබෙන Web App URL එක මෙහි Cloud Settings හි paste කරන්න.'
                    : '1. Open script.google.com signed into your Drive Gmail account and create a "New Project".\n'
                      '2. Paste the code below and Save.\n'
                      '3. Click Deploy -> New deployment -> Select type: Web app.\n'
                      '4. Set Execute as: "Me" and Who has access: "Anyone", then Deploy & Authorize.\n'
                      '5. Copy the Web App URL and paste it in Cloud Settings.',
                style: GoogleFonts.inter(fontSize: 11.5, height: 1.45),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectableText(
                  _appsScriptTemplate,
                  style: GoogleFonts.jetBrainsMono(fontSize: 10.5, color: const Color(0xFFE2E8F0)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(const ClipboardData(text: _appsScriptTemplate));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(isSi ? 'Code එක Copy කරන ලදී!' : 'Script code copied to clipboard!')),
              );
            },
            child: Text(isSi ? 'Code Copy කරන්න' : 'Copy Code'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(isSi ? 'වසන්න' : 'Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final lang = appState.currentLanguage;
    final isSi = lang == 'si';

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          isSi ? 'Cloud සැකසුම් (Google Drive)' : 'Cloud Settings (Google Drive)',
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: _isLoading ? null : _loadSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Connection Status Card
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: _isConnected ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _isConnected ? const Color(0xFF86EFAC) : const Color(0xFFFDE68A),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: _isConnected ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  _isConnected ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                                  color: _isConnected ? const Color(0xFF16A34A) : const Color(0xFFD97706),
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _isConnected
                                          ? (isSi ? 'Google Drive සම්බන්ධයි' : 'Google Drive Connected')
                                          : (isSi ? 'Google Drive සම්බන්ධ කර නැත' : 'Google Drive Not Connected'),
                                      style: GoogleFonts.inter(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: _isConnected ? const Color(0xFF166534) : const Color(0xFF92400E),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _emailController.text.isNotEmpty
                                          ? _emailController.text
                                          : (isSi
                                              ? 'සෘජුවම Drive වෙත upload වේ (Server ඉඩ භාවිතා නොවේ)'
                                              : 'Direct-to-Drive uploads (Zero server storage used)'),
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        color: _isConnected ? const Color(0xFF15803D) : const Color(0xFFB45309),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Password Reset & Storage Safety Banner
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.shield_outlined, size: 18, color: Color(0xFF2563EB)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isSi
                                      ? '• සියලුම Scan පිටපත් Server එකේ save නොවී කෙලින්ම Google Drive වෙත පමණක් upload වේ.\n'
                                        '• Gmail මුරපදය (Password) වෙනස් කළත් දැනටමත් Drive එකට upload කළ කිසිදු document එකකට හානියක් නොවේ.\n'
                                        '• Workspace Service Account ක්‍රමයේදී Password මාරු කළත් upload නවතින්නේ නැත; Free Gmail වලදී Reconnect කිරීම පමණක් සෑහේ.'
                                      : '• Scanned copies stream directly to Google Drive — ZERO server disk storage is used.\n'
                                        '• Changing or resetting your Gmail password NEVER affects documents already uploaded to Drive.\n'
                                        '• Service Account mode is immune to Gmail password changes; Free Gmail OAuth/Apps Script can be reconnected here anytime without losing data.',
                                  style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF1E40AF), height: 1.45),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        if (_lastError != null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFCA5A5)),
                            ),
                            child: Text(_lastError!, style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF991B1B))),
                          ),
                          const SizedBox(height: 12),
                        ],

                        if (_statusMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFF86EFAC)),
                            ),
                            child: Text(_statusMessage!, style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF166534))),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Configuration Form Card
                        Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  isSi ? 'Google Drive සම්බන්ධතා ක්‍රමය' : 'Google Drive Authentication Method',
                                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                                ),
                                const SizedBox(height: 8),
                                DropdownButtonFormField<String>(
                                  key: ValueKey(_authMode),
                                  initialValue: _authMode,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  items: [
                                    DropdownMenuItem(
                                      value: 'OAUTH2',
                                      child: Text(
                                        isSi
                                            ? 'Google Account Sign-In (OAuth 2.0 - Free Gmail)'
                                            : 'Google Account Sign-In (OAuth 2.0 - Free Gmail)',
                                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'APPS_SCRIPT',
                                      child: Text(
                                        isSi
                                            ? 'Quick Gmail Apps Script Bridge (පහසුම නොමිලේ ක්‍රමය)'
                                            : 'Quick Gmail Apps Script Bridge (No Cloud Console Needed)',
                                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'SERVICE_ACCOUNT',
                                      child: Text(
                                        isSi
                                            ? 'Google Service Account JSON (Workspace - Password Change Proof)'
                                            : 'Google Service Account JSON (Workspace Shared Drive)',
                                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                  onChanged: (val) {
                                    if (val != null) setState(() => _authMode = val);
                                  },
                                ),
                                const SizedBox(height: 14),

                                // Google Email
                                Text(
                                  isSi ? 'Google Drive ගිණුමේ Email ලිපිනය' : 'Google Drive Account Email',
                                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 4),
                                TextFormField(
                                  controller: _emailController,
                                  keyboardType: TextInputType.emailAddress,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'e.g. accounts@jaypharma.lk or jaypharma.docs@gmail.com',
                                    prefixIcon: const Icon(Icons.email_outlined, size: 18),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                                const SizedBox(height: 12),

                                // Target Drive Folder ID or Link
                                Text(
                                  isSi ? 'Google Drive Folder ID හෝ Folder Link (Optional)' : 'Google Drive Folder ID or URL (Optional)',
                                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 4),
                                TextFormField(
                                  controller: _folderIdController,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'Paste Drive Folder URL or Folder ID',
                                    prefixIcon: const Icon(Icons.folder_shared_outlined, size: 18),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                                const SizedBox(height: 14),

                                if (_authMode == 'OAUTH2') ...[
                                  Text(
                                    'Google OAuth Client ID *',
                                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  TextFormField(
                                    controller: _clientIdController,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: 'xxxx.apps.googleusercontent.com',
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _hasClientSecret
                                        ? 'Google OAuth Client Secret (Saved — leave blank to keep)'
                                        : 'Google OAuth Client Secret *',
                                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  TextFormField(
                                    controller: _clientSecretController,
                                    obscureText: _obscureSecret,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: _hasClientSecret ? '••••••••••••' : 'GOCSPX-...',
                                      suffixIcon: IconButton(
                                        icon: Icon(_obscureSecret ? Icons.visibility : Icons.visibility_off, size: 18),
                                        onPressed: () => setState(() => _obscureSecret = !_obscureSecret),
                                      ),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.login_rounded, size: 18),
                                    label: Text(
                                      _hasRefreshToken
                                          ? (isSi ? 'Google ගිණුම නැවත සම්බන්ධ කරන්න (Reconnect)' : 'Reconnect Google Account')
                                          : (isSi ? 'Google ගිණුමට Log වී සම්බන්ධ කරන්න' : 'Sign In & Connect Google Account'),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF0F172A),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(vertical: 12),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    onPressed: _isSaving ? null : _connectGoogleOAuth,
                                  ),
                                ] else if (_authMode == 'APPS_SCRIPT') ...[
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Google Apps Script Web App URL *',
                                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                      ),
                                      TextButton.icon(
                                        icon: const Icon(Icons.code, size: 14),
                                        label: Text(
                                          isSi ? 'Script Code බලන්න' : 'Get Script Code',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                        ),
                                        onPressed: () => _showAppsScriptDialog(isSi),
                                      ),
                                    ],
                                  ),
                                  TextFormField(
                                    controller: _appsScriptUrlController,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: 'https://script.google.com/macros/s/.../exec',
                                      prefixIcon: const Icon(Icons.link, size: 18),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ] else ...[
                                  Text(
                                    _hasServiceAccountJson
                                        ? (isSi
                                            ? 'Service Account JSON (සුරැකී ඇත — වෙනස් කිරීමට නව JSON paste කරන්න)'
                                            : 'Service Account JSON (Saved — paste new JSON to replace)')
                                        : 'Service Account JSON Key *',
                                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  TextFormField(
                                    controller: _serviceAccountController,
                                    maxLines: 5,
                                    decoration: InputDecoration(
                                      hintText: '{ "type": "service_account", "client_email": "...", "private_key": "..." }',
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ],

                                const SizedBox(height: 18),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        icon: _isTesting
                                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                            : const Icon(Icons.cloud_sync_rounded, size: 18),
                                        label: Text(
                                          isSi ? 'සම්බන්ධතාවය පරීක්ෂා කරන්න' : 'Test Connection',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(vertical: 12),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                        onPressed: (_isTesting || _isSaving) ? null : _testConnection,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        icon: _isSaving
                                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                            : const Icon(Icons.save_rounded, size: 18),
                                        label: Text(
                                          isSi ? 'සැකසුම් සුරකින්න' : 'Save Settings',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.primaryBlue,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(vertical: 12),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                        onPressed: (_isSaving || _isTesting) ? null : () => _saveSettings(),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
