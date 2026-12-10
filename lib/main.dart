import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'config.dart';
import 'brand.dart';
import 'app_theme.dart';
import 'user_guide.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';
import 'store.dart';
import 'quiz_screen.dart';
import 'notifications.dart';
import 'notification_inbox.dart';
import 'privacy_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  String? configError = AppConfig.validateSupabase();
  if (configError == null) {
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        anonKey: AppConfig.supabaseKey,
        authOptions: FlutterAuthClientOptions(
          detectSessionInUriPredicate: AppConfig.isAuthCallback,
        ),
      );
    } catch (_) {
      configError =
          'Unable to initialize the account connection. Check the public client configuration.';
    }
  }
  final store = Store(await SharedPreferences.getInstance());
  runApp(CurlyApp(store: store, configError: configError));
}

class CurlyApp extends StatefulWidget {
  const CurlyApp({super.key, required this.store, this.configError});
  final Store store;
  final String? configError;
  @override
  State<CurlyApp> createState() => _CurlyAppState();
}

class _CurlyAppState extends State<CurlyApp> with WidgetsBindingObserver {
  final nav = GlobalKey<NavigatorState>();
  final notifications = Notifications();
  late final appearance = AppAppearance(widget.store.prefs);
  bool ready = false, routing = false;
  bool enteredAsGuest = false;
  bool guideSeen = false;
  Store get store => widget.store;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.configError == null) {
      store.onPrivateSessionEnded = () =>
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() => enteredAsGuest = false);
              nav.currentState?.popUntil((route) => route.isFirst);
            }
          });
      store.onAuthenticated = () =>
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
            consumePending();
          });
      unawaited(start());
    }
  }

  Future<void> start() async {
    guideSeen = store.prefs.getBool('viewer_guide_seen') ?? false;
    await store.init();
    ready = true;
    await notifications.init((d) async {
      await store.remember(d);
      if (ready) await consumePending(allowGuest: true);
    });
    await consumePending(allowGuest: true);
    if (mounted) setState(() {});
  }

  Future<void> finishGuide() async {
    await store.prefs.setBool('viewer_guide_seen', true);
    if (!mounted) return;
    setState(() => guideSeen = true);
    if (!store.prefs.containsKey('notification_offer_seen') &&
        notifications.available) {
      WidgetsBinding.instance.addPostFrameCallback((_) => offerNotifications());
    }
  }

  Future<void> offerNotifications() async {
    if (!mounted || !notifications.available) return;
    await store.prefs.setBool('notification_offer_seen', true);
    final chosen = await showDialog<bool>(
      context: nav.currentContext ?? context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Get new video and quiz alerts?'),
        content: const Text(
          'Allow CURLYmax to notify you when new videos or quizzes are published. Change this any time in Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Allow alerts'),
          ),
        ],
      ),
    );
    if (chosen == true && mounted) {
      try {
        final enabled = await notifications.enable(true);
        if (!enabled && mounted) {
          notice(
            nav.currentContext ?? context,
            'Notification permission was not granted. You can enable it in Settings.',
          );
        }
      } catch (_) {
        if (mounted) {
          notice(
            nav.currentContext ?? context,
            'Could not start alerts. Check your connection and retry in Settings.',
          );
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && ready) {
      unawaited(store.refresh());
      unawaited(consumePending());
      unawaited(notifications.syncPermission().catchError((_) {}));
    }
  }

  Future<void> consumePending({bool allowGuest = false}) async {
    final d = store.pending;
    if (d == null ||
        routing ||
        nav.currentState == null ||
        (!store.signedIn && !allowGuest)) {
      return;
    }
    routing = true;
    try {
      if (d['kind'] == 'announcement') {
        RecordData? announcement;
        try {
          announcement = await store.announcement('${d['item_id']}');
        } catch (_) {
          notice(
            nav.currentContext!,
            'Announcement saved. Reconnect and try again.',
          );
          return;
        }
        if (announcement == null) {
          await store.clearPending();
          notice(
            nav.currentContext!,
            'This announcement is no longer published.',
          );
          return;
        }
        await store.clearPending();
        if (store.signedIn && d['event_id'] is String) {
          unawaited(
            store.markNotificationRead(d['event_id']).catchError((_) {}),
          );
        }
        nav.currentState!.popUntil((route) => route.isFirst);
        nav.currentState!.push(
          MaterialPageRoute(
            builder: (_) =>
                AnnouncementDetailScreen(announcement: announcement!),
          ),
        );
        return;
      }
      await store.refresh();
      final kind = d['kind'] ?? 'video';
      RecordData? quiz;
      String? videoId = d['video_id'] as String?;
      if (kind == 'quiz') {
        quiz = store.quizzes.where((q) => q['id'] == d['item_id']).firstOrNull;
        videoId = quiz?['video_id'];
      } else {
        videoId ??= d['item_id'] as String?;
      }
      final video = store.videos.where((v) => v['id'] == videoId).firstOrNull;
      if (video == null) {
        if (store.error != null) {
          notice(
            nav.currentContext!,
            'Destination saved. Reconnect and try again.',
          );
          return;
        }
        await store.clearPending();
        notice(nav.currentContext!, 'This item is no longer published.');
        return;
      }
      if ((kind == 'quiz' || d['tab'] == 1) && !store.signedIn) {
        nav.currentState!.push(
          MaterialPageRoute(builder: (_) => AuthScreen(store: store)),
        );
        return;
      }
      await store.clearPending();
      if (store.signedIn && d['event_id'] is String) {
        unawaited(store.markNotificationRead(d['event_id']).catchError((_) {}));
      }
      nav.currentState!.popUntil((r) => r.isFirst);
      nav.currentState!.push(
        MaterialPageRoute(
          builder: (_) => VideoScreen(
            store: store,
            video: video,
            initialTab: d['tab'] as int? ?? (kind == 'quiz' ? 2 : 0),
            openQuiz: quiz,
          ),
        ),
      );
    } finally {
      routing = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    notifications.dispose();
    appearance.dispose();
    store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppearanceScope(
    appearance: appearance,
    child: ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, mode, _) => MaterialApp(
        title: 'CURLYmax',
        navigatorKey: nav,
        debugShowCheckedModeBanner: false,
        theme: curlyTheme(Brightness.light),
        darkTheme: curlyTheme(Brightness.dark),
        themeMode: mode,
        home: widget.configError != null
            ? ConfigurationScreen(details: widget.configError!)
            : !store.signedIn && !enteredAsGuest
            ? WelcomeScreen(
                onGuest: () => setState(() => enteredAsGuest = true),
                onSignIn: () => nav.currentState?.push(
                  MaterialPageRoute(
                    builder: (_) => AuthScreen(
                      store: store,
                      onGuest: () {
                        setState(() => enteredAsGuest = true);
                        nav.currentState?.pop();
                      },
                    ),
                  ),
                ),
              )
            : !guideSeen
            ? UserGuide(onDone: finishGuide)
            : Home(
                store: store,
                notifications: notifications,
                onNotificationOpen: (destination) async {
                  await store.remember(destination);
                  await consumePending(allowGuest: true);
                },
              ),
      ),
    ),
  );
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.onGuest,
    required this.onSignIn,
  });
  final VoidCallback onGuest, onSignIn;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: CurlymaxMark(size: 104)),
                const SizedBox(height: 28),
                Text(
                  'Watch. Learn. Keep going.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: 12),
                Text(
                  'Explore CURLYmax videos for free. Sign in to save private notes across devices and take video quizzes.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 28),
                FilledButton.icon(
                  onPressed: onSignIn,
                  icon: const Icon(Icons.login),
                  label: const Text('Sign in or create account'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: onGuest,
                  child: const Text('Continue as guest'),
                ),
                const SizedBox(height: 12),
                Text(
                  'Guests can watch published videos. Notes and quizzes need an account.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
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

class ConfigurationScreen extends StatelessWidget {
  const ConfigurationScreen({super.key, required this.details});
  final String details;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CurlymaxMark(size: 96),
                const SizedBox(height: 24),
                Text(
                  'CURLYmax',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: 16),
                const Text(
                  'This installation is not connected yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Install a configured build from the channel owner to browse videos and sign in.',
                  textAlign: TextAlign.center,
                ),
                if (kDebugMode) ...[
                  const SizedBox(height: 24),
                  SelectableText(
                    details,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const SelectableText(
                    'flutter run --dart-define-from-file=config/live.json',
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<void> attempt(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (_) {
    if (context.mounted) {
      notice(
        context,
        'Couldn’t complete that action. Check your connection and try again.',
      );
    }
  }
}

Widget label(String text) => Builder(
  builder: (context) => Text(
    text,
    style: TextStyle(
      color: Theme.of(context).colorScheme.primary,
      fontSize: 12,
      fontWeight: FontWeight.w800,
      letterSpacing: 2,
    ),
  ),
);

String videoCountLabel(int count) => count == 1 ? '1 video' : '$count videos';

typedef QuizScoreTotals = ({
  int quizzesCompleted,
  int attempts,
  int correct,
  int wrong,
  int points,
  int accuracy,
});

QuizScoreTotals quizScoreTotals(List<RecordData> attempts) {
  final completed = <Object>{};
  var correct = 0, wrong = 0, points = 0;
  for (final attempt in attempts) {
    if (attempt['quiz_id'] != null) completed.add(attempt['quiz_id']);
    final rawTotal = (attempt['total'] as num?)?.toInt() ?? 0;
    final total = rawTotal < 0 ? 0 : rawTotal;
    final score = ((attempt['score'] as num?)?.toInt() ?? 0).clamp(0, total);
    correct += score;
    wrong += total - score;
    final earned = (attempt['points'] as num?)?.toInt() ?? 0;
    if (earned > 0) points += earned;
  }
  final answered = correct + wrong;
  return (
    quizzesCompleted: completed.length,
    attempts: attempts.length,
    correct: correct,
    wrong: wrong,
    points: points,
    accuracy: answered == 0 ? 0 : (correct * 100 / answered).round(),
  );
}

String? channelLogoUrl(RecordData? channel) {
  for (final field in ['avatar_url', 'youtube_avatar_url']) {
    final value = channel?[field];
    if (value is! String || value.trim().isEmpty) continue;
    final uri = Uri.tryParse(value.trim());
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return uri.toString();
    }
  }
  return null;
}

class ChannelAvatar extends StatelessWidget {
  const ChannelAvatar({super.key, required this.channel, this.radius = 18});
  final RecordData? channel;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final name = '${channel?['name'] ?? 'CURLYmax'}'.trim();
    final words = name.split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
    final initials = words
        .take(2)
        .map((word) => word.characters.first)
        .join()
        .toUpperCase();
    final url = channelLogoUrl(channel);
    final fallback = Center(
      child: Text(
        initials.isEmpty ? 'C' : initials,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontSize: radius * .7,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: radius * 2,
          child: ColoredBox(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: url is String && Uri.tryParse(url)?.scheme == 'https'
                ? Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, e, st) => fallback,
                  )
                : fallback,
          ),
        ),
      ),
    );
  }
}

class ChannelStatusRing extends StatelessWidget {
  const ChannelStatusRing({
    super.key,
    required this.channel,
    required this.loading,
    required this.error,
  });
  final RecordData? channel;
  final bool loading;
  final String? error;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: loading
          ? 'Refreshing channel library'
          : error == null
          ? 'Channel library connected'
          : 'Channel updates unavailable',
      child: SizedBox.square(
        dimension: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.square(
              dimension: 44,
              child: CircularProgressIndicator(
                key: const Key('channel-status-ring'),
                value: loading && !reducedMotion
                    ? null
                    : loading
                    ? .75
                    : 1,
                strokeWidth: 2.5,
                color: error == null || loading ? scheme.primary : scheme.error,
                backgroundColor: scheme.outlineVariant,
              ),
            ),
            Center(child: ChannelAvatar(channel: channel)),
          ],
        ),
      ),
    );
  }
}

