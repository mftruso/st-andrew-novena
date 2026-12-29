import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:st_andrew_novena/appTheme.dart';
import 'package:st_andrew_novena/notificationService.dart';

import 'main.dart'; // need for getIt

class SettingsPage extends StatefulWidget {
  SettingsPage({Key? key}) : super(key: key);

  @override
  _SettingPagesState createState() => _SettingPagesState();
}

class _SettingPagesState extends State<SettingsPage> {
  bool _notificationsEnabled = false;
  bool _annualReminderEnabled = false;

  Future _initializeSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _notificationsEnabled = prefs.getBool('notifications_enabled') ?? false;
      _annualReminderEnabled = prefs.getBool(annualReminderKey) ?? false;
    });
    await _turnOffIfNotPermitted();
  }

  Future<void> _setReminder(bool value, {required bool annual}) async {
    setState(() {
      if (annual) {
        _annualReminderEnabled = value;
      } else {
        _notificationsEnabled = value;
      }
    });
    if (!value) _showToast(context, false, annual: annual);

    final key = annual ? annualReminderKey : 'notifications_enabled';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
    if (value) {
      // Not awaited: the dialog can stay up. iOS drops notifications
      // scheduled before permission is granted, so resync once it's answered.
      getIt<NotificationService>().requestPermissions().then((_) async {
        if (await _turnOffIfNotPermitted()) {
          return;
        }
        await getIt<NotificationService>().syncNotifications();
        // unless it was switched back off while the dialog was up
        if (mounted && (prefs.getBool(key) ?? false)) {
          _showToast(context, true, annual: annual);
        }
      });
    }
    await getIt<NotificationService>().syncNotifications();
  }

  /// Turns notifications off (and resyncs) if they're on but the OS doesn't
  /// allow them: the prompt was denied, or permission was revoked in system
  /// settings. Returns whether it turned them off.
  Future<bool> _turnOffIfNotPermitted() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled =
        (prefs.getBool('notifications_enabled') ?? false) ||
        (prefs.getBool(annualReminderKey) ?? false);
    if (!enabled || await getIt<NotificationService>().hasPermission()) {
      return false;
    }
    await prefs.setBool('notifications_enabled', false);
    await prefs.setBool(annualReminderKey, false);
    await getIt<NotificationService>().syncNotifications();
    if (!mounted) {
      return true;
    }
    setState(() {
      _notificationsEnabled = false;
      _annualReminderEnabled = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Notifications are turned off for this app in system settings',
        ),
      ),
    );
    return true;
  }

  @override
  void initState() {
    super.initState();
    _initializeSettings();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Settings'),
        automaticallyImplyLeading: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context, false),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxContentWidth),
          child: ListView(
            padding: const EdgeInsets.all(10),
            children: [
              ListTile(
                title: Text('Hourly notifications'),
                subtitle: Text(
                  'Remind me every hour from 7 a.m. to 9 p.m. until I have prayed 15 times that day.',
                ),
                trailing: Switch(
                  key: const ValueKey('hourly-reminders'),
                  value: _notificationsEnabled,
                  onChanged: (value) => _setReminder(value, annual: false),
                ),
              ),
              ListTile(
                title: Text('Annual reminder'),
                subtitle: Text(
                  'Remind me to begin the St. Andrew Novena every November 30 at 7 a.m.',
                ),
                trailing: Switch(
                  key: const ValueKey('annual-reminder'),
                  value: _annualReminderEnabled,
                  onChanged: (value) => _setReminder(value, annual: true),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showToast(BuildContext context, bool enabled, {required bool annual}) {
    final name = annual ? 'Annual reminder' : 'Hourly notifications';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("$name ${enabled ? 'enabled' : 'disabled'}")),
    );
  }
}
