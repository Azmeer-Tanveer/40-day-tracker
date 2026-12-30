import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

final notes = FlutterLocalNotificationsPlugin();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await notes.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  runApp(MaterialApp(
      title: '40 Days',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1F6F5C)),
      darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF1F6F5C), brightness: Brightness.dark),
      home: const Home()));
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  Map<String, dynamic>? s;

  static Map<String, dynamic> fresh() => {
        'start': null, 'hour': 21, 'minute': 0, 'closed': 0, 'extra': 0,
        'ticks': {}, 'passes': [], 'punish': [],
        'tasks': [
          {'name': 'Workout 30 minutes', 'pen': '30 extra squats'},
          {'name': 'Read 10 pages', 'pen': '10 extra pages'},
          {'name': 'Drink 3 litres of water', 'pen': '15 minute walk'},
          {'name': 'Sleep by 11 PM', 'pen': 'No social media for a day'},
        ],
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && s != null) save();
  }

  Future<void> load() async {
    final raw = (await SharedPreferences.getInstance()).getString('data');
    s = raw == null ? fresh() : jsonDecode(raw);
    await notes.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    await save();
  }

  // A day ends at 3 AM.
  DateTime get appDay {
    final n = DateTime.now().subtract(const Duration(hours: 3));
    return DateTime(n.year, n.month, n.day);
  }

  DateTime get start => DateTime.parse(s!['start']);
  int get today => DateTime.utc(appDay.year, appDay.month, appDay.day)
      .difference(DateTime.utc(start.year, start.month, start.day)).inDays;
  int get length => 40 + (s!['extra'] as int);
  DateTime at(int day, int h, [int m = 0]) =>
      DateTime(start.year, start.month, start.day + day, h, m);
  List ticks(int d) => (s!['ticks'] as Map).putIfAbsent('$d', () => []);
  bool complete(int d) => s!['passes'].contains(d) || ticks(d).length == s!['tasks'].length;

  // Closes days after noon the next day, then adds days for late punishments.
  void settle() {
    if (s!['start'] == null) return;
    final now = DateTime.now();
    while (s!['closed'] < length && !now.isBefore(at(s!['closed'] + 1, 12))) {
      final int d = s!['closed'];
      if (!complete(d)) {
        for (var i = 0; i < s!['tasks'].length; i++) {
          if (!ticks(d).contains(i)) {
            s!['punish'].add({
              'day': d, 'text': s!['tasks'][i]['pen'], 'done': false, 'late': false,
              'due': DateTime(appDay.year, appDay.month, appDay.day + 1, 3).toIso8601String(),
            });
          }
        }
      }
      s!['closed'] = d + 1;
    }
    for (final p in s!['punish']) {
      if (!p['done'] && !p['late'] && now.isAfter(DateTime.parse(p['due']))) {
        p['late'] = true;
        s!['extra']++;
      }
    }
  }

  Future<void> save() async {
    settle();
    if (mounted) setState(() {});
    await (await SharedPreferences.getInstance()).setString('data', jsonEncode(s));
    await remind();
  }

  Future<void> remind() async {
    await notes.cancelAll();
    if (s!['start'] == null) return;
    const details = NotificationDetails(android: AndroidNotificationDetails(
        'daily', 'Daily reminders', importance: Importance.high, priority: Priority.high));
    final pending = s!['punish'].where((p) => !p['done']).length;
    Future<void> add(int id, DateTime when, String body) async {
      if (!when.isAfter(DateTime.now())) return;
      await notes.zonedSchedule(id, '40 Days', body, tz.TZDateTime.from(when, tz.UTC), details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);
    }
    for (var d = today; d < length; d++) {
      final h = s!['hour'] as int;
      // Times before 3 AM belong to the next calendar date.
      if (d != today || !complete(d)) {
        await add(d * 2, at(h < 3 ? d + 1 : d, h, s!['minute']), 'Tick off today’s tasks.');
      }
      if (pending > 0) await add(d * 2 + 1, at(d, 9), 'You have $pending punishment(s) to finish.');
    }
  }

  Future<bool> confirm(String q) async => await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(content: Text(q), actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Yes')),
          ])) ?? false;

  Future<String?> ask(String title, [String initial = '']) {
    var v = initial;
    return showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
                title: Text(title),
                content: TextFormField(initialValue: initial, autofocus: true, onChanged: (x) => v = x),
                actions: [TextButton(onPressed: () => Navigator.pop(c, v.trim()), child: const Text('Save'))]));
  }

  Future<void> editTask([int? i]) async {
    final old = i == null ? null : s!['tasks'][i];
    final name = await ask('Task', old?['name'] ?? '');
    if (name == null || name.isEmpty) return;
    final pen = await ask('Punishment if missed', old?['pen'] ?? '');
    if (pen == null || pen.isEmpty) return;
    final t = {'name': name, 'pen': pen};
    i == null ? s!['tasks'].add(t) : s!['tasks'][i] = t;
    save();
  }

  Future<void> restore() async {
    final text = await ask('Paste your backup');
    if (text == null) return;
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      if (data['tasks'] is! List || data['punish'] is! List) throw const FormatException();
      s = data;
      save();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That is not a valid backup.')));
    }
  }

  Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(t, style: Theme.of(context).textTheme.titleLarge));

  List<Widget> setup() => [
        head('Your daily tasks'),
        for (var i = 0; i < s!['tasks'].length; i++)
          ListTile(
              title: Text(s!['tasks'][i]['name']),
              subtitle: Text('If missed: ${s!['tasks'][i]['pen']}'),
              onTap: () => editTask(i),
              trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: s!['tasks'].length == 1 ? null : () { s!['tasks'].removeAt(i); save(); })),
        TextButton(onPressed: editTask, child: const Text('Add task')),
        Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
                onPressed: () async {
                  if (await confirm('Start today? Tasks lock until the challenge ends.')) {
                    s!['start'] = appDay.toIso8601String();
                    save();
                  }
                },
                child: const Text('Start 40 days'))),
      ];

  List<Widget> day(int d, String title) => [
        head(title),
        for (var i = 0; i < s!['tasks'].length; i++)
          CheckboxListTile(
              title: Text(s!['tasks'][i]['name']),
              value: ticks(d).contains(i),
              onChanged: (v) {
                if (d < s!['closed']) return;
                v! ? ticks(d).add(i) : ticks(d).remove(i);
                save();
              }),
        if (!s!['passes'].contains(d))
          TextButton(
              onPressed: s!['passes'].length >= 3 ? null : () async {
                if (await confirm('Use a pass for this day? This cannot be undone.')) {
                  s!['passes'].add(d);
                  save();
                }
              },
              child: Text('Use a pass (${3 - s!['passes'].length} left)'))
        else
          const ListTile(title: Text('Pass used')),
      ];

  List<Widget> challenge() {
    final due = s!['punish'].where((p) => !p['done']).toList();
    final finished = s!['closed'] >= length && due.isEmpty;
    return [
      head(finished ? 'Challenge complete' : today < length ? 'Day ${today + 1} of $length' : 'Finish what is left'),
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (var d = 0; d < length; d++)
              CircleAvatar(
                  radius: 15,
                  backgroundColor: s!['passes'].contains(d) ? Colors.amber
                      : complete(d) ? Colors.green
                      : d < s!['closed'] ? Colors.red : Colors.grey.shade400,
                  child: Text('${d + 1}', style: const TextStyle(fontSize: 11, color: Colors.black)))
          ])),
      if (due.isNotEmpty) head('Punishments'),
      for (final p in due)
        CheckboxListTile(
            value: false,
            title: Text(p['text']),
            subtitle: Text('Missed on day ${p['day'] + 1}. ${p['late'] ? 'Overdue, 1 day added' : 'Due by 3 AM tonight'}'),
            onChanged: (_) async {
              if (await confirm('Have you really done it?')) { p['done'] = true; save(); }
            }),
      if (today > 0 && today - 1 >= s!['closed'] && today - 1 < length) ...day(today - 1, 'Yesterday (closes at noon)'),
      if (today >= 0 && today < length) ...day(today, 'Today'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (s == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(title: const Text('40 Days'), actions: [
        IconButton(
            tooltip: 'Reminder time',
            icon: const Icon(Icons.alarm),
            onPressed: () async {
              final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: s!['hour'], minute: s!['minute']));
              if (t != null) { s!['hour'] = t.hour; s!['minute'] = t.minute; save(); }
            }),
        PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'copy') await Clipboard.setData(ClipboardData(text: jsonEncode(s)));
              if (v == 'restore') await restore();
              if (v == 'reset' && await confirm('Erase all progress?')) { s = fresh(); save(); }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'copy', child: Text('Copy backup')),
              PopupMenuItem(value: 'restore', child: Text('Restore backup')),
              PopupMenuItem(value: 'reset', child: Text('Reset challenge')),
            ]),
      ]),
      body: ListView(children: s!['start'] == null ? setup() : challenge()),
    );
  }
}
