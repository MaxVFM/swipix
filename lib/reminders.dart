import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

enum Frequency { off, weekly, monthly }

class ReminderSettings {
  ReminderSettings({
    this.frequency = Frequency.off,
    this.weekday = DateTime.sunday,
    this.dayOfMonth = 1,
    this.time = const TimeOfDay(hour: 19, minute: 0),
  });

  Frequency frequency;
  int weekday; // 1 = Montag … 7 = Sonntag
  int dayOfMonth; // 1–28, damit jeder Monat ihn hat
  TimeOfDay time;

  static Future<ReminderSettings> load() async {
    final p = await SharedPreferences.getInstance();
    return ReminderSettings(
      frequency: Frequency.values[p.getInt('rem_freq') ?? 0],
      weekday: p.getInt('rem_weekday') ?? DateTime.sunday,
      dayOfMonth: p.getInt('rem_day') ?? 1,
      time: TimeOfDay(hour: p.getInt('rem_hour') ?? 19, minute: p.getInt('rem_min') ?? 0),
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('rem_freq', frequency.index);
    await p.setInt('rem_weekday', weekday);
    await p.setInt('rem_day', dayOfMonth);
    await p.setInt('rem_hour', time.hour);
    await p.setInt('rem_min', time.minute);
  }
}

class Reminders {
  static final _plugin = FlutterLocalNotificationsPlugin();

  // Erst bei Bedarf initialisieren, damit der App-Start nicht wartet.
  static final Future<void> _ready = _init();

  static Future<void> _init() async {
    tzdata.initializeTimeZones();
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
  }

  /// Plant die Erinnerung neu. Gibt false zurück, wenn Benachrichtigungen
  /// nicht erlaubt wurden.
  static Future<bool> schedule(ReminderSettings s) async {
    await _ready;
    await _plugin.cancelAll();
    if (s.frequency == Frequency.off) return true;

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final allowed = await android?.requestNotificationsPermission() ?? true;
    if (!allowed) return false;

    await _plugin.zonedSchedule(
      id: 1,
      title: 'Zeit zum Aufräumen 🧹',
      body: 'Neue Fotos warten darauf, sortiert zu werden.',
      scheduledDate: _next(s),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'reminder',
          'Erinnerungen',
          channelDescription: 'Erinnerung, neue Fotos zu sortieren',
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: s.frequency == Frequency.weekly
          ? DateTimeComponents.dayOfWeekAndTime
          : DateTimeComponents.dayOfMonthAndTime,
    );
    return true;
  }

  static tz.TZDateTime _next(ReminderSettings s) {
    final now = tz.TZDateTime.now(tz.local);
    // Tage/Monate über den Konstruktor addieren, damit die Uhrzeit auch
    // über eine Sommer-/Winterzeit-Umstellung hinweg stimmt.
    tz.TZDateTime at(int month, int day) =>
        tz.TZDateTime(tz.local, now.year, month, day, s.time.hour, s.time.minute);
    if (s.frequency == Frequency.weekly) {
      final day = now.day + (s.weekday - now.weekday) % 7;
      final d = at(now.month, day);
      return d.isAfter(now) ? d : at(now.month, day + 7);
    }
    final d = at(now.month, s.dayOfMonth);
    return d.isAfter(now) ? d : at(now.month + 1, s.dayOfMonth);
  }
}
