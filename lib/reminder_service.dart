import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as timezone_data;
import 'package:timezone/timezone.dart' as timezone;

class DailyExpenseReminderService {
  static const _reminderId = 4107;
  static const _channelId = 'daily_expense_reminder';
  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    timezone_data.initializeTimeZones();
    final localZone = await FlutterTimezone.getLocalTimezone();
    timezone.setLocalLocation(timezone.getLocation(localZone));

    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      linux: LinuxInitializationSettings(defaultActionName: 'Open FinTrack'),
      windows: WindowsInitializationSettings(
        appName: 'FinTrack',
        appUserModelId: 'com.example.fintrack',
        guid: 'c4861f64-6399-4d2f-ae69-3cd143516e3a',
      ),
    );
    await _notifications.initialize(settings);
    _initialized = true;
  }

  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return true;
    final android = _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return (await android?.requestNotificationsPermission()) ?? false;
  }

  Future<void> scheduleDaily({required int hour, required int minute}) async {
    if (!_initialized) await initialize();
    if (!Platform.isAndroid) return;

    final now = timezone.TZDateTime.now(timezone.local);
    var next = timezone.TZDateTime(
      timezone.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (!next.isAfter(now)) {
      next = timezone.TZDateTime(
        timezone.local,
        now.year,
        now.month,
        now.day + 1,
        hour,
        minute,
      );
    }

    await _notifications.zonedSchedule(
      _reminderId,
      'Track today’s expenses',
      'Add today’s expenses to keep your FinTrack streak going.',
      next,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          'Daily expense reminder',
          channelDescription: 'A daily reminder to record today’s expenses.',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  Future<void> cancelDaily() async {
    if (!_initialized) await initialize();
    await _notifications.cancel(_reminderId);
  }

  Future<void> showWhileAppIsOpen() async {
    if (!_initialized) await initialize();
    await _notifications.show(
      _reminderId,
      'Track today’s expenses',
      'Add today’s expenses to keep your FinTrack streak going.',
      const NotificationDetails(
        linux: LinuxNotificationDetails(),
        windows: WindowsNotificationDetails(),
      ),
    );
  }
}