class Home extends StatefulWidget {
  const Home({
    super.key,
    required this.store,
    required this.notifications,
    this.onNotificationOpen,
  });
  final Store store;
  final Notifications notifications;
  final void Function(RecordData)? onNotificationOpen;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String? channel, section, playlist;
  String? _attemptsUser;
  Future<List<RecordData>>? _attemptsFuture;
  int selectedTab = 0;
  bool get browsingPlaylists => selectedTab == 1;
  PlaylistOrder playlistOrder = PlaylistOrder.youtube;
  Store get store => widget.store;
  String get _channelPreference => 'selected_channel:${store.backendUrl}';
  List<RecordData> get activeChannels =>
      store.channels.where((c) => c['active'] != false).toList();
  @override
  void initState() {
    super.initState();
    channel = store.prefs.getString(_channelPreference);
  }

  Future<void> chooseChannel() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: AnimatedBuilder(
          animation: store,
          builder: (context, _) {
            final channels = activeChannels;
            final selected = channels.any((c) => c['id'] == channel)
                ? channel
                : channels.firstOrNull?['id'];
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
                    child: Text(
                      'Choose a channel',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (channels.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Channels will appear here when they are published.',
                      ),
                    ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: channels.length,
                      itemBuilder: (context, index) {
                        final item = channels[index];
                        return ListTile(
                          leading: ChannelAvatar(channel: item, radius: 24),
                          title: Text(item['name'] ?? 'Channel'),
                          subtitle: Text(item['handle'] ?? ''),
                          selected: item['id'] == selected,
                          trailing: item['id'] == selected
                              ? Icon(
                                  Icons.check_circle,
                                  color: Theme.of(context).colorScheme.primary,
                                )
                              : null,
                          onTap: () =>
                              Navigator.pop(sheetContext, item['id'] as String),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    if (!mounted ||
        chosen == null ||
        !activeChannels.any((c) => c['id'] == chosen)) {
      return;
    }
    setState(() {
      channel = chosen;
      section = null;
      playlist = null;
    });
    await store.prefs.setString(_channelPreference, chosen);
  }

  Future<void> showChannelConnectionDialog() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.fromLTRB(16, 64, 16, 16),
        title: const Text('Channel updates unavailable'),
        content: Text(store.error ?? 'Check your connection and try again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'channels'),
            child: const Text('Choose channel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, 'retry'),
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'retry') {
      unawaited(store.refresh());
    } else if (choice == 'channels') {
      await chooseChannel();
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: store,
    builder: (context, _) {
      final user = store.db.auth.currentUser?.id;
      if (!store.signedIn || user != _attemptsUser) {
        _attemptsUser = user;
        _attemptsFuture = null;
      }
      final selectedChannel = activeChannels.any((c) => c['id'] == channel)
          ? channel
          : activeChannels.firstOrNull?['id'];
      final sections = store.sections
          .where((s) => s['channel_id'] == selectedChannel)
          .toList();
      final selectedSection = sections.any((s) => s['id'] == section)
          ? section
          : null;
      final channelPlaylists = store.playlists
          .where((p) => p['channel_id'] == selectedChannel)
          .toList();
      final selectedPlaylist = playlist == 'all'
          ? null
          : channelPlaylists.any((p) => p['id'] == playlist)
          ? playlist
          : channelPlaylists.firstOrNull?['id'];
      final channelVideos = store.channelUploads(selectedChannel);
      final popular = store.popularUploads(selectedChannel).take(3).toList();
      final videos = browsingPlaylists && channelPlaylists.isEmpty
          ? <RecordData>[]
          : store.channelUploads(
              selectedChannel,
              playlistId: browsingPlaylists ? selectedPlaylist : null,
              sectionId: browsingPlaylists ? null : selectedSection,
            );
      if (browsingPlaylists && selectedPlaylist != null) {
        sortPlaylistVideos(
          videos,
          store.playlistVideos,
          selectedPlaylist,
          playlistOrder,
        );
      }
      return Scaffold(
        appBar: selectedTab == 3
            ? null
            : AppBar(
                title: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'CURLY',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -1,
                        ),
                      ),
                      TextSpan(
                        text: 'max',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  IconButton(
                    tooltip: 'Search learning content',
                    icon: const Icon(Icons.search),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SearchScreen(
                          store: store,
                          selectedChannel: selectedChannel,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Notifications',
                    icon: const Icon(Icons.notifications_outlined),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => NotificationInbox(
                          store: store,
                          onOpen: (destination) {
                            (widget.onNotificationOpen ??
                                    widget.notifications.open)
                                ?.call(destination);
                          },
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: store.error == null
                        ? 'Choose channel'
                        : 'Channel connection issue',
                    onPressed: store.error == null
                        ? chooseChannel
                        : showChannelConnectionDialog,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    icon: ChannelStatusRing(
                      channel: activeChannels
                          .where((c) => c['id'] == selectedChannel)
                          .firstOrNull,
                      loading: store.loading,
                      error: store.error,
                    ),
                  ),
                ],
              ),
        body: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.025, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: KeyedSubtree(
            key: ValueKey(selectedTab),
            child: selectedTab == 3
                ? AccountScreen(
                    store: store,
                    notifications: widget.notifications,
                    embedded: true,
                  )
                : selectedTab == 2
                ? quizCatalog(selectedChannel)
                : RefreshIndicator(
                    onRefresh: store.refresh,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 850),
                        child: CustomScrollView(
                          key: PageStorageKey(
                            browsingPlaylists ? 'videos' : 'home',
                          ),
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  12,
                                  20,
                                  8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    label('WATCH. LEARN. MAKE IT YOURS.'),
                                    const SizedBox(height: 12),
                                    const Text(
                                      'Your next idea starts here.',
                                      style: TextStyle(
                                        fontSize: 26,
                                        height: 1.12,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -1.5,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      store.channels
                                              .where(
                                                (c) =>
                                                    c['id'] == selectedChannel,
                                              )
                                              .firstOrNull?['handle'] ??
                                          'Your next idea starts here',
                                      style: TextStyle(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(height: 24),
                                    if (browsingPlaylists)
                                      const SizedBox(height: 12),
                                    if (!browsingPlaylists &&
                                        channelVideos.isNotEmpty) ...[
                                      label('LATEST UPLOAD'),
                                      const SizedBox(height: 12),
                                      VideoCard(
                                        video: channelVideos.first,
                                        featured: true,
                                        onTap: () => open(channelVideos.first),
                                      ),
                                      const SizedBox(height: 28),
                                    ],
                                    if (!browsingPlaylists) ...[
                                      const Text(
                                        'Trending',
                                        style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Popular on this channel · ranked by total YouTube views',
                                        style: TextStyle(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      if (popular.isEmpty)
                                        Text(
                                          'View counts are not available yet.',
                                          style: TextStyle(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ...popular.map(
                                        (video) => Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 10,
                                          ),
                                          child: CompactVideoCard(
                                            video: video,
                                            onTap: () => open(video),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 24),
                                    ],
                                    Text(
                                      browsingPlaylists
                                          ? 'Your playlists'
                                          : 'Latest videos',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    if (browsingPlaylists)
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (channelPlaylists.isNotEmpty) ...[
                                            FeaturedPlaylistCarousel(
                                              key: ValueKey(selectedChannel),
                                              playlists: channelPlaylists,
                                              store: store,
                                              channelId: selectedChannel,
                                            ),
                                            const SizedBox(height: 16),
                                            SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: Row(
                                                children: [
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          right: 8,
                                                        ),
                                                    child: ChoiceChip(
                                                      label: const Text('All'),
                                                      selected:
                                                          selectedPlaylist ==
                                                          null,
                                                      onSelected: (_) =>
                                                          setState(
                                                            () => playlist =
                                                                'all',
                                                          ),
                                                    ),
                                                  ),
                                                  ...channelPlaylists.map(
                                                    (p) => Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            right: 8,
                                                          ),
                                                      child: ChoiceChip(
                                                        label: Text(
                                                          p['title'] ??
                                                              'Playlist',
                                                        ),
                                                        selected:
                                                            p['id'] ==
                                                            selectedPlaylist,
                                                        onSelected: (_) =>
                                                            setState(
                                                              () => playlist =
                                                                  p['id'],
                                                            ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                          if (channelPlaylists.isNotEmpty) ...[
                                            const SizedBox(height: 24),
                                            AnimatedSwitcher(
                                              duration:
                                                  MediaQuery.disableAnimationsOf(
                                                    context,
                                                  )
                                                  ? Duration.zero
                                                  : const Duration(
                                                      milliseconds: 200,
                                                    ),
                                              child: Text(
                                                key: ValueKey(selectedPlaylist),
                                                selectedPlaylist == null
                                                    ? 'All videos'
                                                    : channelPlaylists.firstWhere(
                                                            (p) =>
                                                                p['id'] ==
                                                                selectedPlaylist,
                                                          )['title'] ??
                                                          'Playlist',
                                                style: const TextStyle(
                                                  fontSize: 20,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              videoCountLabel(videos.length),
                                            ),
                                          ],
                                          if (selectedPlaylist != null) ...[
                                            DropdownButton<PlaylistOrder>(
                                              isExpanded: true,
                                              value: playlistOrder,
                                              onChanged: (value) {
                                                if (value != null) {
                                                  setState(
                                                    () => playlistOrder = value,
                                                  );
                                                }
                                              },
                                              items: const [
                                                DropdownMenuItem(
                                                  value: PlaylistOrder.youtube,
                                                  child: Text(
                                                    'YouTube playlist order',
                                                  ),
                                                ),
                                                DropdownMenuItem(
                                                  value: PlaylistOrder.newest,
                                                  child: Text('Newest first'),
                                                ),
                                                DropdownMenuItem(
                                                  value: PlaylistOrder.oldest,
                                                  child: Text('Oldest first'),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      )
                                    else
                                      SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: Row(
                                          children: [
                                            ChoiceChip(
                                              label: const Text('All videos'),
                                              selected: selectedSection == null,
                                              onSelected: (_) => setState(
                                                () => section = null,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            ...sections.map(
                                              (s) => Padding(
                                                padding: const EdgeInsets.only(
                                                  right: 8,
                                                ),
                                                child: ChoiceChip(
                                                  label: Text(s['name']),
                                                  selected:
                                                      s['id'] ==
                                                      selectedSection,
                                                  onSelected: (_) => setState(
                                                    () => section = s['id'],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    const SizedBox(height: 8),
                                  ],
                                ),
                              ),
                            ),
                            if (videos.isEmpty && !store.loading)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: EmptyState(
                                  icon: Icons.video_library_outlined,
                                  title: browsingPlaylists
                                      ? (channelPlaylists.isEmpty
                                            ? 'No playlists yet'
                                            : 'This playlist is waiting for videos')
                                      : 'Something good is on the way',
                                  message:
                                      'Published videos will appear here. Pull down to refresh.',
                                ),
                              ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                              sliver: SliverList.builder(
                                itemCount: videos.length,
                                itemBuilder: (_, i) => Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: CompactVideoCard(
                                    video: videos[i],
                                    onTap: () => open(videos[i]),
                                  ),
                                ),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(24, 0, 24, 28),
                                child: Text(
                                  'Made for curious minds.  /  CURLYmax',
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: NavigationBar(
            selectedIndex: selectedTab,
            onDestinationSelected: (index) => setState(() {
              if (index == 2 && selectedTab != 2) _attemptsFuture = null;
              selectedTab = index;
            }),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.video_library_outlined),
                selectedIcon: Icon(Icons.video_library),
                label: 'Videos',
              ),
              NavigationDestination(
                icon: Icon(Icons.quiz_outlined),
                selectedIcon: Icon(Icons.quiz),
                label: 'Quizzes',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Settings',
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _scoreMetric(double width, int value, String title, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: scheme.primary),
              const SizedBox(height: 8),
              Text('$value', style: Theme.of(context).textTheme.titleLarge),
              Text(title, style: TextStyle(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scorecard(List<RecordData> attempts) {
    final totals = quizScoreTotals(attempts);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your scorecard',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'All channels · retries included in answer totals',
              style: TextStyle(color: scheme.onPrimaryContainer),
            ),
            const SizedBox(height: 18),
            Text(
              '${totals.points} points earned',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '${totals.accuracy}% accuracy',
              style: TextStyle(color: scheme.onPrimaryContainer),
            ),
            const SizedBox(height: 8),
            Semantics(
              label:
                  '${totals.accuracy} percent accuracy across ${totals.attempts} attempts',
              child: LinearProgressIndicator(
                value: totals.accuracy / 100,
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
                color: scheme.primary,
                backgroundColor: scheme.surface,
              ),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, limits) {
                final width = (limits.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _scoreMetric(
                      width,
                      totals.quizzesCompleted,
                      'Completed quizzes',
                      Icons.check_circle_outline,
                    ),
                    _scoreMetric(
                      width,
                      totals.attempts,
                      'Attempts',
                      Icons.replay_outlined,
                    ),
                    _scoreMetric(
                      width,
                      totals.correct,
                      'Correct answers',
                      Icons.check_rounded,
                    ),
                    _scoreMetric(
                      width,
                      totals.wrong,
                      'Wrong answers',
                      Icons.close_rounded,
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _attemptCard(RecordData attempt) {
    final score = (attempt['score'] as num?)?.toInt() ?? 0;
    final total = (attempt['total'] as num?)?.toInt() ?? 0;
    final wrong = total > score ? total - score : 0;
    final points = (attempt['points'] as num?)?.toInt() ?? 0;
    final when = DateTime.tryParse(
      '${attempt['submitted_at'] ?? ''}',
    )?.toLocal();
    final date = when == null
        ? 'Completed quiz'
        : MaterialLocalizations.of(context).formatMediumDate(when);
    final title =
        store.quizzes
            .where((quiz) => quiz['id'] == attempt['quiz_id'])
            .firstOrNull?['title'] ??
        'Past quiz';
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        title: Text('$title'),
        subtitle: Text(
          '$date · $score correct · $wrong wrong · $points points',
        ),
        trailing: Text(
          '$score / $total',
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  void _openAllAttempts(List<RecordData> attempts) {
    final identity = store.db.auth.currentUser?.id;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('All quiz attempts')),
          body: AnimatedBuilder(
            animation: store,
            builder: (context, _) =>
                !store.signedIn || store.db.auth.currentUser?.id != identity
                ? const Center(
                    child: Text('Sign in to view your quiz history.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: attempts.length,
                    itemBuilder: (_, index) => _attemptCard(attempts[index]),
                  ),
          ),
        ),
      ),
    );
  }

  Widget quizCatalog(String? selectedChannel) {
    final videosById = {
      for (final video in store.videos)
        if (video['channel_id'] == selectedChannel) video['id']: video,
    };
    final quizzes =
        store.quizzes
            .where((quiz) => videosById.containsKey(quiz['video_id']))
            .toList()
          ..sort(
            (a, b) => Store.uploadTime(
              videosById[b['video_id']]!,
            ).compareTo(Store.uploadTime(videosById[a['video_id']]!)),
          );
    return RefreshIndicator(
      onRefresh: () async {
        await store.refresh();
        if (mounted) setState(() => _attemptsFuture = null);
      },
      child: ListView(
        key: const PageStorageKey('quizzes'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        children: [
          Text('Quizzes', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text(
            store.signedIn
                ? 'Test what you learned from this channel.'
                : 'Explore quizzes. Sign in to save your scores and notes.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          if (store.signedIn)
            FutureBuilder<List<RecordData>>(
              future: _attemptsFuture ??= store.attempts(),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return ErrorPanel(
                    onRetry: () => setState(() => _attemptsFuture = null),
                  );
                }
                return _scorecard(snapshot.data ?? []);
              },
            )
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Save your progress',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Sign in to keep quiz scores and notes across your devices.',
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AuthScreen(store: store),
                        ),
                      ),
                      child: const Text('Sign in'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 24),
          Text(
            'Quizzes on this channel',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          if (quizzes.isEmpty)
            const EmptyState(
              icon: Icons.quiz_outlined,
              title: 'No quizzes yet',
              message: 'Published quizzes for this channel will appear here.',
            ),
          ...quizzes.map((quiz) {
            final video = videosById[quiz['video_id']]!;
            return Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 72,
                    height: 56,
                    child: Image.network(
                      'https://i.ytimg.com/vi/${video['youtube_id']}/mqdefault.jpg',
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, e, st) => ColoredBox(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        child: Icon(
                          Icons.quiz_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                title: Text('${quiz['title'] ?? 'Quiz'}'),
                subtitle: Text('${video['title'] ?? 'Video lesson'}'),
                trailing: Icon(
                  store.signedIn ? Icons.chevron_right : Icons.lock_outline,
                ),
                onTap: () => open(video, quiz: quiz),
              ),
            );
          }),
          if (store.signedIn) ...[
            const SizedBox(height: 24),
            Text(
              'Recent attempts',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            FutureBuilder<List<RecordData>>(
              future: _attemptsFuture ??= store.attempts(),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return ErrorPanel(
                    onRetry: () => setState(() => _attemptsFuture = null),
                  );
                }
                if (snapshot.data!.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'No scores yet. Pick a quiz above to get started.',
                    ),
                  );
                }
                final attempts = snapshot.data!;
                return Column(
                  children: [
                    ...attempts.take(3).map(_attemptCard),
                    if (attempts.length > 3)
                      TextButton.icon(
                        onPressed: () => _openAllAttempts(attempts),
                        icon: const Icon(Icons.history),
                        label: const Text('View all attempts'),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> open(RecordData video, {RecordData? quiz}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoScreen(
          store: store,
          video: video,
          initialTab: quiz == null ? 0 : 2,
          openQuiz: quiz,
        ),
      ),
    );
    if (mounted) {
      _attemptsFuture = null;
      if (selectedTab == 2) setState(() {});
    }
  }
}

enum PlaylistOrder { youtube, newest, oldest }

void sortPlaylistVideos(
  List<RecordData> videos,
  List<RecordData> memberships,
  String playlistId,
  PlaylistOrder order,
) {
  if (order == PlaylistOrder.youtube) {
    final positions = <String, int>{
      for (final item in memberships.where(
        (row) => row['playlist_id'] == playlistId,
      ))
        '${item['video_id']}': (item['position'] as num?)?.toInt() ?? 1 << 30,
    };
    videos.sort(
      (a, b) => (positions['${a['id']}'] ?? 1 << 30).compareTo(
        positions['${b['id']}'] ?? 1 << 30,
      ),
    );
  } else {
    videos.sort(
      (a, b) => order == PlaylistOrder.newest
          ? Store.uploadTime(b).compareTo(Store.uploadTime(a))
          : Store.uploadTime(a).compareTo(Store.uploadTime(b)),
    );
  }
}

class FeaturedPlaylistCarousel extends StatefulWidget {
  const FeaturedPlaylistCarousel({
    super.key,
    required this.playlists,
    required this.store,
    required this.channelId,
  });
  final List<RecordData> playlists;
  final Store store;
  final String? channelId;

  @override
  State<FeaturedPlaylistCarousel> createState() =>
      _FeaturedPlaylistCarouselState();
}

class _FeaturedPlaylistCarouselState extends State<FeaturedPlaylistCarousel>
    with WidgetsBindingObserver {
  final pages = PageController(viewportFraction: .9);
  Timer? timer;
  int page = 0;
  bool paused = false;
  bool foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted ||
          !foreground ||
          paused ||
          !TickerMode.of(context) ||
          MediaQuery.accessibleNavigationOf(context) ||
          MediaQuery.disableAnimationsOf(context) ||
          widget.playlists.length < 2 ||
          !pages.hasClients) {
        return;
      }
      pages.animateToPage(
        (page + 1) % widget.playlists.length,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Column(
      key: const Key('featured-playlist-carousel'),
      children: [
        SizedBox(
          height: 290,
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (notification) {
              if (notification.dragDetails != null && !paused) {
                setState(() => paused = true);
              }
              return false;
            },
            child: PageView.builder(
              controller: pages,
              itemCount: widget.playlists.length,
              onPageChanged: (index) => setState(() => page = index),
              itemBuilder: (context, index) {
                final playlist = widget.playlists[index];
                final members = widget.store.channelUploads(
                  widget.channelId,
                  playlistId: playlist['id'],
                );
                sortPlaylistVideos(
                  members,
                  widget.store.playlistVideos,
                  playlist['id'],
                  PlaylistOrder.youtube,
                );
                final count = members.length;
                return AnimatedBuilder(
                  animation: pages,
                  builder: (context, child) {
                    if (MediaQuery.disableAnimationsOf(context)) return child!;
                    final position = pages.hasClients
                        ? pages.page ?? page.toDouble()
                        : page.toDouble();
                    final distance = (index - position).abs().clamp(0.0, 1.0);
                    return Transform.scale(
                      scale: 1 - .04 * distance,
                      child: Opacity(opacity: 1 - .12 * distance, child: child),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      margin: EdgeInsets.zero,
                      child: InkWell(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlaylistDetailScreen(
                              store: widget.store,
                              playlist: playlist,
                              channelId: widget.channelId,
                            ),
                          ),
                        ),
                        child: Semantics(
                          button: true,
                          label:
                              'Open ${playlist['title'] ?? 'playlist'} playlist',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: PlaylistArtwork(playlist: playlist),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  10,
                                  14,
                                  12,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      playlist['title'] ?? 'Playlist',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    Text(
                                      videoCountLabel(count),
                                      style: TextStyle(
                                        color: color.onSurfaceVariant,
                                      ),
                                    ),
                                    if ('${playlist['description'] ?? ''}'
                                        .trim()
                                        .isNotEmpty)
                                      Text(
                                        playlist['description'],
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: color.onSurfaceVariant,
                                        ),
                                      ),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton.icon(
                                        onPressed: members.isEmpty
                                            ? null
                                            : () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => VideoScreen(
                                                    store: widget.store,
                                                    video: members.first,
                                                  ),
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                        ),
                                        label: const Text('Start learning'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (widget.playlists.length > 1)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              ...List.generate(
                widget.playlists.length,
                (index) => Semantics(
                  selected: index == page,
                  child: IconButton(
                    tooltip: 'Show playlist ${index + 1}',
                    onPressed: () {
                      setState(() => paused = true);
                      if (MediaQuery.disableAnimationsOf(context)) {
                        pages.jumpToPage(index);
                      } else {
                        pages.animateToPage(
                          index,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeInOut,
                        );
                      }
                    },
                    icon: AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      width: index == page ? 10 : 7,
                      height: index == page ? 10 : 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: index == page ? color.primary : color.outline,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: paused ? 'Resume carousel' : 'Pause carousel',
                onPressed: () => setState(() => paused = !paused),
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              ),
            ],
          ),
      ],
    );
  }
}

class PlaylistArtwork extends StatelessWidget {
  const PlaylistArtwork({super.key, required this.playlist});
  final RecordData playlist;

  @override
  Widget build(BuildContext context) {
    final cover = playlist['thumbnail_url'] as String?;
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Center(
        child: Icon(
          Icons.playlist_play_rounded,
          color: Theme.of(context).colorScheme.onPrimaryContainer,
          size: 48,
        ),
      ),
    );
    return cover != null && cover.startsWith('https://')
        ? Image.network(
            cover,
            fit: BoxFit.cover,
            width: double.infinity,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          )
        : fallback;
  }
}

class PlaylistDetailScreen extends StatefulWidget {
  const PlaylistDetailScreen({
    super.key,
    required this.store,
    required this.playlist,
    required this.channelId,
  });
  final Store store;
  final RecordData playlist;
  final String? channelId;

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  final search = TextEditingController();
  PlaylistOrder order = PlaylistOrder.youtube;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final current =
          widget.store.playlists
              .where((p) => p['id'] == widget.playlist['id'])
              .firstOrNull ??
          widget.playlist;
      final videos = widget.store.channelUploads(
        widget.channelId,
        playlistId: current['id'],
      );
      sortPlaylistVideos(
        videos,
        widget.store.playlistVideos,
        current['id'],
        order,
      );
      final query = search.text.trim().toLowerCase();
      final visible = videos
          .where(
            (video) =>
                query.isEmpty ||
                '${video['title']} ${video['description'] ?? ''}'
                    .toLowerCase()
                    .contains(query),
          )
          .toList();
      return Scaffold(
        appBar: AppBar(title: Text(current['title'] ?? 'Playlist')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: PlaylistArtwork(playlist: current),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    current['title'] ?? 'Playlist',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    videoCountLabel(videos.length),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if ('${current['description'] ?? ''}'.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(current['description']),
                  ],
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: videos.isEmpty
                        ? null
                        : () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => VideoScreen(
                                store: widget.store,
                                video: videos.first,
                              ),
                            ),
                          ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Start learning'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Search this playlist',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButton<PlaylistOrder>(
                    value: order,
                    isExpanded: true,
                    onChanged: (value) {
                      if (value != null) setState(() => order = value);
                    },
                    items: const [
                      DropdownMenuItem(
                        value: PlaylistOrder.youtube,
                        child: Text('YouTube playlist order'),
                      ),
                      DropdownMenuItem(
                        value: PlaylistOrder.newest,
                        child: Text('Newest first'),
                      ),
                      DropdownMenuItem(
                        value: PlaylistOrder.oldest,
                        child: Text('Oldest first'),
                      ),
                    ],
                  ),
                  if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        videos.isEmpty
                            ? 'This playlist is waiting for videos.'
                            : 'No videos match your search.',
                      ),
                    ),
                  ...visible.map(
                    (video) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CompactVideoCard(
                        video: video,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                VideoScreen(store: widget.store, video: video),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.store,
    required this.selectedChannel,
  });
  final Store store;
  final String? selectedChannel;
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final query = TextEditingController();
  bool allChannels = false;
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final text = query.text.trim().toLowerCase();
      final channelId = allChannels ? null : widget.selectedChannel;
      bool matches(String? value) =>
          value?.toLowerCase().contains(text) ?? false;
      final videos = widget.store.videos
          .where(
            (v) =>
                (channelId == null || v['channel_id'] == channelId) &&
                (matches(v['title']) || matches(v['description'])),
          )
          .toList();
      final playlists = widget.store.playlists
          .where(
            (p) =>
                (channelId == null || p['channel_id'] == channelId) &&
                matches(p['title']),
          )
          .toList();
      final quizzes = widget.store.quizzes
          .where(
            (q) =>
                matches(q['title']) &&
                widget.store.videos.any(
                  (v) =>
                      v['id'] == q['video_id'] &&
                      (channelId == null || v['channel_id'] == channelId),
                ),
          )
          .toList();
      return Scaffold(
        appBar: AppBar(title: const Text('Find something to learn')),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    TextField(
                      controller: query,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search videos, playlists and quizzes',
                        labelText: 'Search learning content',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('All channels'),
                      value: allChannels,
                      onChanged: (value) => setState(() => allChannels = value),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: text.isEmpty
                    ? const EmptyState(
                        icon: Icons.search,
                        title: 'What do you want to learn?',
                        message: 'Search by video, playlist or quiz title.',
                      )
                    : videos.isEmpty && playlists.isEmpty && quizzes.isEmpty
                    ? const EmptyState(
                        icon: Icons.search_off,
                        title: 'No matches yet',
                        message: 'Try another word or search all channels.',
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: [
                          if (videos.isNotEmpty) ...[
                            Text(
                              'Videos',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            ...videos.map(
                              (v) => CompactVideoCard(
                                video: v,
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => VideoScreen(
                                      store: widget.store,
                                      video: v,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (playlists.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              'Playlists',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            ...playlists.map(
                              (p) => ListTile(
                                leading: const Icon(Icons.playlist_play),
                                title: Text('${p['title']}'),
                                subtitle: Text(
                                  videoCountLabel(
                                    widget.store.playlistVideos
                                        .where(
                                          (pv) => pv['playlist_id'] == p['id'],
                                        )
                                        .length,
                                  ),
                                ),
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => PlaylistDetailScreen(
                                      store: widget.store,
                                      playlist: p,
                                      channelId: p['channel_id'],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (quizzes.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              'Quizzes',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            ...quizzes.map(
                              (q) => ListTile(
                                leading: const Icon(Icons.quiz_outlined),
                                title: Text('${q['title']}'),
                                onTap: () {
                                  final video = widget.store.videos
                                      .where((v) => v['id'] == q['video_id'])
                                      .firstOrNull;
                                  if (video != null) {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => VideoScreen(
                                          store: widget.store,
                                          video: video,
                                          initialTab: 2,
                                          openQuiz: q,
                                        ),
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Compact, keyboard-accessible rows with no fixed text height.
class CompactVideoCard extends StatelessWidget {
  const CompactVideoCard({super.key, required this.video, required this.onTap});
  final RecordData video;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final views = video['view_count'];
    final uploaded = Store.uploadTime(video);
    final date = uploaded.year > 1970
        ? '${uploaded.year}-${uploaded.month.toString().padLeft(2, '0')}-${uploaded.day.toString().padLeft(2, '0')}'
        : null;
    final metadata = [if (views is num) '$views views', ?date].join(' · ');
    return Semantics(
      button: true,
      label: 'Play ${video['title']}. $metadata',
      onTap: onTap,
      excludeSemantics: true,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 100,
                    height: 64,
                    child: Image.network(
                      'https://i.ytimg.com/vi/${video['youtube_id']}/mqdefault.jpg',
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, e, st) => ColoredBox(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Theme.of(
                            context,
                          ).colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video['title'] ?? 'Video',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      if (metadata.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          metadata,
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.featured = false,
  });
  final RecordData video;
  final VoidCallback onTap;
  final bool featured;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  'https://i.ytimg.com/vi/${video['youtube_id']}/hqdefault.jpg',
                  fit: BoxFit.cover,
                  errorBuilder: (_, e, s) => Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Theme.of(context).colorScheme.surfaceContainerHigh,
                          Theme.of(context).colorScheme.surfaceContainerLow,
                        ],
                      ),
                    ),
                    child: Icon(
                      Icons.play_circle_outline,
                      size: 56,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.center,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black54],
                    ),
                  ),
                ),
                Center(
                  child: CircleAvatar(
                    radius: 26,
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: Theme.of(context).colorScheme.onPrimary,
                      size: 34,
                    ),
                  ),
                ),
                if (featured)
                  Positioned(
                    left: 14,
                    top: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B0E0B),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'THE LATEST',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video['title'],
                        style: TextStyle(
                          fontSize: featured ? 21 : 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'WATCH  ·  NOTES  ·  QUIZ',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 10,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.north_east_rounded,
                  color: Theme.of(context).colorScheme.primary,
                  size: 20,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title, message;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 40),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

class VideoScreen extends StatefulWidget {
  const VideoScreen({
    super.key,
    required this.store,
    required this.video,
    this.initialTab = 0,
    this.openQuiz,
  });
  final Store store;
  final RecordData video;
  final int initialTab;
  final RecordData? openQuiz;
  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  YoutubePlayerController? player;
  bool playing = false;
  @override
  void initState() {
    super.initState();
    if (widget.openQuiz != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => openQuiz(widget.openQuiz!),
      );
    }
  }

  @override
  void dispose() {
    unawaited(player?.close());
    super.dispose();
  }

  Future<void> gate(int tab, {RecordData? quiz}) async {
    unawaited(pause());
    await widget.store.remember({
      'kind': quiz == null ? 'video' : 'quiz',
      'item_id': quiz?['id'] ?? widget.video['id'],
      'video_id': widget.video['id'],
      'tab': tab,
    });
    if (mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AuthScreen(store: widget.store)),
      );
    }
  }

  void openQuiz(RecordData quiz) {
    if (!widget.store.signedIn) {
      unawaited(gate(2, quiz: quiz));
      return;
    }
    unawaited(pause());
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QuizScreen(store: widget.store, quiz: quiz),
      ),
    );
  }

  Future<void> pause() async {
    try {
      await player?.pauseVideo().timeout(const Duration(seconds: 2));
    } catch (_) {
      /* Navigation remains available if YouTube is unreachable. */
    }
  }

  void loadPlayer() {
    try {
      player = YoutubePlayerController.fromVideoId(
        videoId: widget.video['youtube_id'],
        autoPlay: true,
        params: const YoutubePlayerParams(
          showControls: true,
          showFullscreenButton: true,
          strictRelatedVideos: true,
        ),
      );
      setState(() => playing = true);
    } catch (_) {
      notice(context, 'Player unavailable. Use Open in YouTube.');
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    initialIndex: widget.initialTab,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Your next spark', style: TextStyle(fontSize: 17)),
      ),
      body: Column(
        children: [
          // Player is created on deliberate user interaction, so scrolling/browsing never starts audio.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .34,
            ),
            child: playing
                ? YoutubePlayer(controller: player!, aspectRatio: 16 / 9)
                : AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Material(
                      key: const Key('video-poster'),
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      child: InkWell(
                        onTap: loadPlayer,
                        child: Semantics(
                          button: true,
                          label: 'Play video',
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.network(
                                'https://i.ytimg.com/vi/${widget.video['youtube_id']}/hqdefault.jpg',
                                fit: BoxFit.cover,
                                excludeFromSemantics: true,
                                errorBuilder: (_, _, _) => Center(
                                  child: Icon(
                                    Icons.video_library_outlined,
                                    size: 48,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              const ColoredBox(color: Color(0x55000000)),
                              Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.play_circle_fill_rounded,
                                      size: 64,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Play video',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.video['title'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 19,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Open in YouTube',
                  onPressed: () => attempt(context, () async {
                    await pause();
                    if (!await launchUrl(
                      Uri.parse(
                        'https://www.youtube.com/watch?v=${widget.video['youtube_id']}',
                      ),
                      mode: LaunchMode.externalApplication,
                    )) {
                      throw StateError('No app');
                    }
                  }),
                  icon: Icon(
                    Icons.open_in_new,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Text(
              'Player unavailable or embedding restricted? Use “Open in YouTube” above.',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const TabBar(
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'My notes'),
              Tab(text: 'Quiz'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    label('ABOUT THIS VIDEO'),
                    const SizedBox(height: 14),
                    Text(
                      widget.video['description'],
                      style: TextStyle(
                        height: 1.6,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'A little more than watching.',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Keep the ideas that stick. Make a private note or test what you learned with a linked quiz.',
                      style: TextStyle(
                        height: 1.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                AnimatedBuilder(
                  animation: widget.store,
                  builder: (_, _) => widget.store.signedIn
                      ? NotesPanel(
                          key: ValueKey(widget.store.db.auth.currentUser?.id),
                          store: widget.store,
                          video: widget.video['id'],
                        )
                      : SignInPrompt(
                          message: 'Keep your ideas close',
                          detail:
                              'Sign in to save private notes for this video and sync them across devices.',
                          onTap: () => gate(1),
                        ),
                ),
                AnimatedBuilder(
                  animation: widget.store,
                  builder: (_, _) {
                    final quizzes = widget.store.quizzes
                        .where((q) => q['video_id'] == widget.video['id'])
                        .toList();
                    if (quizzes.isEmpty) {
                      return const EmptyState(
                        icon: Icons.quiz_outlined,
                        title: 'No quiz just yet',
                        message: 'Check back after the next update.',
                      );
                    }
                    return ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        label('PUT YOUR CURIOSITY TO WORK'),
                        const SizedBox(height: 14),
                        ...quizzes.map(
                          (q) => Card(
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(16),
                              leading: Icon(
                                Icons.quiz_outlined,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              title: Text(q['title']),
                              subtitle: const Text(
                                'Check your understanding · Retry anytime',
                              ),
                              trailing: const Icon(Icons.arrow_forward),
                              onTap: () => openQuiz(q),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class SignInPrompt extends StatelessWidget {
  const SignInPrompt({
    super.key,
    required this.message,
    required this.detail,
    required this.onTap,
  });
  final String message, detail;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        children: [
          Icon(
            Icons.lock_outline_rounded,
            size: 40,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: onTap,
            child: const Text('Sign in to continue'),
          ),
        ],
      ),
    ),
  );
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.store, this.onGuest});
  final Store store;
  final VoidCallback? onGuest;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController(), password = TextEditingController();
  bool busy = false, create = false;
  String? message;
  bool closing = false;
  @override
  void initState() {
    super.initState();
    widget.store.addListener(authChanged);
  }

  void authChanged() {
    if (!closing &&
        widget.store.signedIn &&
        widget.store.pending == null &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context);
        }
      });
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(authChanged);
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(
          () => message = error is StateError
              ? error.message.toString()
              : 'Sign-in failed. Check your details, provider setup, and connection.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Sign in to CURLYmax')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              label('YOUR CURLYmax SPACE'),
              const SizedBox(height: 12),
              Text(
                create ? 'Join the curious.' : 'Welcome back.',
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              const SizedBox(height: 12),
              Text(
                'Your video, quiz, or note will be waiting right here after sign-in.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 28),

              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        await widget.store.signInWithGoogle();
                      }),
                icon: const Icon(Icons.account_circle_outlined),
                label: const Text('Continue with Google'),
              ),
              const SizedBox(height: 24),
              TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'Email address'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: password,
                obscureText: true,
                autofillHints: [
                  create ? AutofillHints.newPassword : AutofillHints.password,
                ],
                decoration: const InputDecoration(labelText: 'Password'),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        if (!email.text.contains('@') ||
                            password.text.length < 8) {
                          setState(
                            () => message =
                                'Enter an email and a password of at least 8 characters.',
                          );
                          return;
                        }
                        if (create) {
                          final hasSession = await widget.store.createAccount(
                            email.text,
                            password.text,
                          );
                          if (!hasSession && mounted) {
                            setState(
                              () => message =
                                  'Check your email to confirm your account, then return to sign in.',
                            );
                          }
                        } else {
                          await widget.store.signInWithEmail(
                            email.text,
                            password.text,
                          );
                        }
                      }),
                child: Text(create ? 'Create account' : 'Sign in with email'),
              ),
              TextButton(
                onPressed: busy ? null : () => setState(() => create = !create),
                child: Text(
                  create
                      ? 'Already have an account? Sign in'
                      : 'New here? Create an account',
                ),
              ),
              if (busy) const LinearProgressIndicator(),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    message!,
                    semanticsLabel: message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: widget.onGuest ?? () => Navigator.pop(context),
                child: const Text('Keep browsing as a guest'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class NotesPanel extends StatefulWidget {
  const NotesPanel({super.key, required this.store, required this.video});
  final Store store;
  final String video;
  @override
  State<NotesPanel> createState() => _NotesPanelState();
}

class _NotesPanelState extends State<NotesPanel> {
  late Future<List<RecordData>> rows;
  bool saving = false;
  String? expandedNoteId;
  @override
  void initState() {
    super.initState();
    rows = widget.store.notes(widget.video);
  }

  void reload() => setState(() => rows = widget.store.notes(widget.video));
  Future<void> removeNote(RecordData note) async {
    if (saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this note?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => saving = true);
    try {
      await widget.store.deleteNote(note['id']);
      if (mounted) reload();
    } catch (error) {
      if (mounted) {
        reload();
        notice(
          context,
          error is StateError
              ? error.message.toString()
              : error is PostgrestException
              ? 'Note not deleted. Server error ${error.code ?? 'unknown'}. Please try again.'
              : 'Note not deleted. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> edit([RecordData? note]) async {
    if (saving) return;
    final saved = await Navigator.push<RecordData>(
      context,
      MaterialPageRoute<RecordData>(
        builder: (_) =>
            NoteEditor(store: widget.store, video: widget.video, note: note),
      ),
    );
    if (!mounted || saved == null) return;
    final current = await rows;
    if (mounted) {
      setState(() {
        rows = Future.value([
          saved,
          ...current.where((item) => item['id'] != saved['id']),
        ]);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (saving) const LinearProgressIndicator(),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Private · Only you',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: saving ? null : edit,
              icon: const Icon(Icons.add),
              label: const Text('New note'),
            ),
          ],
        ),
      ),
      Expanded(
        child: FutureBuilder<List<RecordData>>(
          future: rows,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) return ErrorPanel(onRetry: reload);
            if (snapshot.data!.isEmpty) {
              return const EmptyState(
                icon: Icons.edit_note_rounded,
                title: 'An idea worth keeping?',
                message: 'Add your first note. Revisit it anytime.',
              );
            }
            return RefreshIndicator(
              onRefresh: () async {
                reload();
                await rows;
              },
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: snapshot.data!.length,
                itemBuilder: (context, index) {
                  final note = snapshot.data![index];
                  final date = DateTime.tryParse('${note['updated_at'] ?? ''}');
                  final id = '${note['id']}';
                  final expanded = expandedNoteId == id;
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: AnimatedSize(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      alignment: Alignment.topCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            hint: expanded
                                ? 'Hide note actions'
                                : 'Show note actions',
                            child: ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 4,
                              ),
                              title: Text(
                                '${note['body']}',
                                maxLines: expanded ? null : 2,
                                overflow: expanded
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                              ),
                              subtitle: date == null
                                  ? null
                                  : Text(
                                      MaterialLocalizations.of(
                                        context,
                                      ).formatCompactDate(date.toLocal()),
                                    ),
                              trailing: Icon(
                                expanded
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                              ),
                              onTap: () => setState(
                                () => expandedNoteId = expanded ? null : id,
                              ),
                            ),
                          ),
                          if (expanded)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Wrap(
                                  spacing: 8,
                                  children: [
                                    TextButton.icon(
                                      onPressed: saving
                                          ? null
                                          : () => edit(note),
                                      icon: const Icon(Icons.edit_outlined),
                                      label: const Text('Edit'),
                                    ),
                                    TextButton.icon(
                                      onPressed: saving
                                          ? null
                                          : () => removeNote(note),
                                      icon: const Icon(Icons.delete_outline),
                                      label: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    ],
  );
}

String newNoteId() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.store,
    required this.video,
    this.note,
  });
  final Store store;
  final String video;
  final RecordData? note;
  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final controller = TextEditingController(
    text: '${widget.note?['body'] ?? ''}',
  );
  late final noteId = widget.note?['id'] as String? ?? newNoteId();
  late bool creating = widget.note == null;
  Future<void>? activeSave;
  bool dirty = false;
  bool allowPop = false;
  bool closing = false;
  String status = 'Private · Only you';

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void changed() {
    dirty = true;
    setState(() => status = 'Unsaved changes');
  }

  Future<void> save() async {
    if (activeSave != null) await activeSave;
    if (controller.text.trim().isEmpty) {
      setState(() => status = 'Enter a note before saving');
      return;
    }
    if (!dirty) return;
    final body = controller.text;
    final task = () async {
      setState(() => status = 'Saving…');
      try {
        await widget.store.saveNote(
          widget.video,
          body,
          id: noteId,
          create: creating,
        );
        creating = false;
        dirty = controller.text != body;
        if (mounted) {
          setState(() {
            status = dirty ? 'Unsaved changes' : 'Saved to your account';
            if (!dirty) allowPop = true;
          });
          if (!dirty) {
            Navigator.pop(context, <String, dynamic>{
              ...?widget.note,
              'id': noteId,
              'video_id': widget.video,
              'body': body.trim(),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            });
          }
        }
      } catch (error) {
        dirty = true;
        if (mounted) {
          setState(
            () => status = error is StateError
                ? error.message.toString()
                : error is PostgrestException
                ? 'Could not save · Server error ${error.code ?? 'unknown'}'
                : 'Could not save · Please try again',
          );
        }
      }
    }();
    activeSave = task;
    await task;
    activeSave = null;
  }

  Future<void> close() async {
    if (closing) return;
    closing = true;
    if (activeSave != null) await activeSave;
    if (!mounted) return;
    if (dirty && controller.text.trim().isNotEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('This note is not saved'),
          content: const Text(
            'Press Save note to keep it, or discard these changes.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Discard changes'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) {
        closing = false;
        return;
      }
    }
    setState(() => allowPop = true);
    Navigator.pop(context);
  }

  void checklist() {
    final selection = controller.selection;
    final offset = selection.isValid
        ? selection.baseOffset
        : controller.text.length;
    final prefix =
        offset <= 0 || controller.text.substring(0, offset).endsWith('\n')
        ? '☐ '
        : '\n☐ ';
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(offset, offset, prefix),
      selection: TextSelection.collapsed(offset: offset + prefix.length),
    );
    changed();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: allowPop,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) close();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Done editing',
          icon: const Icon(Icons.arrow_back),
          onPressed: close,
        ),
        title: Text(widget.note == null ? 'New note' : 'Your note'),
        actions: [TextButton(onPressed: save, child: const Text('Save note'))],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.lock_outline, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: checklist,
                    icon: const Icon(Icons.checklist),
                    label: const Text('Checklist'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  expands: true,
                  minLines: null,
                  maxLines: null,
                  maxLength: 20000,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  onChanged: (_) => changed(),
                  decoration: const InputDecoration(
                    labelText: 'Your private note',
                    hintText: 'What stood out to you?',
                    alignLabelWithHint: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class AllNotesScreen extends StatefulWidget {
  const AllNotesScreen({super.key, required this.store});
  final Store store;
  @override
  State<AllNotesScreen> createState() => _AllNotesScreenState();
}

class _AllNotesScreenState extends State<AllNotesScreen> {
  late Future<List<RecordData>> rows = widget.store.allNotes();
  void reload() => setState(() => rows = widget.store.allNotes());
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('My notes'),
      actions: [
        IconButton(
          tooltip: 'Refresh notes',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<RecordData>>(
      future: rows,
      builder: (context, snapshot) {
        if (!snapshot.hasData && !snapshot.hasError) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return ErrorPanel(onRetry: reload);
        final notes = snapshot.data!;
        if (notes.isEmpty) {
          return const EmptyState(
            icon: Icons.edit_note_outlined,
            title: 'No notes yet',
            message: 'Open a video and capture something you want to remember.',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: notes.length,
          itemBuilder: (context, index) {
            final note = notes[index];
            final video = widget.store.videos
                .where((v) => v['id'] == note['video_id'])
                .firstOrNull;
            return Card(
              child: ListTile(
                title: Text(video?['title'] ?? 'Video note'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${note['body']}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (DateTime.tryParse('${note['updated_at'] ?? ''}')
                        case final date?)
                      Text(
                        MaterialLocalizations.of(
                          context,
                        ).formatCompactDate(date.toLocal()),
                      ),
                  ],
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: video == null
                    ? null
                    : () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VideoScreen(
                              store: widget.store,
                              video: video,
                              initialTab: 1,
                            ),
                          ),
                        );
                        reload();
                      },
              ),
            );
          },
        );
      },
    ),
  );
}

class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Can’t load this right now. Check your connection.',
            textAlign: TextAlign.center,
          ),
        ),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
      ],
    ),
  );
}

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.store,
    required this.notifications,
    this.embedded = false,
  });
  final Store store;
  final Notifications notifications;
  final bool embedded;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool busy = false;

  Future<void> logOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out of CURLYmax?'),
        content: const Text(
          'Your synced notes and quiz history will be available when you sign in again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    await attempt(context, () async {
      await widget.notifications.enable(false).catchError((_) => false);
      await widget.store.signOut();
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> confirmDeleteAccount() async {
    var confirmation = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: const Text('Delete your account and data?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Account: ${widget.store.userLabel}'),
                const SizedBox(height: 12),
                const Text(
                  'This permanently deletes your sign-in account, private notes, quiz history and in-progress quizzes across devices. It cannot be undone. Public videos and quizzes remain.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'If this is your publishing account, owner access is also removed. You would need the Supabase console to appoint a new owner.',
                ),
                const SizedBox(height: 16),
                const Text(
                  'Sign in again first if your last sign-in was more than 15 minutes ago.',
                ),
                const SizedBox(height: 12),
                TextField(
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Type DELETE to confirm',
                  ),
                  onChanged: (value) =>
                      updateDialog(() => confirmation = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: confirmation == 'DELETE'
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: const Text('Delete my account'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.store.deleteAccount();
      await widget.notifications.enable(false).catchError((_) => false);
      if (!mounted) return;
      notice(context, 'Your account and private data were deleted.');
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on StateError catch (error) {
      if (mounted) {
        notice(context, error.message.toString());
      }
    } catch (_) {
      if (mounted) {
        notice(
          context,
          'Account deletion could not be confirmed. Please try again.',
        );
      }
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.store, widget.notifications]),
    builder: (context, _) => Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('Settings')),
      body: ListView(
        key: widget.embedded ? const PageStorageKey('settings') : null,
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.embedded) ...[
            Text('Settings', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 16),
          ],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      child: Icon(
                        widget.store.signedIn
                            ? Icons.person
                            : Icons.person_outline,
                      ),
                    ),
                    title: Text(
                      widget.store.signedIn
                          ? widget.store.userLabel
                          : 'Guest viewer',
                    ),
                    subtitle: Text(
                      widget.store.signedIn
                          ? 'Your notes and quiz scores sync with this account.'
                          : 'Sign in to sync private notes and save quiz scores.',
                    ),
                  ),
                  if (!widget.store.signedIn)
                    FilledButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AuthScreen(store: widget.store),
                        ),
                      ),
                      icon: const Icon(Icons.login),
                      label: const Text('Sign in'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: busy ? null : logOut,
                      icon: const Icon(Icons.logout),
                      label: const Text('Log out'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Notifications', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: SwitchListTile(
              title: const Text('New sparks, straight to you'),
              subtitle: Text(widget.notifications.status),
              value:
                  widget.notifications.available &&
                  widget.notifications.enabled,
              onChanged: busy || !widget.notifications.available
                  ? null
                  : (value) async {
                      setState(() => busy = true);
                      await attempt(context, () async {
                        final enabled = await widget.notifications.enable(
                          value,
                        );
                        if (context.mounted && value && !enabled) {
                          notice(
                            context,
                            'Permission declined. You can allow notifications in Android settings.',
                          );
                        }
                      });
                      if (mounted) setState(() => busy = false);
                    },
            ),
          ),
          const SizedBox(height: 16),
          Text('App & Cache', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                const AppearancePicker(),
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Refresh catalog'),
                  subtitle: Text(
                    widget.store.loading
                        ? 'Refreshing…'
                        : widget.store.prefs.containsKey(
                            'catalog:${widget.store.backendUrl}',
                          )
                        ? 'Saved catalog available offline'
                        : 'No saved catalog yet',
                  ),
                  onTap: widget.store.loading
                      ? null
                      : () async {
                          await widget.store.refresh();
                          if (context.mounted) {
                            notice(
                              context,
                              widget.store.error == null
                                  ? 'Catalog is up to date.'
                                  : widget.store.error!,
                            );
                          }
                        },
                ),
                ListTile(
                  leading: const Icon(Icons.edit_note_outlined),
                  title: const Text('My notes'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => widget.store.signedIn
                          ? AllNotesScreen(store: widget.store)
                          : AuthScreen(store: widget.store),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('About', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.play_circle_outline, size: 40),
                        title: Text('Who am I'),
                      ),
                      Text(
                        'CURLYmax · @ashiy_ish',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Created by Ashinshana Ishan. CURLYmax brings together '
                        'videos from @ashiy_ish, video quizzes and private notes '
                        'so you can watch, learn and keep your ideas in one place.',
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('CURLYmax 1.4.1'),
                  subtitle: const Text('Videos, quizzes and private notes'),
                ),
                ListTile(
                  leading: const Icon(Icons.smart_display_outlined),
                  title: const Text('@ashiy_ish on YouTube'),
                  onTap: () async {
                    final opened = await launchUrl(
                      Uri.parse('https://www.youtube.com/@ashiy_ish'),
                      mode: LaunchMode.externalApplication,
                    );
                    if (!opened && context.mounted) {
                      notice(
                        context,
                        'Could not open YouTube. Try again later.',
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('User guide'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (guideContext) =>
                          UserGuide(onDone: () => Navigator.pop(guideContext)),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Privacy policy'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PrivacyScreen()),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.support_agent),
                  title: const Text('Email support'),
                  subtitle: const Text(AppConfig.supportEmail),
                  onTap: () => composeSupportEmail(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('Account & Data', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.manage_accounts_outlined),
                  title: const Text('Request account deletion by email'),
                  subtitle: const Text(AppConfig.supportEmail),
                  onTap: () => composeSupportEmail(context, deletion: true),
                ),
                if (widget.store.signedIn)
                  ListTile(
                    leading: Icon(
                      Icons.delete_forever_outlined,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text(
                      'Clear all my data',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    onTap: busy ? null : confirmDeleteAccount,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          Text(
            'Videos play through YouTube. Notes are private to your account. Quiz submissions are scored securely on the server.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.6,
              fontSize: 12,
            ),
          ),
        ],
      ),
    ),
  );
}
