import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:st_andrew_novena/notificationService.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'notification_service_test.mocks.dart';

@GenerateMocks([
  FlutterLocalNotificationsPlugin,
  AndroidFlutterLocalNotificationsPlugin,
  IOSFlutterLocalNotificationsPlugin,
  NotificationService,
])
void main() {
  late MockFlutterLocalNotificationsPlugin mockFlutterLocalNotificationsPlugin;
  late tz.Location newYork;

  setUp(() {
    tz.initializeTimeZones();
    newYork = tz.getLocation('America/New_York');
    tz.setLocalLocation(newYork);

    mockFlutterLocalNotificationsPlugin = MockFlutterLocalNotificationsPlugin();
    when(
      mockFlutterLocalNotificationsPlugin.zonedSchedule(
        id: anyNamed('id'),
        title: anyNamed('title'),
        body: anyNamed('body'),
        scheduledDate: anyNamed('scheduledDate'),
        notificationDetails: anyNamed('notificationDetails'),
        androidScheduleMode: anyNamed('androidScheduleMode'),
        payload: anyNamed('payload'),
        matchDateTimeComponents: anyNamed('matchDateTimeComponents'),
      ),
    ).thenAnswer((_) async {});
    when(mockFlutterLocalNotificationsPlugin.cancelAll())
        .thenAnswer((_) async {});
  });

  // Builds a service whose clock is fixed at 2026-12-03 hour:minute in New York.
  NotificationService serviceAt(int hour, [int minute = 0]) {
    final fixedNow = tz.TZDateTime(newYork, 2026, 12, 3, hour, minute);
    return NotificationService(
      plugin: mockFlutterLocalNotificationsPlugin,
      now: () => fixedNow,
    );
  }

  // Returns {id: scheduledDate} for every zonedSchedule call, and checks
  // that only the annual reminder repeats and every id is unique.
  Map<int, tz.TZDateTime> captureSchedules() {
    final captured = verify(
      mockFlutterLocalNotificationsPlugin.zonedSchedule(
        id: captureAnyNamed('id'),
        title: anyNamed('title'),
        body: anyNamed('body'),
        scheduledDate: captureAnyNamed('scheduledDate'),
        notificationDetails: anyNamed('notificationDetails'),
        androidScheduleMode: anyNamed('androidScheduleMode'),
        payload: anyNamed('payload'),
        matchDateTimeComponents: captureAnyNamed('matchDateTimeComponents'),
      ),
    ).captured;
    final result = <int, tz.TZDateTime>{};
    for (int i = 0; i < captured.length; i += 3) {
      final id = captured[i] as int;
      expect(
        captured[i + 2],
        id == annualReminderId ? DateTimeComponents.dateAndTime : null,
      );
      expect(result.containsKey(id), isFalse, reason: 'duplicate id $id');
      result[id] = captured[i + 1] as tz.TZDateTime;
    }
    return result;
  }

  tz.TZDateTime dec(int day, int hour) =>
      tz.TZDateTime(newYork, 2026, 12, day, hour);

  // Expected id for a notification `day` days from today at `slot` (7 a.m. + slot).
  int idFor(int day, int slot) => day * notificationsPerDay + slot;

  group('scheduleNotifications', () {
    test(
      'before 7 a.m. schedules every slot for the next 4 days as one-shots',
      () async {
        await serviceAt(6).scheduleNotifications();

        final schedules = captureSchedules();
        expect(schedules.keys.toSet(), Set.of(List.generate(60, (i) => i)));
        for (int day = 0; day < 4; day++) {
          for (int slot = 0; slot < 15; slot++) {
            expect(schedules[idFor(day, slot)], dec(3 + day, 7 + slot));
          }
        }
      },
    );

    test('mid-day skips the slots that have already passed today', () async {
      final now = tz.TZDateTime(newYork, 2026, 12, 3, 10, 30);
      await serviceAt(10, 30).scheduleNotifications();

      final schedules = captureSchedules();
      expect(schedules.length, 11 + 45);
      for (int slot = 0; slot < 4; slot++) {
        expect(schedules.containsKey(idFor(0, slot)), isFalse);
      }
      for (int slot = 4; slot < 15; slot++) {
        expect(schedules[idFor(0, slot)], dec(3, 7 + slot));
      }
      for (final time in schedules.values) {
        expect(time.isAfter(now), isTrue);
      }
    });

    test('after 9 p.m. schedules nothing for today', () async {
      await serviceAt(22).scheduleNotifications();

      final schedules = captureSchedules();
      expect(schedules.length, 45);
      for (final time in schedules.values) {
        expect(time.day, isNot(3));
      }
    });

    test('skipToday schedules only the following 3 days', () async {
      await serviceAt(10, 30).scheduleNotifications(skipToday: true);

      final schedules = captureSchedules();
      expect(schedules.length, 45);
      for (int day = 1; day < 4; day++) {
        for (int slot = 0; slot < 15; slot++) {
          expect(schedules[idFor(day, slot)], dec(3 + day, 7 + slot));
        }
      }
    });

    test('never exceeds the iOS cap of pending notifications', () async {
      expect(
        notificationDays * notificationsPerDay + 1,
        lessThanOrEqualTo(maxPendingNotifications),
      );

      // 06:00 is the worst case: every slot of every day is still ahead.
      await serviceAt(6).scheduleNotifications(annual: true);
      expect(captureSchedules(), hasLength(61));
    });

    test('rolls over month and year boundaries', () async {
      final fixedNow = tz.TZDateTime(newYork, 2026, 12, 30, 6);
      await NotificationService(
        plugin: mockFlutterLocalNotificationsPlugin,
        now: () => fixedNow,
      ).scheduleNotifications();

      final schedules = captureSchedules();
      expect(schedules.length, 60);
      for (int slot = 0; slot < 15; slot++) {
        expect(
          schedules[idFor(0, slot)],
          tz.TZDateTime(newYork, 2026, 12, 30, 7 + slot),
        );
        expect(
          schedules[idFor(1, slot)],
          tz.TZDateTime(newYork, 2026, 12, 31, 7 + slot),
        );
        expect(
          schedules[idFor(2, slot)],
          tz.TZDateTime(newYork, 2027, 1, 1, 7 + slot),
        );
        expect(
          schedules[idFor(3, slot)],
          tz.TZDateTime(newYork, 2027, 1, 2, 7 + slot),
        );
      }
    });
  });

  group('syncNotifications', () {
    test('when disabled, cancels all and schedules nothing', () async {
      SharedPreferences.setMockInitialValues({'notifications_enabled': false});

      await serviceAt(10, 30).syncNotifications();

      verify(mockFlutterLocalNotificationsPlugin.cancelAll()).called(1);
      verifyNever(
        mockFlutterLocalNotificationsPlugin.zonedSchedule(
          id: anyNamed('id'),
          title: anyNamed('title'),
          body: anyNamed('body'),
          scheduledDate: anyNamed('scheduledDate'),
          notificationDetails: anyNamed('notificationDetails'),
          androidScheduleMode: anyNamed('androidScheduleMode'),
          payload: anyNamed('payload'),
          matchDateTimeComponents: anyNamed('matchDateTimeComponents'),
        ),
      );
    });

    test('when enabled, cancels before scheduling', () async {
      SharedPreferences.setMockInitialValues({
        'notifications_enabled': true,
        'counter': 3,
        'last_updated': '2026-12-03 09:00:00.000',
      });

      await serviceAt(10, 30).syncNotifications();

      verifyInOrder([
        mockFlutterLocalNotificationsPlugin.cancelAll(),
        mockFlutterLocalNotificationsPlugin.zonedSchedule(
          id: anyNamed('id'),
          title: anyNamed('title'),
          body: anyNamed('body'),
          scheduledDate: anyNamed('scheduledDate'),
          notificationDetails: anyNamed('notificationDetails'),
          androidScheduleMode: anyNamed('androidScheduleMode'),
          payload: anyNamed('payload'),
          matchDateTimeComponents: anyNamed('matchDateTimeComponents'),
        ),
      ]);
    });

    // Separate from the ordering test: mockito's verifyInOrder marks calls
    // as verified, which would hide them from captureSchedules().
    test(
      'when enabled and prayers incomplete, schedules the rest of today',
      () async {
        SharedPreferences.setMockInitialValues({
          'notifications_enabled': true,
          'counter': 3,
          'last_updated': '2026-12-03 09:00:00.000',
        });

        await serviceAt(10, 30).syncNotifications();

        final schedules = captureSchedules();
        expect(schedules.length, 56);
        expect(schedules.values.where((t) => t.day == 3).length, 11);
      },
    );

    test('when enabled and prayers complete today, skips today', () async {
      SharedPreferences.setMockInitialValues({
        'notifications_enabled': true,
        'counter': 15,
        'last_updated': '2026-12-03 09:00:00.000',
      });

      await serviceAt(10, 30).syncNotifications();

      final schedules = captureSchedules();
      expect(schedules.length, 45);
      expect(schedules.values.where((t) => t.day == 3), isEmpty);
    });

    test('ignores a completed count from a previous day', () async {
      SharedPreferences.setMockInitialValues({
        'notifications_enabled': true,
        'counter': 15,
        'last_updated': '2026-12-02 20:00:00.000',
      });

      await serviceAt(10, 30).syncNotifications();

      final schedules = captureSchedules();
      expect(schedules.length, 56);
      expect(schedules.values.where((t) => t.day == 3).length, 11);
    });
  });

  group('annual reminder', () {
    test(
      'works without hourly reminders and uses local time across DST',
      () async {
        SharedPreferences.setMockInitialValues({annualReminderKey: true});
        final service = NotificationService(
          plugin: mockFlutterLocalNotificationsPlugin,
          now: () => tz.TZDateTime(newYork, 2026, 7, 1, 12),
        );

        await service.syncNotifications();

        expect(captureSchedules(), {
          annualReminderId: tz.TZDateTime(newYork, 2026, 11, 30, 7),
        });
      },
    );

    test(
      'at the start time, schedules next year rather than firing again',
      () async {
        SharedPreferences.setMockInitialValues({annualReminderKey: true});
        await NotificationService(
          plugin: mockFlutterLocalNotificationsPlugin,
          now: () => tz.TZDateTime(newYork, 2027, 11, 30, 7),
        ).syncNotifications();

        expect(captureSchedules(), {
          annualReminderId: tz.TZDateTime(newYork, 2028, 11, 30, 7),
        });
      },
    );

    test('replaces only the November 30 hourly slot at 7 a.m.', () async {
      SharedPreferences.setMockInitialValues({
        'notifications_enabled': true,
        annualReminderKey: true,
      });
      await NotificationService(
        plugin: mockFlutterLocalNotificationsPlugin,
        now: () => tz.TZDateTime(newYork, 2026, 11, 29, 6),
      ).syncNotifications();

      final schedules = captureSchedules();
      expect(schedules, hasLength(60));
      expect(
        schedules[annualReminderId],
        tz.TZDateTime(newYork, 2026, 11, 30, 7),
      );
      expect(schedules.containsKey(idFor(1, 0)), isFalse);
      expect(schedules[idFor(1, 1)], tz.TZDateTime(newYork, 2026, 11, 30, 8));
      expect(schedules[idFor(2, 0)], dec(1, 7));
      expect(schedules.values.toSet(), hasLength(60));
    });

    test('completing prayers leaves next year scheduled', () async {
      SharedPreferences.setMockInitialValues({
        'notifications_enabled': true,
        annualReminderKey: true,
        'counter': 15,
        'last_updated': '2026-12-03 09:00:00.000',
      });
      await serviceAt(10).syncNotifications();

      final schedules = captureSchedules();
      expect(schedules, hasLength(46));
      expect(
        schedules[annualReminderId],
        tz.TZDateTime(newYork, 2027, 11, 30, 7),
      );
      expect(schedules.values.where((t) => t.day == 3), isEmpty);
    });
  });

  group('notification details', () {
    test(
      'Android reminders time out within the hour and iOS ones are grouped',
      () async {
        await serviceAt(6).scheduleNotifications();

        final details = verify(
          mockFlutterLocalNotificationsPlugin.zonedSchedule(
            id: anyNamed('id'),
            title: anyNamed('title'),
            body: anyNamed('body'),
            scheduledDate: anyNamed('scheduledDate'),
            notificationDetails: captureAnyNamed('notificationDetails'),
            androidScheduleMode: anyNamed('androidScheduleMode'),
            payload: anyNamed('payload'),
            matchDateTimeComponents: anyNamed('matchDateTimeComponents'),
          ),
        ).captured;
        expect(details, hasLength(60));
        for (final NotificationDetails d
            in details.cast<NotificationDetails>()) {
          expect(d.android?.timeoutAfter, isNotNull);
          expect(d.android!.timeoutAfter!, lessThan(60 * 60 * 1000));
          expect(d.iOS?.threadIdentifier, isNotNull);
        }
      },
    );
  });

  group('initialize', () {
    test('does not ask for notification permission', () async {
      final mockAndroidPlugin = MockAndroidFlutterLocalNotificationsPlugin();
      when(
        mockFlutterLocalNotificationsPlugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >(),
      ).thenReturn(mockAndroidPlugin);
      when(
        mockFlutterLocalNotificationsPlugin.initialize(
          settings: anyNamed('settings'),
          onDidReceiveNotificationResponse: anyNamed(
            'onDidReceiveNotificationResponse',
          ),
        ),
      ).thenAnswer((_) async => true);

      await NotificationService(plugin: mockFlutterLocalNotificationsPlugin)
          .initialize();

      verifyNever(mockAndroidPlugin.requestNotificationsPermission());
      final InitializationSettings settings =
          verify(
                mockFlutterLocalNotificationsPlugin.initialize(
                  settings: captureAnyNamed('settings'),
                  onDidReceiveNotificationResponse: anyNamed(
                    'onDidReceiveNotificationResponse',
                  ),
                ),
              ).captured.single
              as InitializationSettings;
      expect(settings.iOS?.requestAlertPermission, isFalse);
      expect(settings.iOS?.requestBadgePermission, isFalse);
      expect(settings.iOS?.requestSoundPermission, isFalse);
    });
  });

  group('requestPermissions', () {
    late MockAndroidFlutterLocalNotificationsPlugin mockAndroidPlugin;
    late MockIOSFlutterLocalNotificationsPlugin mockIOSPlugin;

    setUp(() {
      mockAndroidPlugin = MockAndroidFlutterLocalNotificationsPlugin();
      mockIOSPlugin = MockIOSFlutterLocalNotificationsPlugin();
      // mockito matches stubs ignoring type arguments, so pick by type here
      final implementations = {
        AndroidFlutterLocalNotificationsPlugin: mockAndroidPlugin,
        IOSFlutterLocalNotificationsPlugin: mockIOSPlugin,
      };
      when(
        mockFlutterLocalNotificationsPlugin
            .resolvePlatformSpecificImplementation(),
      ).thenAnswer(
        (invocation) => implementations[invocation.typeArguments.single],
      );
    });

    test('asks on Android and iOS', () async {
      when(mockAndroidPlugin.requestNotificationsPermission())
          .thenAnswer((_) async => true);
      when(
        mockIOSPlugin.requestPermissions(
          alert: anyNamed('alert'),
          badge: anyNamed('badge'),
          sound: anyNamed('sound'),
          provisional: anyNamed('provisional'),
          critical: anyNamed('critical'),
          carPlay: anyNamed('carPlay'),
          providesAppNotificationSettings: anyNamed(
            'providesAppNotificationSettings',
          ),
        ),
      ).thenAnswer((_) async => true);

      await NotificationService(plugin: mockFlutterLocalNotificationsPlugin)
          .requestPermissions();

      verify(mockAndroidPlugin.requestNotificationsPermission()).called(1);
      verify(
        mockIOSPlugin.requestPermissions(alert: true, badge: true, sound: true),
      ).called(1);
    });

    test('a failed permission request does not escape', () async {
      when(mockAndroidPlugin.requestNotificationsPermission()).thenAnswer(
        (_) => Future.error(
          PlatformException(code: 'permissionRequestInProgress'),
        ),
      );
      when(
        mockIOSPlugin.requestPermissions(
          alert: anyNamed('alert'),
          badge: anyNamed('badge'),
          sound: anyNamed('sound'),
          provisional: anyNamed('provisional'),
          critical: anyNamed('critical'),
          carPlay: anyNamed('carPlay'),
          providesAppNotificationSettings: anyNamed(
            'providesAppNotificationSettings',
          ),
        ),
      ).thenAnswer((_) => Future.error(PlatformException(code: 'error')));

      // an error escaping here would fail the test
      await NotificationService(plugin: mockFlutterLocalNotificationsPlugin)
          .requestPermissions();

      verify(mockAndroidPlugin.requestNotificationsPermission()).called(1);
      verify(
        mockIOSPlugin.requestPermissions(alert: true, badge: true, sound: true),
      ).called(1);
    });
  });

  group('hasPermission', () {
    late MockAndroidFlutterLocalNotificationsPlugin mockAndroidPlugin;
    late MockIOSFlutterLocalNotificationsPlugin mockIOSPlugin;

    // stubs which platform implementation resolves (null for the other)
    void resolveTo(
      Type type,
      FlutterLocalNotificationsPlatform implementation,
    ) {
      when(
        mockFlutterLocalNotificationsPlugin
            .resolvePlatformSpecificImplementation(),
      ).thenAnswer(
        (invocation) =>
            invocation.typeArguments.single == type ? implementation : null,
      );
    }

    NotificationsEnabledOptions iosOptions({
      bool isEnabled = false,
      bool isProvisionalEnabled = false,
    }) => NotificationsEnabledOptions(
      isEnabled: isEnabled,
      isSoundEnabled: false,
      isAlertEnabled: false,
      isBadgeEnabled: false,
      isProvisionalEnabled: isProvisionalEnabled,
      isCriticalEnabled: false,
      isProvidesAppNotificationSettingsEnabled: false,
      isCarPlayEnabled: false,
    );

    Future<bool> hasPermission() =>
        NotificationService(plugin: mockFlutterLocalNotificationsPlugin)
            .hasPermission();

    setUp(() {
      mockAndroidPlugin = MockAndroidFlutterLocalNotificationsPlugin();
      mockIOSPlugin = MockIOSFlutterLocalNotificationsPlugin();
    });

    test('follows areNotificationsEnabled on Android', () async {
      resolveTo(AndroidFlutterLocalNotificationsPlugin, mockAndroidPlugin);
      when(mockAndroidPlugin.areNotificationsEnabled())
          .thenAnswer((_) async => false);
      expect(await hasPermission(), isFalse);
      when(mockAndroidPlugin.areNotificationsEnabled())
          .thenAnswer((_) async => true);
      expect(await hasPermission(), isTrue);
    });

    test('counts authorized and provisional on iOS', () async {
      resolveTo(IOSFlutterLocalNotificationsPlugin, mockIOSPlugin);
      when(mockIOSPlugin.checkPermissions())
          .thenAnswer((_) async => iosOptions());
      expect(await hasPermission(), isFalse);
      when(mockIOSPlugin.checkPermissions())
          .thenAnswer((_) async => iosOptions(isEnabled: true));
      expect(await hasPermission(), isTrue);
      when(mockIOSPlugin.checkPermissions())
          .thenAnswer((_) async => iosOptions(isProvisionalEnabled: true));
      expect(await hasPermission(), isTrue);
    });

    test('a failed check counts as permitted', () async {
      resolveTo(AndroidFlutterLocalNotificationsPlugin, mockAndroidPlugin);
      when(mockAndroidPlugin.areNotificationsEnabled())
          .thenAnswer((_) => Future.error(PlatformException(code: 'error')));
      expect(await hasPermission(), isTrue);
    });
  });

  group('cancelAllNotifications', () {
    test('calls cancelAll on the plugin', () async {
      await NotificationService(plugin: mockFlutterLocalNotificationsPlugin)
          .cancelAllNotifications();
      verify(mockFlutterLocalNotificationsPlugin.cancelAll()).called(1);
    });
  });
}
