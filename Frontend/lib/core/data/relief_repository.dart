import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'push_notification_service.dart';
import 'request_draft.dart';
import 'vault.dart';

ReliefRepository reliefRepository = ReliefRepository();

class ReliefRepository extends ChangeNotifier with WidgetsBindingObserver {
  ReliefRepository({ApiClient? api, this.openStore = openVault})
    : api = api ?? ApiClient();
  final ApiClient api;
  final Future<Vault> Function(String) openStore;
  static const _secure = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  Vault? _vault;
  Json? account;
  List<String> reliefTypes = List<String>.from(RequestDraft.defaultReliefTypes);
  List<String> urgencyLevels = List<String>.from(RequestDraft.defaultUrgencyLevels);
  List<Json> items = [], notices = [], operations = [];
  List<Json> rescueOfflineTasks = [],
      rescueOfflineHazards = [],
      rescueOutbox = [],
      rescueConflicts = [];
  DateTime? rescueBundleSyncedAt;
  final List<Json> _memoryRescueOutbox = [], _memoryRescueConflicts = [];
  RequestDraft? draft;
  String? lastError, nextCursor;
  bool loading = false;
  Timer? _retry;
  Future<void>? _synchronizing;
  Future<void> _cacheWork = Future.value();
  int _sessionEpoch = 0;
  StreamSubscription<List<ConnectivityResult>>? _connection;
  bool get signedIn => account != null;
  bool get durable => _vault?.durable ?? false;
  bool get pending => operations.any((o) => o['state'] != 'blocked');
  bool get onlyPhotosPending =>
      operations.isNotEmpty && operations.every((o) => o['kind'] == 'evidence');
  Json? get active => items
      .where((r) => ['waiting', 'accepted'].contains(r['stage']))
      .firstOrNull;
  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);
    _connection = Connectivity().onConnectivityChanged.listen(
      (_) => synchronizeInBackground(),
      onError: (Object error) => _backgroundError(error),
    );
    try {
      if (!kIsWeb) {
        final session = await _secure.read(key: 'relief-session');
        if (session != null) {
          final saved = Map<String, dynamic>.from(jsonDecode(session));
          final expiry = DateTime.tryParse(saved['expiresAt'] ?? '');
          if (expiry == null || !expiry.isAfter(DateTime.now())) {
            await _secure.delete(key: 'relief-session');
            return;
          }
          api.token = saved['token'];
          await _open(Map<String, dynamic>.from(saved['account']));
        }
      }
    } catch (error) {
      api.token = null;
      account = null;
      await _vault?.close();
      _vault = null;
      _backgroundError(error);
    }
  }

  void _backgroundError(Object error) {
    lastError = error is ApiFailure ? error.message : 'Chưa đọc/ghi được dữ liệu trên thiết bị. Thông tin đã lưu không bị tự xóa. Hãy kiểm tra bộ nhớ và thử lại.';
    notifyListeners();
  }

  void synchronizeInBackground() {
    unawaited(flush().then((_) => refresh()).catchError(_backgroundError));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && signedIn) {
      synchronizeInBackground();
    }
  }

  Future<void> _open(Json actor) async {
    _sessionEpoch++;
    _vault = await openStore(actor['id']);
    account = actor;
    final cached = await _read('list');
    items = _jsonList(cached?['items']);
    nextCursor = cached?['nextCursor'];
    notices = _jsonList((await _read('notices'))?['items']);
    final saved = await _read('draft');
    draft = saved == null ? null : RequestDraft.fromJson(saved);
    final cachedCatalogs = await _read('catalogs');
    if (cachedCatalogs != null) {
      _applyCatalogs(cachedCatalogs);
    }
    await _loadOperations();
    await _loadRescueOfflineState();
    notifyListeners();
  }

  void _applyCatalogs(Json catalog) {
    final rt = (catalog['reliefTypes'] as List?)?.map((e) => e.toString()).toList();
    final ul = (catalog['urgencyLevels'] as List?)?.map((e) => e.toString()).toList();
    if (rt != null && rt.isNotEmpty) reliefTypes = rt;
    if (ul != null && ul.isNotEmpty) urgencyLevels = ul;
  }

  Future<void> loadCatalogs() async {
    if (!signedIn) return;
    try {
      final result = await api.json('GET', '/catalogs');
      _applyCatalogs(result);
      await _write('catalogs', {
        'reliefTypes': reliefTypes,
        'urgencyLevels': urgencyLevels,
      });
      notifyListeners();
    } catch (_) {
      // Giữ danh mục đã lưu/mặc định khi ngoại tuyến.
    }
  }

  List<Json> _jsonList(dynamic value) =>
      (value as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();
  Future<void> login(String phone, String password, String role) async {
    if (signedIn) await logout();
    final result = await api.json(
      'POST',
      '/auth/login',
      body: {'phone': phone.trim(), 'password': password},
    );
    final actor = Map<String, dynamic>.from(result['account']);
    api.token = result['token'];
    if (actor['role'] != role) {
      try {
        await api.json('DELETE', '/auth/session');
      } finally {
        api.token = null;
      }
      throw const ApiFailure(
        403,
        'ROLE_MISMATCH',
        'Tài khoản thuộc vai trò khác. Hãy chọn đúng màn hình đăng nhập.',
      );
    }
    if (_vault != null) await _vault!.close();
    await _open(actor);
    if (!kIsWeb) {
      await _secure.write(key: 'relief-session', value: jsonEncode(result));
    }
    await flush();
    await refresh();
    unawaited(pushNotificationService.syncToken());
  }

  Future<void> logout() async {
    _retry?.cancel();
    await _synchronizing;
    await _cacheWork.catchError((Object error) {});
    await pushNotificationService.unregisterCurrentToken();
    try {
      if (api.token != null) await api.json('DELETE', '/auth/session');
    } on ApiFailure {
      /* Local session is removed even offline. */
    }
    await _secure.delete(key: 'relief-session');
    api.token = null;
    _sessionEpoch++;
    loading = false;
    final wasRescue = account?['role'] == 'rescue';
    account = null;
    if (wasRescue) {
      await _vault?.remove('rescue_bundle').catchError((_) {});
    }
    await _vault?.close();
    _vault = null;
    items = [];
    notices = [];
    operations = [];
    rescueOfflineTasks = [];
    rescueOfflineHazards = [];
    rescueOutbox = [];
    rescueConflicts = [];
    rescueBundleSyncedAt = null;
    _memoryRescueOutbox.clear();
    _memoryRescueConflicts.clear();
    draft = null;
    lastError = null;
    reliefTypes = List<String>.from(RequestDraft.defaultReliefTypes);
    urgencyLevels = List<String>.from(RequestDraft.defaultUrgencyLevels);
    notifyListeners();
  }

  Future<Map<String, dynamic>> register(
    String phone,
    String displayName,
    String password, {
    String consentVersion = '2026.1',
  }) async {
    final result = await api.json(
      'POST',
      '/auth/register',
      body: {
        'phone': phone.trim(),
        'displayName': displayName.trim(),
        'password': password,
        if (consentVersion.trim().isNotEmpty)
          'consentVersion': consentVersion.trim(),
      },
    );
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> recordConsent({
    String version = '2026.1',
  }) async {
    final result = await api.json(
      'POST',
      '/auth/consent',
      body: {'version': version},
    );
    if (account != null) {
      account!['consentVersion'] = version;
      account!['consentWithdrawnAt'] = null;
      notifyListeners();
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> withdrawConsent() async {
    final result = await api.json('DELETE', '/auth/consent');
    if (account != null) {
      account!['consentVersion'] = null;
      account!['consentWithdrawnAt'] = result['withdrawnAt'];
      notifyListeners();
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> exportMyPersonalData() async {
    final result = await api.json('GET', '/auth/my-data');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> deleteMyAccount(String password) async {
    final result = await api.json(
      'DELETE',
      '/auth/account',
      body: {'password': password, 'confirmed': true},
    );
    await _vault?.clear().catchError((_) {});
    api.token = null;
    await logout();
    return Map<String, dynamic>.from(result);
  }

  Future<void> verifyOtp(String phone, String otp) async {
    await api.json(
      'POST',
      '/auth/verify',
      body: {'phone': phone.trim(), 'otp': otp.trim()},
    );
  }

  Future<Map<String, dynamic>> resendOtp(String phone, String purpose) async {
    final result = await api.json(
      'POST',
      '/auth/otp/resend',
      body: {'phone': phone.trim(), 'purpose': purpose},
    );
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> requestPasswordRecovery(String phone) async {
    final result = await api.json(
      'POST',
      '/auth/recovery',
      body: {'phone': phone.trim()},
    );
    return Map<String, dynamic>.from(result);
  }

  Future<void> confirmPasswordRecovery(
    String phone,
    String otp,
    String newPassword,
  ) async {
    await api.json(
      'POST',
      '/auth/recovery/confirm',
      body: {
        'phone': phone.trim(),
        'otp': otp.trim(),
        'newPassword': newPassword,
      },
    );
  }

  Future<Map<String, dynamic>> getOtpLimits() async {
    final result = await api.json('GET', '/admin/settings/otp-limits');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> updateOtpLimits(
    Map<String, int> limits,
  ) async {
    final result = await api.json(
      'PUT',
      '/admin/settings/otp-limits',
      body: limits,
    );
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> registerTeam(Map<String, dynamic> payload) async {
    final result = await api.json('POST', '/teams/register', body: payload);
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> getMyTeam() async {
    final result = await api.json('GET', '/teams/me');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> updateMyTeam(Map<String, dynamic> payload) async {
    final result = await api.json('PUT', '/teams/me', body: payload);
    if (account != null && result['teamName'] != null) {
      account!['displayName'] = result['teamName'];
      notifyListeners();
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> uploadTeamDocument({
    required String title,
    required String filename,
    Uint8List? bytes,
    String? filePath,
  }) async {
    final result = await api.uploadTeamDocument(
      title: title,
      filename: filename,
      bytes: bytes,
      filePath: filePath,
    );
    return Map<String, dynamic>.from(result);
  }

  Future<void> deleteTeamDocument(String docId) async {
    await api.json('DELETE', '/teams/me/documents/$docId');
  }

  Future<Uint8List> downloadTeamDocument(String docId) =>
      api.downloadTeamDocument(docId);

  Future<List<Map<String, dynamic>>> adminListTeams({String? status}) async {
    final query = status == null ? '' : '?status=${Uri.encodeQueryComponent(status)}';
    final result = await api.json('GET', '/admin/teams$query');
    return _jsonList(result['items']);
  }

  Future<Map<String, dynamic>> adminGetTeam(String teamId) async {
    final result = await api.json('GET', '/admin/teams/$teamId');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> adminReviewTeam(
    String teamId,
    String decision,
    String reason,
  ) async {
    final result = await api.json(
      'POST',
      '/admin/teams/$teamId/review',
      body: {'decision': decision, 'reason': reason.trim()},
    );
    return Map<String, dynamic>.from(result);
  }

  Future<List<Map<String, dynamic>>> adminListAccounts({
    String? search,
    String? role,
  }) async {
    final params = <String>[];
    if (search != null && search.trim().isNotEmpty) {
      params.add('search=${Uri.encodeQueryComponent(search.trim())}');
    }
    if (role != null && role.isNotEmpty) {
      params.add('role=${Uri.encodeQueryComponent(role)}');
    }
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    final result = await api.json('GET', '/admin/accounts$query');
    return _jsonList(result['items']);
  }

  Future<void> adminLockAccount(String id, String reason) async {
    await api.json(
      'POST',
      '/admin/accounts/$id/lock',
      body: {'reason': reason.trim()},
    );
  }

  Future<void> adminUnlockAccount(String id) async {
    await api.json('POST', '/admin/accounts/$id/unlock', body: {});
  }

  Future<List<Map<String, dynamic>>> adminListAudit({
    String? action,
    int limit = 50,
  }) async {
    final params = <String>['limit=$limit'];
    if (action != null && action.trim().isNotEmpty) {
      params.add('action=${Uri.encodeQueryComponent(action.trim())}');
    }
    final result = await api.json('GET', '/admin/audit?${params.join('&')}');
    return _jsonList(result['items']);
  }

  Future<void> adminUpdatePermissions(
    String accountId,
    List<String> permissions, {
    String reason = '',
  }) async {
    await api.json(
      'PUT',
      '/admin/accounts/$accountId/permissions',
      body: {'permissions': permissions, 'reason': reason.trim()},
    );
  }

  Future<Map<String, dynamic>> getAdminDashboard() async {
    final result = await api.json('GET', '/admin/dashboard');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> getAdminStatistics({int? days}) async {
    final query = days == null ? '' : '?days=$days';
    final result = await api.json('GET', '/admin/statistics$query');
    return Map<String, dynamic>.from(result);
  }

  Future<String> exportAdminReport({
    required String format,
    int? days,
    bool emergencyOnly = false,
    String? urgency,
  }) async {
    final params = <String>['format=${Uri.encodeQueryComponent(format)}'];
    if (days != null) params.add('days=$days');
    if (emergencyOnly) params.add('emergencyOnly=1');
    if (urgency != null && urgency.trim().isNotEmpty) {
      params.add('urgency=${Uri.encodeQueryComponent(urgency.trim())}');
    }
    return api.rawText('GET', '/admin/reports/export?${params.join('&')}');
  }

  Future<Map<String, dynamic>> adminUpdateCatalogs({
    required List<String> reliefTypes,
    required List<String> urgencyLevels,
  }) async {
    final result = await api.json(
      'PUT',
      '/admin/catalogs',
      body: {'reliefTypes': reliefTypes, 'urgencyLevels': urgencyLevels},
    );
    _applyCatalogs(result);
    await _write('catalogs', {
      'reliefTypes': this.reliefTypes,
      'urgencyLevels': this.urgencyLevels,
    });
    notifyListeners();
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> getNotificationPreferences() async {
    final result = await api.json('GET', '/auth/notification-preferences');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> updateNotificationPreferences(
    Map<String, bool> preferences,
  ) async {
    final result = await api.json(
      'PUT',
      '/auth/notification-preferences',
      body: preferences,
    );
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> submitFeedback(
    String requestId, {
    required bool confirmedReceived,
    int? rating,
    String comment = '',
  }) async {
    final result = await api.json(
      'POST',
      '/requests/$requestId/feedback',
      body: {
        'confirmedReceived': confirmedReceived,
        if (rating != null) 'rating': rating,
        'comment': comment.trim(),
      },
    );
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> uploadCompletionEvidence(
    Uint8List bytes, {
    DateTime? capturedAt,
    double? latitude,
    double? longitude,
  }) async {
    return api.upload(bytes, {
      'operationId': operationUuid.v4(),
      'capturedAt': (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'latitude': latitude,
      'longitude': longitude,
      'kind': 'completion',
    });
  }

  Future<Map<String, dynamic>> publicMapOverview({
    String? severity,
    String? province,
  }) async {
    final params = <String>[];
    if (severity != null && severity.isNotEmpty) {
      params.add('severity=${Uri.encodeQueryComponent(severity)}');
    }
    if (province != null && province.isNotEmpty) {
      params.add('province=${Uri.encodeQueryComponent(province)}');
    }
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    final result = await api.json('GET', '/public/map/overview$query');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> mapOverview({
    String? severity,
    String? type,
    String? urgency,
    String? province,
  }) async {
    if (!signedIn) {
      return publicMapOverview(severity: severity, province: province);
    }
    final params = <String>[];
    if (severity != null && severity.isNotEmpty) {
      params.add('severity=${Uri.encodeQueryComponent(severity)}');
    }
    if (type != null && type.isNotEmpty) {
      params.add('type=${Uri.encodeQueryComponent(type)}');
    }
    if (urgency != null && urgency.isNotEmpty) {
      params.add('urgency=${Uri.encodeQueryComponent(urgency)}');
    }
    if (province != null && province.isNotEmpty) {
      params.add('province=${Uri.encodeQueryComponent(province)}');
    }
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    final result = await api.json('GET', '/map/overview$query');
    return Map<String, dynamic>.from(result);
  }

  Future<List<Map<String, dynamic>>> mapWaitingTasks() async {
    final result = await api.json('GET', '/map/waiting-tasks');
    return _jsonList(result['items']);
  }

  Future<List<Map<String, dynamic>>> mapHazards({
    bool includeInactive = false,
  }) async {
    final result = await api.json(
      'GET',
      '/map/hazards${includeInactive ? '?includeInactive=1' : ''}',
    );
    return _jsonList(result['items']);
  }

  Future<Map<String, dynamic>> createHazard(Map<String, dynamic> body) async {
    final result = await api.json('POST', '/map/hazards', body: body);
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> updateHazard(
    String id,
    Map<String, dynamic> body,
  ) async {
    final result = await api.json('PUT', '/map/hazards/$id', body: body);
    return Map<String, dynamic>.from(result);
  }

  Future<void> deactivateHazard(String id) async {
    await api.json('DELETE', '/map/hazards/$id');
  }

  Future<Map<String, dynamic>> mapOfflinePacks() async {
    final result = await api.json('GET', '/map/packs');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> dispatchDetail(String id) async {
    final result = await api.json('GET', '/dispatch/$id');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> smsConfig() async {
    final result = await api.json('GET', '/sms/config');
    return Map<String, dynamic>.from(result);
  }

  Future<void> setSmsPin(String pin) async {
    await api.json('PUT', '/auth/sms-pin', body: {'pin': pin.trim()});
  }

  Future<Map<String, dynamic>> adminGetSmsSettings() async {
    final result = await api.json('GET', '/admin/sms/settings');
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> adminUpdateSmsSettings(
    Map<String, dynamic> settings,
  ) async {
    final result = await api.json(
      'PUT',
      '/admin/sms/settings',
      body: settings,
    );
    return Map<String, dynamic>.from(result);
  }

  Future<List<Map<String, dynamic>>> adminListSmsQueue({
    String status = 'pending_review',
  }) async {
    final result = await api.json(
      'GET',
      '/admin/sms/queue?status=${Uri.encodeQueryComponent(status)}',
    );
    return _jsonList(result['items']);
  }

  Future<Map<String, dynamic>> adminResolveSmsQueue(
    String id,
    Map<String, dynamic> body,
  ) async {
    final result = await api.json(
      'POST',
      '/admin/sms/queue/$id/resolve',
      body: body,
    );
    return Map<String, dynamic>.from(result);
  }

  bool _isOpenRescueTask(Json t) {
    final status = (t['status'] ?? '').toString();
    final stage = (t['stage'] ?? '').toString();
    final verification = (t['verification'] ?? '').toString();
    if (status == 'completed' ||
        status == 'cancelled' ||
        status == 'invalid') {
      return false;
    }
    if (stage == 'completed' || stage == 'cancelled') {
      return false;
    }
    if (verification == 'invalid') {
      return false;
    }
    return true;
  }

  Future<Map<String, dynamic>> downloadRescueOfflineBundle() async {
    final result = await api.json('GET', '/dispatch/offline-bundle');
    final now = DateTime.now().toUtc();
    final tasks = _jsonList(result['tasks']).where(_isOpenRescueTask).toList();
    final hazards = _jsonList(result['hazards']);
    final bundlePayload = {
      'generatedAt': (result['generatedAt'] ?? now.toIso8601String()).toString(),
      'tasks': tasks,
      'hazards': hazards,
    };
    if (_vault != null) {
      await _write('rescue_bundle', bundlePayload);
    }
    rescueOfflineTasks = tasks;
    rescueOfflineHazards = hazards;
    rescueBundleSyncedAt = DateTime.tryParse(bundlePayload['generatedAt'].toString()) ?? now;
    await purgeExpiredRescueBundles(notify: false);
    notifyListeners();
    return {
      ...Map<String, dynamic>.from(result),
      'tasks': List<Json>.from(rescueOfflineTasks),
    };
  }

  Future<void> _loadRescueOfflineState() async {
    await purgeExpiredRescueBundles(notify: false);
    final outKeys = await _vault?.keys('rescue_outbox:') ?? [];
    final out = <Json>[];
    for (final k in outKeys) {
      final item = await _read(k);
      if (item != null) out.add(item);
    }
    out.sort((a, b) => ((a['seq'] as num?) ?? 0).compareTo((b['seq'] as num?) ?? 0));
    rescueOutbox = _vault != null ? out : List<Json>.from(_memoryRescueOutbox);

    final confKeys = await _vault?.keys('rescue_conflict:') ?? [];
    final conf = <Json>[];
    for (final k in confKeys) {
      final item = await _read(k);
      if (item != null) conf.add(item);
    }
    rescueConflicts = _vault != null ? conf : List<Json>.from(_memoryRescueConflicts);
  }

  Future<int> purgeExpiredRescueBundles({bool notify = true}) async {
    if (_vault != null) {
      final bundle = await _read('rescue_bundle');
      if (bundle == null) {
        rescueOfflineTasks = [];
        rescueOfflineHazards = [];
        rescueBundleSyncedAt = null;
        return 0;
      }
      rescueBundleSyncedAt = DateTime.tryParse((bundle['generatedAt'] ?? '').toString());
      rescueOfflineHazards = _jsonList(bundle['hazards']);
      rescueOfflineTasks = _jsonList(bundle['tasks']);
    }
    final now = DateTime.now().toUtc();
    var removed = 0;
    final retained = <Json>[];
    for (final t in rescueOfflineTasks) {
      final exp = DateTime.tryParse((t['expiresAt'] ?? '').toString());
      if (!_isOpenRescueTask(t) || (exp != null && !exp.isAfter(now))) {
        removed++;
      } else {
        retained.add(t);
      }
    }
    if (removed > 0) {
      rescueOfflineTasks = retained;
      if (_vault != null) {
        await _write('rescue_bundle', {
          'generatedAt': rescueBundleSyncedAt?.toIso8601String() ?? now.toIso8601String(),
          'tasks': retained,
          'hazards': rescueOfflineHazards,
        });
      }
    }
    if (notify && removed > 0) notifyListeners();
    return removed;
  }

  Future<void> removeRescueTaskPii(String taskId) async {
    final before = rescueOfflineTasks.length;
    rescueOfflineTasks = rescueOfflineTasks.where((t) => t['id'] != taskId).toList();
    if (_vault != null) {
      await _write('rescue_bundle', {
        'generatedAt': rescueBundleSyncedAt?.toIso8601String() ?? DateTime.now().toUtc().toIso8601String(),
        'tasks': rescueOfflineTasks,
        'hazards': rescueOfflineHazards,
      });
    }
    if (rescueOfflineTasks.length != before) {
      notifyListeners();
    }
  }

  Future<void> clearAllRescueBundlePii() async {
    rescueOfflineTasks = [];
    rescueOfflineHazards = [];
    rescueBundleSyncedAt = null;
    if (_vault != null) {
      await _vault!.remove('rescue_bundle');
    }
    notifyListeners();
  }

  Future<Json?> cachedRescueTask(String taskId) async {
    await purgeExpiredRescueBundles(notify: false);
    return rescueOfflineTasks.where((t) => t['id'] == taskId).firstOrNull;
  }

  String _outboxVaultKey(Json op) => 'rescue_outbox:${op['seq'].toString().padLeft(16, '0')}:${op['id']}';

  Future<Json> queueRescueAction(
    String taskId,
    int revision,
    Json command, {
    int? seqOverride,
    bool autoFlush = true,
  }) async {
    final id = operationUuid.v4();
    final seq = seqOverride ?? DateTime.now().microsecondsSinceEpoch;
    final op = <String, dynamic>{
      'id': id,
      'seq': seq,
      'taskId': taskId,
      'revision': revision,
      'command': command,
      'clientActionAt': DateTime.now().toUtc().toIso8601String(),
      'state': 'pending',
      'attempts': 0,
    };
    if (_vault != null) {
      await _write(_outboxVaultKey(op), op);
      await _loadRescueOfflineState();
    } else {
      _memoryRescueOutbox.add(op);
      _memoryRescueOutbox.sort((a, b) => (a['seq'] as num).compareTo(b['seq'] as num));
      rescueOutbox = List<Json>.from(_memoryRescueOutbox);
    }
    if (command['action'] == 'return' || command['action'] == 'complete') {
      await removeRescueTaskPii(taskId);
    } else if (command['action'] == 'progress' && command['progress'] != null) {
      var changed = false;
      rescueOfflineTasks = [
        for (final t in rescueOfflineTasks)
          if (t['id'] == taskId)
            (() {
              changed = true;
              return <String, dynamic>{
                ...t,
                'status': command['progress'].toString(),
                'revision': revision + 1,
              };
            })()
          else
            t,
      ];
      if (changed && _vault != null) {
        await _write('rescue_bundle', {
          'generatedAt':
              rescueBundleSyncedAt?.toIso8601String() ??
              DateTime.now().toUtc().toIso8601String(),
          'tasks': rescueOfflineTasks,
          'hazards': rescueOfflineHazards,
        });
      }
    }
    notifyListeners();
    if (autoFlush) {
      return flushRescueOutbox(primaryOperationId: id);
    }
    return {'queued': true, 'operationId': id};
  }

  Future<Json> flushRescueOutbox({String? primaryOperationId}) async {
    await _loadRescueOfflineState();
    final ordered = List<Json>.from(rescueOutbox)
      ..sort((a, b) => ((a['seq'] as num?) ?? 0).compareTo((b['seq'] as num?) ?? 0));
    Json? primaryResult;
    for (final op in ordered) {
      final opId = op['id'].toString();
      final taskId = op['taskId'].toString();
      final cmd = Map<String, dynamic>.from(op['command'] as Map);
      try {
        final response = await api.json(
          'POST',
          '/dispatch/$taskId/actions',
          body: {
            'operationId': opId,
            'revision': op['revision'],
            'command': cmd,
          },
        );
        if (opId == primaryOperationId) {
          primaryResult = response;
        }
        // Cập nhật trạng thái cục bộ và xóa PII nếu trả hoặc hoàn thành nhiệm vụ.
        if (cmd['action'] == 'return' || cmd['action'] == 'complete') {
          await removeRescueTaskPii(taskId);
        } else {
          final nextRev = (response['revision'] as num?)?.toInt();
          rescueOfflineTasks = [
            for (final t in rescueOfflineTasks)
              if (t['id'] == taskId)
                {
                  ...t,
                  'revision':
                      (nextRev != null &&
                          nextRev >= ((t['revision'] as num?)?.toInt() ?? 0))
                      ? nextRev
                      : t['revision'],
                  'status':
                      (nextRev != null &&
                          nextRev >= ((t['revision'] as num?)?.toInt() ?? 0))
                      ? (response['status'] ?? t['status'])
                      : t['status'],
                }
              else
                t,
          ];
          if (_vault != null) {
            await _write('rescue_bundle', {
              'generatedAt': rescueBundleSyncedAt?.toIso8601String() ?? DateTime.now().toUtc().toIso8601String(),
              'tasks': rescueOfflineTasks,
              'hazards': rescueOfflineHazards,
            });
          }
        }
        if (_vault != null) {
          await _vault!.remove(_outboxVaultKey(op));
        } else {
          _memoryRescueOutbox.removeWhere((e) => e['id'] == opId);
        }
      } on ApiFailure catch (failure) {
        if (failure.retryable) {
          op['attempts'] = ((op['attempts'] as num?)?.toInt() ?? 0) + 1;
          op['error'] = failure.message;
          if (_vault != null) {
            await _write(_outboxVaultKey(op), op);
          }
          // Giữ nguyên thứ tự FIFO khi mất mạng; dừng xử lý các thao tác sau.
          break;
        }
        // Xung đột / lỗi không thể thử lại -> cách ly vào hàng đợi xung đột và báo lên máy chủ để không kẹt các nhiệm vụ khác.
        final conflictRecord = <String, dynamic>{
          'id': opId,
          'taskId': taskId,
          'action': cmd['action'] == 'progress'
              ? 'progress:${cmd['progress']}'
              : (cmd['action'] ?? 'unknown').toString(),
          'payload': {'revision': op['revision'], ...cmd},
          'clientActionAt': op['clientActionAt'],
          'conflictReason': '${failure.code}: ${failure.message}',
          'message': failure.message,
          'code': failure.code,
          'reported': false,
        };
        if (_vault != null) {
          await _vault!.commit({
            'rescue_conflict:$opId': Uint8List.fromList(utf8.encode(jsonEncode(conflictRecord))),
          }, [_outboxVaultKey(op)]);
        } else {
          _memoryRescueOutbox.removeWhere((e) => e['id'] == opId);
          _memoryRescueConflicts.add(conflictRecord);
        }
        await _reportConflictToServer(conflictRecord);
        if (opId == primaryOperationId) {
          await _loadRescueOfflineState();
          notifyListeners();
          rethrow;
        }
      }
    }

    // Thử gửi lại các xung đột chưa kịp đồng bộ lên máy chủ (O06).
    await _loadRescueOfflineState();
    for (final c in rescueConflicts.where((e) => e['reported'] != true)) {
      await _reportConflictToServer(c);
    }
    await _loadRescueOfflineState();
    notifyListeners();
    return primaryResult ?? {'queued': true, 'operationId': primaryOperationId};
  }

  Future<void> _reportConflictToServer(Json conflictRecord) async {
    try {
      await api.json(
        'POST',
        '/dispatch/offline-conflicts',
        body: {
          'taskId': conflictRecord['taskId'],
          'operationId': conflictRecord['id'],
          'action': conflictRecord['action'],
          'payload': conflictRecord['payload'],
          'clientActionAt': conflictRecord['clientActionAt'],
          'conflictReason': conflictRecord['conflictReason'],
        },
      );
      conflictRecord['reported'] = true;
      if (_vault != null) {
        await _write('rescue_conflict:${conflictRecord['id']}', conflictRecord);
      }
    } catch (_) {
      // Sẽ tự gửi lại ở lần đồng bộ tiếp theo.
    }
  }

  Future<void> dismissRescueConflict(String operationId) async {
    if (_vault != null) {
      await _vault!.remove('rescue_conflict:$operationId');
    } else {
      _memoryRescueConflicts.removeWhere((e) => e['id'] == operationId);
    }
    await _loadRescueOfflineState();
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> adminListOfflineConflicts({
    String status = 'pending',
  }) async {
    final result = await api.json(
      'GET',
      '/admin/offline-conflicts?status=${Uri.encodeQueryComponent(status)}',
    );
    return _jsonList(result['items']);
  }

  Future<Map<String, dynamic>> adminResolveOfflineConflict(
    String id, {
    String note = '',
  }) async {
    final result = await api.json(
      'POST',
      '/admin/offline-conflicts/$id/resolve',
      body: {'note': note.trim()},
    );
    return Map<String, dynamic>.from(result);
  }

  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    await api.json(
      'PUT',
      '/auth/password',
      body: {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      },
    );
  }

  Future<void> updateProfile(String displayName) async {
    final result = await api.json(
      'PUT',
      '/auth/me',
      body: {
        'displayName': displayName.trim(),
      },
    );
    if (account != null) {
      account!['displayName'] = result['displayName'];
      if (!kIsWeb) {
        try {
          final session = await _secure.read(key: 'relief-session');
          if (session != null) {
            final saved = Map<String, dynamic>.from(jsonDecode(session));
            saved['account'] = account;
            await _secure.write(key: 'relief-session', value: jsonEncode(saved));
          }
        } catch (_) {
          /* Storage write failsafe for test environments */
        }
      }
      notifyListeners();
    }
  }

  Future<Json?> _read(String key) async {
    final bytes = await _vault?.read(key);
    return bytes == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)));
  }

  Future<void> _write(String key, Json value) async {
    final store = _vault;
    if (store == null) {
      throw const ApiFailure(
        401,
        'SIGN_IN_REQUIRED',
        'Đăng nhập trước khi lưu thông tin cá nhân.',
      );
    }
    await store.write(key, Uint8List.fromList(utf8.encode(jsonEncode(value))));
  }

  Future<void> saveDraft(RequestDraft value) async {
    final epoch = _sessionEpoch;
    await _write('draft', value.toJson());
    _assertSession(epoch);
    draft = value;
    notifyListeners();
  }

  Future<Uint8List?> localPhoto(String key) async => _vault?.read(key);
  Future<Json> savePhoto(
    Uint8List bytes, {
    double? latitude,
    double? longitude,
    DateTime? capturedAt,
  }) async {
    final epoch = _sessionEpoch;
    final key = 'photo:${operationUuid.v4()}';
    if (_vault == null) {
      throw const ApiFailure(401, 'SIGN_IN_REQUIRED', 'Đăng nhập để lưu ảnh.');
    }
    await _vault!.write(key, bytes);
    _assertSession(epoch);
    return {
      'key': key,
      'operationId': operationUuid.v4(),
      'capturedAt': (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'latitude': latitude,
      'longitude': longitude,
    };
  }

  Future<void> removePhoto(Json photo) async {
    final store = _vault;
    if (store == null) return;
    for (final key in await store.keys('outbox:')) {
      final operation = await _read(key);
      if (_jsonList(operation?['photos'])
          .any((p) => p['key'] == photo['key'])) {
        return;
      }
    }
    await store.remove(photo['key']);
  }

  Future<void> refresh({bool more = false}) async {
    if (!signedIn || loading) return;
    final epoch = _sessionEpoch;
    loading = true;
    notifyListeners();
    try {
      final result = await api.json(
        'GET',
        '/requests${more && nextCursor != null ? '?before=$nextCursor' : ''}',
      );
      final fetched = _jsonList(result['items']);
      if (epoch != _sessionEpoch) return;
      items = more
          ? [
              ...items,
              ...fetched.where((r) => !items.any((i) => i['id'] == r['id'])),
            ]
          : fetched;
      nextCursor = result['nextCursor'];
      await _write('list', {'items': items, 'nextCursor': nextCursor});
      final noticeResult = await api.json('GET', '/notices');
      if (epoch != _sessionEpoch) return;
      notices = _jsonList(noticeResult['items']);
      await _write('notices', noticeResult);
      await loadCatalogs();
      lastError = null;
    } on ApiFailure catch (error) {
      if (epoch == _sessionEpoch) lastError = error.message;
    } finally {
      if (epoch == _sessionEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<Json> detail(String id) async {
    final epoch = _sessionEpoch;
    try {
      final result = await api.json('GET', '/requests/$id');
      if (epoch != _sessionEpoch) {
        throw const ApiFailure(
          401,
          'SESSION_CHANGED',
          'Phiên tài khoản đã thay đổi. Hãy mở lại yêu cầu.',
        );
      }
      await _cache(
        'request:$id',
        Uint8List.fromList(utf8.encode(jsonEncode(result))),
      );
      return result;
    } on ApiFailure catch (error) {
      if (error.status == 0 || error.status >= 500) {
        final cached = await _read('request:$id');
        if (cached != null) return {...cached, 'cached': true};
      }
      rethrow;
    }
  }

  Future<Uint8List> evidence(String id, {bool full = false}) async {
    final epoch = _sessionEpoch;
    final key = 'evidence:$id:${full ? 'full' : 'thumb'}';
    final cached = await _vault?.read(key);
    if (epoch != _sessionEpoch) {
      throw const ApiFailure(
        401,
        'SESSION_CHANGED',
        'Phiên tài khoản đã thay đổi.',
      );
    }
    if (cached != null) return cached;
    final bytes = await api.image(id, thumbnail: !full);
    if (epoch != _sessionEpoch) {
      throw const ApiFailure(
        401,
        'SESSION_CHANGED',
        'Phiên tài khoản đã thay đổi.',
      );
    }
    await _cache(key, bytes);
    return bytes;
  }

  Future<void> _cache(String key, Uint8List bytes) async {
    final store = _vault;
    final next = _cacheWork.catchError((Object error) {}).then((_) async {
      if (store == null || !identical(store, _vault)) return;
      final index = await _read('cache-index') ?? <String, dynamic>{};
      index.remove(key);
      index[key] = bytes.length;
      var size = index.values.fold<int>(
        0,
        (sum, value) => sum + (value as int),
      );
      const limit = int.fromEnvironment(
        'PRIVATE_CACHE_BYTES',
        defaultValue: 32 * 1024 * 1024,
      );
      final removals = <String>[];
      while (size > limit && index.isNotEmpty) {
        final oldest = index.keys.first;
        size -= index.remove(oldest) as int;
        removals.add(oldest);
      }
      await store.commit({
        if (index.containsKey(key)) key: bytes,
        'cache-index': Uint8List.fromList(utf8.encode(jsonEncode(index))),
      }, removals);
    });
    _cacheWork = next;
    try {
      await next;
    } catch (error) {
      _backgroundError(error);
    }
  }

  Future<void> cameraPending({Json? context}) async {
    final epoch = _sessionEpoch;
    final store = _vault;
    if (store == null) {
      throw const ApiFailure(401, 'SIGN_IN_REQUIRED', 'Đăng nhập để chụp ảnh.');
    }
    await store.commit(
      {
        'camera-pending': Uint8List.fromList(
          utf8.encode(jsonEncode({'pending': true, ...?context})),
        ),
      },
      ['camera-recovered'],
    );
    _assertSession(epoch);
  }

  void _assertSession(int epoch) {
    if (epoch != _sessionEpoch) {
      throw const ApiFailure(
        401,
        'SESSION_CHANGED',
        'Tài khoản đã thay đổi. Hãy mở lại yêu cầu từ tài khoản hiện tại.',
      );
    }
  }

  Future<Json?> pendingCamera() => _read('camera-pending');
  Future<void> stageCameraPhoto(Uint8List bytes) async {
    final store = _vault;
    if (store == null) throw StateError('No camera owner');
    await store.write('camera-recovered', bytes);
  }

  Future<Uint8List?> recoveredCameraPhoto() async =>
      _vault?.read('camera-recovered');
  Future<bool> hasPendingCamera() async =>
      (await _read('camera-pending')) != null;
  Future<void> cameraFinished() async {
    await _vault?.commit({}, ['camera-pending', 'camera-recovered']);
  }

  Future<Json> submit(
    RequestDraft value, {
    String? pendingConsentVersion,
  }) async {
    final error = value.validate(
      allowedTypes: reliefTypes,
      allowedUrgencies: urgencyLevels,
    );
    if (error != null) throw ApiFailure(422, 'VALIDATION_FAILED', error);
    if (operations.any((o) => o['kind'] != 'evidence')) {
      throw const ApiFailure(
        409,
        'PENDING_OPERATION',
        'Một thao tác đang chờ xác nhận. Hãy xử lý kết quả đó trước khi gửi thay đổi.',
      );
    }
    await saveDraft(value);
    final id = operationUuid.v4();
    final operation = {
      'id': id,
      'kind': value.requestId == null ? 'create' : 'update',
      'requestId': value.requestId,
      'revision': value.revision,
      if (pendingConsentVersion != null)
        'pendingConsentVersion': pendingConsentVersion,
      'data': {
        ...value.values,
        'clientActionAt': DateTime.now().toUtc().toIso8601String(),
      },
      'photos': value.photos,
      'attempts': 0,
      'state': 'pending',
    };
    await _write('outbox:$id', operation);
    await _loadOperations();
    notifyListeners();
    await flush();
    return await _read('receipt:$id') ?? {'pending': true, 'operationId': id};
  }

  Future<Json> cancel(Json request) async {
    if (operations.any((o) => o['kind'] != 'evidence')) {
      throw const ApiFailure(
        409,
        'PENDING_OPERATION',
        'Chờ xác nhận thao tác trước đó rồi thử hủy.',
      );
    }
    final id = operationUuid.v4();
    await _write('outbox:$id', {
      'id': id,
      'kind': 'cancel',
      'requestId': request['id'],
      'revision': request['revision'],
      'data': {'confirmed': true},
      'photos': <Json>[],
      'state': 'pending',
      'attempts': 0,
    });
    await _loadOperations();
    notifyListeners();
    await flush();
    return await _read('receipt:$id') ?? {'pending': true, 'operationId': id};
  }

  Future<Json> reviewOrReport(String kind, Json request, Json body) async {
    if (!['review', 'report'].contains(kind)) throw ArgumentError.value(kind);
    if (operations.isNotEmpty) {
      throw const ApiFailure(
        409,
        'PENDING_OPERATION',
        'Chờ xác nhận thao tác trước rồi thử lại.',
      );
    }
    final id = operationUuid.v4();
    await _write('outbox:$id', {
      'id': id,
      'kind': kind,
      'requestId': request['id'],
      'revision': request['revision'],
      'data': body,
      'photos': <Json>[],
      'state': 'pending',
      'attempts': 0,
    });
    await _loadOperations();
    notifyListeners();
    await flush();
    return await _read('receipt:$id') ?? {'pending': true, 'operationId': id};
  }

  Future<void> _loadOperations() async {
    final keys = await _vault?.keys('outbox:') ?? [];
    operations = [];
    for (final key in keys) {
      final item = await _read(key);
      if (item != null) operations.add(item);
    }
  }

  Future<void> retry() async {
    for (final operation in operations) {
      operation['state'] = 'pending';
      await _write('outbox:${operation['id']}', operation);
    }
    await flush();
  }

  Future<void> discardRejectedOperation(String id) async {
    final operation = operations.where((o) => o['id'] == id).firstOrNull;
    if (operation == null || operation['state'] != 'blocked') return;
    await _vault?.remove('outbox:$id');
    await _loadOperations();
    notifyListeners();
  }

  Future<void> flush() {
    if (_synchronizing != null) return _synchronizing!;
    if (!signedIn) return Future.value();
    final future = _flush();
    _synchronizing = future;
    return future.whenComplete(() => _synchronizing = null);
  }

  Future<void> _flush() async {
    _retry?.cancel();
    await _loadOperations();
    final batch = operations.toList()
      ..sort(
        (a, b) => (a['kind'] == 'evidence' ? 1 : 0).compareTo(
          b['kind'] == 'evidence' ? 1 : 0,
        ),
      );
    bool saved = false;
    bool interrupted = false;
    for (final operation in batch) {
      if (operation['state'] == 'blocked') continue;
      try {
        final body = Map<String, dynamic>.from(operation['data']);
        final evidenceIds = List<String>.from(body['evidenceIds'] ?? []);
        final photos = _jsonList(operation['photos']);
        final kind = operation['kind'];
        if (operation['pendingConsentVersion'] != null &&
            body['isEmergency'] != true) {
          await api.json(
            'POST',
            '/auth/consent',
            body: {'version': operation['pendingConsentVersion'].toString()},
          );
          operation.remove('pendingConsentVersion');
          await _write('outbox:${operation['id']}', operation);
        }
        if (kind == 'evidence') {
          for (final photo in photos) {
            if (photo['evidenceId'] != null) {
              evidenceIds.add(photo['evidenceId']);
              continue;
            }
            final bytes = await _vault!.read(photo['key']);
            if (bytes == null) {
              throw const ApiFailure(
                422,
                'PHOTO_MISSING',
                'Ảnh đã lưu không còn đọc được. Bản nháp vẫn được giữ.',
              );
            }
            final result = await api.upload(bytes, {
              'operationId': photo['operationId'],
              'capturedAt': photo['capturedAt'],
              'latitude': photo['latitude'],
              'longitude': photo['longitude'],
            });
            evidenceIds.add(result['id']);
            photo['evidenceId'] = result['id'];
            operation['photos'] = photos;
            await _write('outbox:${operation['id']}', operation);
          }
        }
        Json payload;
        if (kind == 'cancel') {
          payload = {'operationId': operation['id'], 'confirmed': true};
        } else if (kind == 'evidence') {
          payload = {
            'operationId': operation['id'],
            'evidenceIds': evidenceIds.toSet().toList(),
          };
        } else if (kind == 'review' || kind == 'report') {
          payload = {'operationId': operation['id'], ...body};
        } else {
          body['evidenceIds'] = evidenceIds.toSet().toList();
          payload = {'operationId': operation['id'], 'data': body};
        }
        final suffix =
            {
              'cancel': '/cancel',
              'review': '/reviews',
              'report': '/reports',
              'evidence': '/evidence',
            }[kind] ??
            '';
        final path = kind == 'create'
            ? '/requests'
            : '/requests/${operation['requestId']}$suffix';
        final result = await api.json(
          kind == 'update' || kind == 'evidence' ? 'PUT' : 'POST',
          path,
          body: payload,
          revision: operation['revision'],
        );
        final writes = <String, Uint8List>{
          'receipt:${operation['id']}': Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                ...result,
                'photosPending': photos.isNotEmpty && kind != 'evidence',
              }),
            ),
          ),
        };
        final attachments =
            (kind == 'create' || kind == 'update') && photos.isNotEmpty;
        if (attachments) {
          final attachmentId = operationUuid.v4();
          writes['outbox:$attachmentId'] = Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'id': attachmentId,
                'kind': 'evidence',
                'requestId': result['requestId'],
                'revision': result['revision'],
                'data': {'evidenceIds': <String>[]},
                'photos': photos,
                'state': 'pending',
                'attempts': 0,
              }),
            ),
          );
        }
        await _vault!.commit(writes, [
          'outbox:${operation['id']}',
          if (kind == 'create' || kind == 'update') 'draft',
          if (kind == 'evidence')
            for (final photo in photos) photo['key'] as String,
        ]);
        if (kind == 'create' || kind == 'update') {
          draft = null;
        }
        saved = true;
        lastError = null;
      } on ApiFailure catch (error) {
        interrupted = true;
        operation['attempts'] = (operation['attempts'] as int) + 1;
        operation['state'] = error.retryable ? 'pending' : 'blocked';
        operation['error'] = error.message;
        operation['errorCode'] = error.code;
        await _write('outbox:${operation['id']}', operation);
        lastError = error.message;
        if (error.retryable) {
          final seconds =
              min(60, pow(2, min(operation['attempts'] as int, 6)).toInt()) +
              Random().nextInt(3);
          _retry = Timer(Duration(seconds: seconds), _retryInBackground);
        }
        break;
      }
    }
    await _loadOperations();
    notifyListeners();
    if (saved || operations.isEmpty) await refresh();
    if (account?['role'] == 'rescue') {
      await flushRescueOutbox();
    }
    if (!interrupted &&
        saved &&
        operations.any((o) => o['state'] == 'pending')) {
      _retry?.cancel();
      _retry = Timer(Duration.zero, _retryInBackground);
    }
  }

  void _retryInBackground() {
    unawaited(flush().catchError(_backgroundError));
  }

  Future<void> markNoticeRead(String id) async {
    await api.json('PUT', '/notices/$id/read');
    await refresh();
  }

  Future<void> markAllNoticesRead() async {
    final unreadIds = notices
        .where((n) => n['read'] != true && n['id'] != null)
        .map((n) => n['id'].toString())
        .toList();
    if (unreadIds.isEmpty) return;
    for (final id in unreadIds) {
      await api.json('PUT', '/notices/$id/read');
    }
    await refresh();
  }

  Future<void> registerPushToken(
    String token, {
    String platform = 'android',
  }) async {
    await api.json(
      'POST',
      '/auth/push-token',
      body: {'token': token, 'platform': platform},
    );
  }

  Future<void> unregisterPushToken(String token) async {
    await api.json('DELETE', '/auth/push-token', body: {'token': token});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    unawaited(_connection?.cancel());
    super.dispose();
  }
}
