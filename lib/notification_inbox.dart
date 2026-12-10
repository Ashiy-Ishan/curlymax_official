import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'store.dart';

class NotificationInbox extends StatefulWidget {
  const NotificationInbox({
    super.key,
    required this.store,
    required this.onOpen,
  });
  final Store store;
  final void Function(RecordData) onOpen;
  @override
  State<NotificationInbox> createState() => _NotificationInboxState();
}

class _NotificationInboxState extends State<NotificationInbox> {
  final rows = <String, List<RecordData>>{'announcement': [], 'updates': []};
  final read = <String>{};
  final loading = <String>{};
  final more = <String, bool>{'announcement': true, 'updates': true};
  final errors = <String, String?>{};
  final generations = <String, int>{'announcement': 0, 'updates': 0};
  Timer? refreshDebounce;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(onCatalogChanged);
    unawaited(load('announcement', reset: true));
    unawaited(load('updates', reset: true));
  }

  void onCatalogChanged() {
    if (widget.store.loading) return;
    refreshDebounce?.cancel();
    refreshDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      unawaited(load('announcement', reset: true));
      unawaited(load('updates', reset: true));
    });
  }

  @override
  void dispose() {
    widget.store.removeListener(onCatalogChanged);
    refreshDebounce?.cancel();
    super.dispose();
  }

  Future<void> load(String section, {bool reset = false}) async {
    if (loading.contains(section) && !reset) return;
    final request = generations.update(section, (value) => value + 1);
    final identity = widget.store.db.auth.currentUser?.id;
    setState(() {
      loading.add(section);
      errors[section] = null;
    });
    try {
      final offset = reset ? 0 : rows[section]!.length;
      final query = widget.store.db.from('notifications').select();
      final filtered = section == 'announcement'
          ? query.eq('kind', 'announcement')
          : query.inFilter('kind', ['video', 'quiz']);
      final page = List<RecordData>.from(
        await filtered
            .order('created_at', ascending: false)
            .order('id')
            .range(offset, offset + 49)
            .timeout(const Duration(seconds: 20)),
      );
      var receipts = <RecordData>[];
      if (identity != null && page.isNotEmpty) {
        receipts = List<RecordData>.from(
          await widget.store.db
              .from('notification_reads')
              .select('notification_id')
              .eq('user_id', identity)
              .inFilter(
                'notification_id',
                page.map((row) => row['id']).toList(),
              )
              .timeout(const Duration(seconds: 20)),
        );
      }
      if (!mounted ||
          request != generations[section] ||
          widget.store.db.auth.currentUser?.id != identity) {
        return;
      }
      setState(() {
        if (reset) rows[section]!.clear();
        final known = rows[section]!.map((row) => row['id']).toSet();
        rows[section]!.addAll(page.where((row) => !known.contains(row['id'])));
        read.addAll(receipts.map((row) => row['notification_id'] as String));
        more[section] = page.length == 50;
      });
    } catch (_) {
      if (mounted && request == generations[section]) {
        setState(
          () => errors[section] =
              'Updates could not load. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted && request == generations[section]) {
        setState(() => loading.remove(section));
      }
    }
  }

  Future<void> markRead(String id) async {
    if (!widget.store.signedIn) return;
    try {
      await widget.store.markNotificationRead(id);
      if (mounted) setState(() => read.add(id));
    } catch (_) {
      // Opening public content does not depend on syncing the read receipt.
    }
  }

  Widget feed(String section) {
    final announcements = section == 'announcement';
    final items = rows[section]!;
    return RefreshIndicator(
      onRefresh: () => load(section, reset: true),
      child: ListView(
        key: PageStorageKey(section),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            announcements
                ? 'Creator announcements and upcoming event details.'
                : 'Published videos and quizzes. Push alerts are optional in Settings.',
          ),
          if (!widget.store.signedIn)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Sign in to synchronize read status across your devices.',
              ),
            ),
          if (loading.contains(section))
            const LinearProgressIndicator(
              semanticsLabel: 'Loading notifications',
            ),
          if (errors[section] != null) ...[
            Text(
              errors[section]!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton(
              onPressed: () => load(section, reset: items.isEmpty),
              child: const Text('Retry'),
            ),
          ],
          if (!loading.contains(section) &&
              errors[section] == null &&
              items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                announcements
                    ? 'No announcements yet.'
                    : 'No video or quiz updates yet.',
              ),
            ),
          for (final row in items)
            Card(
              child: ListTile(
                leading: Icon(
                  announcements
                      ? Icons.campaign_outlined
                      : row['kind'] == 'quiz'
                      ? Icons.quiz_outlined
                      : Icons.play_circle_outline,
                ),
                title: Text('${row['title'] ?? 'CURLYmax update'}'),
                subtitle: Text(
                  announcements
                      ? '${row['event_at'] == null ? 'Announcement' : 'Upcoming event'} · ${row['created_at'].toString().split('T').first}'
                      : '${row['kind'] == 'quiz' ? 'Quiz' : 'Video'} · ${row['created_at'].toString().split('T').first}',
                ),
                trailing: widget.store.signedIn && !read.contains(row['id'])
                    ? const Text('Unread')
                    : null,
                onTap: () {
                  unawaited(markRead(row['id']));
                  if (announcements) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            AnnouncementDetailScreen(announcement: row),
                      ),
                    );
                  } else {
                    Navigator.pop(context);
                    widget.onOpen({
                      'kind': row['kind'],
                      'item_id': row['item_id'],
                      'event_id': row['id'],
                    });
                  }
                },
              ),
            ),
          if (more[section] == true && items.isNotEmpty)
            TextButton(
              onPressed: loading.contains(section) ? null : () => load(section),
              child: const Text('Load more'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Announcements'),
            Tab(text: 'Videos & quizzes'),
          ],
        ),
      ),
      body: TabBarView(children: [feed('announcement'), feed('updates')]),
    ),
  );
}

class AnnouncementDetailScreen extends StatelessWidget {
  const AnnouncementDetailScreen({super.key, required this.announcement});
  final RecordData announcement;
  @override
  Widget build(BuildContext context) {
    final event = DateTime.tryParse(
      '${announcement['event_at'] ?? ''}',
    )?.toLocal();
    final link = Uri.tryParse('${announcement['link_url'] ?? ''}');
    final safeLink =
        link != null &&
        link.scheme == 'https' &&
        link.host.isNotEmpty &&
        link.userInfo.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Announcement')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${announcement['title'] ?? 'CURLYmax announcement'}',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 20),
                if (event != null) ...[
                  Text(
                    'Event time',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${MaterialLocalizations.of(context).formatFullDate(event)} · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(event))}',
                  ),
                  const SizedBox(height: 16),
                ],
                if ('${announcement['location'] ?? ''}'.isNotEmpty) ...[
                  Text(
                    'Location',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('${announcement['location']}'),
                  const SizedBox(height: 16),
                ],
                Text('${announcement['details'] ?? ''}'),
                if (safeLink) ...[
                  const SizedBox(height: 20),
                  OutlinedButton.icon(
                    onPressed: () async {
                      if (!await launchUrl(
                            link,
                            mode: LaunchMode.externalApplication,
                          ) &&
                          context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not open the event link.'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open event link'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
