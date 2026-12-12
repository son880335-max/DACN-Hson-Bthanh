import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../features/citizen/screens/c08_request_detail_waiting_screen.dart';
import '../../features/dispatch/dispatch_screen.dart';
import '../../features/rescue/screens/r12_assigned_task_detail_screen.dart';
import 'relief_repository.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {
    // Bỏ qua an toàn nếu Firebase chưa được cấu hình google-services.json.
  }
}

class PushNotificationService {
  static const String alertChannelId = 'flood_relief_alerts';
  static const String alertChannelName = 'Cảnh báo lũ & Tiến độ cứu trợ';
  static const String alertChannelDescription =
      'Thông báo khẩn cấp khi đội cứu hộ tiếp nhận yêu cầu hoặc có cảnh báo ngập lụt.';

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  bool _firebaseReady = false;
  String? _currentToken;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<RemoteMessage>? _openedSub;

  bool get isSupportedEnvironment {
    if (kIsWeb) return false;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  Future<void> initialize() async {
    if (_initialized || !isSupportedEnvironment) return;
    _initialized = true;

    try {
      const androidInit = AndroidInitializationSettings('@drawable/ic_notification');
      const initSettings = InitializationSettings(android: androidInit);
      await _localNotifications.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (response) {
          final requestId = response.payload?.trim() ?? '';
          if (requestId.isNotEmpty) {
            _navigateToRequest(requestId);
          }
        },
      );

      const channel = AndroidNotificationChannel(
        alertChannelId,
        alertChannelName,
        description: alertChannelDescription,
        importance: Importance.high,
      );
      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    } catch (_) {
      // Không chặn khởi động app nếu nền tảng không hỗ trợ local notifications.
    }

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _firebaseReady = true;
    } catch (_) {
      // App vẫn chạy bình thường khi chưa nạp google-services.json.
      _firebaseReady = false;
      return;
    }

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    _foregroundSub = FirebaseMessaging.onMessage.listen((message) {
      unawaited(_showForegroundNotification(message));
      if (reliefRepository.signedIn) {
        unawaited(reliefRepository.refresh());
      }
    });

    _openedSub = FirebaseMessaging.onMessageOpenedApp.listen(_handleOpenedMessage);

    try {
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleOpenedMessage(initial);
        });
      }
    } catch (_) {}

    _tokenSub = FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      _currentToken = token;
      if (reliefRepository.signedIn) {
        unawaited(_pushTokenToBackend(token));
      }
    });
  }

  Future<void> syncToken() async {
    if (!_firebaseReady || !reliefRepository.signedIn) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      _currentToken = token;
      await _pushTokenToBackend(token);
    } catch (_) {
      // Giữ im lặng khi ngoại tuyến; sẽ tự đồng bộ lại ở phiên sau.
    }
  }

  Future<void> unregisterCurrentToken() async {
    if (!_firebaseReady) return;
    final token = _currentToken;
    if (token == null || token.isEmpty) return;
    try {
      await reliefRepository.unregisterPushToken(token);
    } catch (_) {
      // Không chặn đăng xuất khi ngoại tuyến.
    }
  }

  Future<void> _pushTokenToBackend(String token) async {
    try {
      final platform =
          defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
      await reliefRepository.registerPushToken(token, platform: platform);
    } catch (_) {}
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final title =
        message.notification?.title ?? message.data['title']?.toString() ?? 'Cứu trợ lũ lụt';
    final body =
        message.notification?.body ?? message.data['body']?.toString() ?? '';
    if (body.isEmpty) return;
    final requestId = message.data['requestId']?.toString().trim() ?? '';

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        alertChannelId,
        alertChannelName,
        channelDescription: alertChannelDescription,
        importance: Importance.high,
        priority: Priority.high,
        icon: '@drawable/ic_notification',
        color: Color(0xFF176B64),
      ),
    );
    await _localNotifications.show(
      id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
      title: title,
      body: body,
      notificationDetails: details,
      payload: requestId.isNotEmpty ? requestId : null,
    );
  }

  void _handleOpenedMessage(RemoteMessage message) {
    final requestId = message.data['requestId']?.toString().trim() ?? '';
    if (requestId.isNotEmpty) {
      _navigateToRequest(requestId);
    }
  }

  void _navigateToRequest(String requestId) {
    final nav = appNavigatorKey.currentState;
    if (nav == null || !reliefRepository.signedIn) return;
    final role = (reliefRepository.account?['role'] ?? 'citizen').toString();
    final Widget destination = switch (role) {
      'rescue' => R12AssignedTaskDetailScreen(taskId: requestId),
      'admin' => DispatchDetail(
          item: {
            'id': requestId,
            'revision': 1,
            'status': 'waiting',
            'urgency': 'Khẩn cấp',
            'people': 1,
            'types': const <String>[],
          },
          mode: 'admin',
        ),
      _ => C08RequestDetailWaitingScreen(requestId: requestId),
    };
    nav.push(MaterialPageRoute(builder: (_) => destination));
  }

  Future<void> dispose() async {
    await _tokenSub?.cancel();
    await _foregroundSub?.cancel();
    await _openedSub?.cancel();
  }
}

final PushNotificationService pushNotificationService =
    PushNotificationService();
