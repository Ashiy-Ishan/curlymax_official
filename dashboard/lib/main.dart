import 'dart:async';
import 'dart:convert';
import 'youtube_workspace.dart';
import 'quiz_import.dart';
import 'studio_appearance.dart';
import 'studio_video_card.dart';
import 'google_auth.dart';
import 'editor_access.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RecordData = Map<String, dynamic>;
const tables = [
  'channels',
  'sections',
  'videos',
  'quizzes',
  'announcements',
  'Notifications',
  'playlists',
  'YouTube',
];
const navigationLabels = [
  'Channels',
  'Sections',
  'Videos',
  'Quizzes',
  'Announcements',
  'Alerts',
  'Playlists',
  'YouTube',
];
const navigationIcons = [
  Icons.tv,
  Icons.folder,
  Icons.play_circle,
  Icons.quiz,
  Icons.campaign_outlined,
  Icons.notifications,
  Icons.playlist_play,
  Icons.sync,
];
const addLabels = [
  'Add channel',
  'Add section',
  'Add video',
  'Add quiz',
  'Add announcement',
  '',
  'Add playlist',
  '',
];
const editorTabScopes = {
  1: 'sections',
  2: 'videos',
  3: 'quizzes',
  4: 'announcements',
  6: 'playlists',
};
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: String.fromEnvironment('SUPABASE_ANON_KEY'),
  );
  String? error = studioConfigurationError(url, key);
  try {
    if (error == null) {
      await Supabase.initialize(
        url: url,
        publishableKey: key,
        authOptions: FlutterAuthClientOptions(
          persistSession: kIsWeb,
          detectSessionInUriPredicate: (uri) => kIsWeb
              ? uri.origin == Uri.base.origin
              : uri.scheme == 'com.curlymax.studio' &&
                    uri.host == 'login-callback',
        ),
      );
    }
  } catch (_) {
    error =
        'Studio could not start its sign-in service. Configuration is present, '
        'but session storage or authentication initialization failed. '
        'Close Studio completely and restart. If this continues, report this message without sharing keys.';
  }
  runApp(
    StudioApp(
      home: error == null
          ? const Studio()
          : Scaffold(
              appBar: AppBar(title: const Text('CURLYmax Studio')),
              body: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Studio could not start',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(error),
                          const SizedBox(height: 20),
                          const SelectableText(
                            'From the project root:\npython3 dashboard/scripts/run.py --device macos\n\nFor Android, replace macos with the device ID shown by flutter devices.',
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Configuration is compiled into the app. After changing it, stop and rebuild Studio; hot reload cannot add missing settings. Never use a service-role key.',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ),
  );
}

String? studioConfigurationError(String url, String key) {
  if (url.isEmpty || key.isEmpty) {
    return 'This Studio build is missing its public Supabase settings. '
        'Run Studio using the configured launcher below, or from dashboard/: '
        'flutter run --dart-define-from-file=config.json';
  }
  if (!isValidProjectUrl(url)) {
    return 'SUPABASE_URL must be an HTTPS project origin without credentials, a path, query or fragment.';
  }
  if (!isPublicKey(key)) {
    return 'Studio requires a public Supabase publishable or anon key. Privileged and malformed keys are rejected.';
  }
  return null;
}

bool isValidProjectUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      (uri.path.isEmpty || uri.path == '/');
}

bool isPublicKey(String key) {
  if (key.startsWith('sb_publishable_')) return key.length > 20;
  final parts = key.split('.');
  if (parts.length != 3 || parts.any((part) => part.isEmpty)) return false;
  try {
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(key.split('.')[1]))),
    );
    return payload is Map && payload['role'] == 'anon';
  } catch (_) {
    return false;
  }
}

class Studio extends StatefulWidget {
  const Studio({super.key, this.client, this.realtimeEnabled = true});
  final SupabaseClient? client;
  final bool realtimeEnabled;
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> with WidgetsBindingObserver {
  late final db = widget.client ?? Supabase.instance.client;
  StreamSubscription<AuthState>? auth;
  RealtimeChannel? catalogChannel;
  Timer? refreshTimer, recoveryTimer;
  bool refreshRunning = false, refreshAgain = false;
  int catalogRevision = 0;
  bool foreground = true;
  bool authenticatingWithGoogle = false;
  String? authorizedUserId;
  String? lastRefreshFailure;

  bool currentOwner(int generation) =>
      mounted &&
      owner &&
      foreground &&
      generation == authGeneration &&
      db.auth.currentUser != null;

  void stopUpdates() {
    refreshTimer?.cancel();
    recoveryTimer?.cancel();
    refreshAgain = false;
    final channel = catalogChannel;
    catalogChannel = null;
    if (channel != null) unawaited(db.removeChannel(channel));
  }

  void queueRefresh() {
    if (!currentOwner(authGeneration)) return;
    if (busy || refreshRunning) {
      refreshAgain = true;
      return;
    }
    refreshTimer?.cancel();
    refreshTimer = Timer(const Duration(milliseconds: 300), () {
      if (currentOwner(authGeneration)) unawaited(refresh());
    });
  }

  void startUpdates(int generation) {
    if (!currentOwner(generation)) return;
    if (!widget.realtimeEnabled) return;
    final channel = db.channel('studio-catalog-$generation');
    catalogChannel = channel;
    for (final table in [
      'channels',
      'sections',
      'videos',
      'quizzes',
      'announcements',
      'playlists',
      'playlist_videos',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) {
          if (currentOwner(generation)) queueRefresh();
        },
      );
    }
    channel.subscribe((status, error) {
      if (status == RealtimeSubscribeStatus.subscribed &&
          currentOwner(generation)) {
        queueRefresh();
      }
    });
    // Recover missed websocket events and refresh private notification status.
    recoveryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (currentOwner(generation)) queueRefresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground &&
        db.auth.currentUser != null &&
        !authenticatingWithGoogle) {
      unawaited(checkOwner(preserveCurrent: true));
    } else {
      stopUpdates();
    }
  }

  bool checking = true,
      owner = false,
      fullOwner = false,
      busy = false,
      refreshing = false,
      ownerChecked = false;
  Map<String, dynamic> editorCapabilities = {};
  bool canPublish(String t) =>
      fullOwner ||
      (editorCapabilities['role'] == 'publisher' &&
          (editorCapabilities['scopes'] as List? ?? []).contains(t));
  String? error;
  int selected = 0;
  int authGeneration = 0;
  String search = '';
  String? quizVideoFilter;
  Map<String, List<RecordData>> data = {};
  List<RecordData> notifications = [];
  String get table => tables[selected];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auth = db.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.tokenRefreshed && owner) {
        queueRefresh();
      } else {
        if (db.auth.currentUser == null && mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
        unawaited(checkOwner());
      }
    });
    checkOwner();
  }

  @override
  void dispose() {
    ++authGeneration;
    stopUpdates();
    WidgetsBinding.instance.removeObserver(this);
    auth?.cancel();
    super.dispose();
  }

  void reportRefreshFailure(String message) {
    if (!mounted) return;
    if (lastRefreshFailure == message) return;
    lastRefreshFailure = message;
    setState(() => error = message);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: 'Retry',
          onPressed: () => unawaited(refresh()),
        ),
      ),
    );
  }

  Future<void> checkOwner({bool preserveCurrent = false}) async {
    if (!mounted) return;
    final keepContent =
        preserveCurrent && owner && authorizedUserId == db.auth.currentUser?.id;
    final generation = ++authGeneration;
    stopUpdates();
    setState(() {
      busy = false;
      if (keepContent) {
        refreshing = true;
      } else {
        checking = true;
        refreshing = false;
        owner = false;
        fullOwner = false;
        authorizedUserId = null;
        editorCapabilities = {};
        ownerChecked = false;
        data = {};
        notifications = [];
        error = null;
        lastRefreshFailure = null;
      }
    });
    try {
      final signedIn = db.auth.currentUser != null;
      final isOwner =
          signedIn &&
          await db.rpc('is_owner').timeout(const Duration(seconds: 20)) == true;
      final capabilities = signedIn && !isOwner
          ? await db
                .rpc('editor_capabilities')
                .timeout(const Duration(seconds: 20))
          : null;
      final scopes = capabilities is Map
          ? (capabilities['scopes'] as List? ?? [])
          : [];
      final allowed = isOwner || (signedIn && scopes.isNotEmpty);
      final accessChanged =
          keepContent &&
          (fullOwner != isOwner ||
              editorCapabilities['role'] !=
                  (capabilities is Map ? capabilities['role'] : null) ||
              !setEquals(
                (editorCapabilities['scopes'] as List? ?? []).toSet(),
                scopes.toSet(),
              ));
      if (!mounted || generation != authGeneration) return;
      setState(() {
        owner = allowed;
        fullOwner = isOwner;
        authorizedUserId = allowed ? db.auth.currentUser?.id : null;
        editorCapabilities = capabilities is Map
            ? Map<String, dynamic>.from(capabilities)
            : {};
        if (!isOwner && !scopes.contains(editorTabScopes[selected])) {
          selected = editorTabScopes.keys.firstWhere(
            (i) => scopes.contains(editorTabScopes[i]),
            orElse: () => 2,
          );
        }
        ownerChecked = true;
        checking = false;
        if (!allowed || accessChanged) {
          data = {};
          notifications = [];
          if (!allowed) refreshing = false;
        }
      });
      if (!allowed) Navigator.of(context).popUntil((route) => route.isFirst);
      if (allowed) {
        startUpdates(generation);
        await refresh();
      }
    } catch (e) {
      if (mounted && generation == authGeneration) {
        const message =
            'Could not verify Studio access. Check your connection and try again.';
        setState(() {
          checking = false;
          refreshing = false;
          if (!keepContent) {
            error = message;
            owner = false;
          }
        });
        if (keepContent) {
          startUpdates(generation);
          reportRefreshFailure(message);
        }
      }
    }
  }

  Future<void> refresh() async {
    if (!currentOwner(authGeneration)) return;
    if (refreshRunning) {
      refreshAgain = true;
      return;
    }
    refreshRunning = true;
    final generation = authGeneration;
    setState(() => refreshing = true);
    var partialFailure = false;
    try {
      if (!fullOwner) {
        final capabilities = await db
            .rpc('editor_capabilities')
            .timeout(const Duration(seconds: 20));
        final scopes = capabilities is Map
            ? (capabilities['scopes'] as List? ?? [])
            : [];
        if (scopes.isEmpty) {
          await checkOwner();
          return;
        }
        if (currentOwner(generation)) {
          setState(() {
            editorCapabilities = Map<String, dynamic>.from(capabilities as Map);
            if (!scopes.contains(editorTabScopes[selected])) {
              selected = editorTabScopes.keys.firstWhere(
                (i) => scopes.contains(editorTabScopes[i]),
              );
            }
          });
        }
      }
      final loaded = <String, List<RecordData>>{};
      for (final t in [
        'channels',
        'sections',
        'videos',
        'quizzes',
        'announcements',
        'playlists',
      ]) {
        final rows = <RecordData>[];
        for (var start = 0; ; start += 500) {
          if (!currentOwner(generation)) return;
          List<RecordData> page;
          try {
            page = List<RecordData>.from(
              await db
                  .from(t)
                  .select()
                  .order('id')
                  .range(start, start + 499)
                  .timeout(const Duration(seconds: 20)),
            );
          } catch (_) {
            if (t != 'playlists' && t != 'announcements') rethrow;
            partialFailure = true;
            if (currentOwner(generation)) {
              reportRefreshFailure(
                t == 'announcements'
                    ? 'Announcements could not refresh. Check your connection or migration 011.'
                    : 'Playlists could not refresh. Existing content is still available.',
              );
            }
            rows.addAll(data[t] ?? <RecordData>[]);
            break;
          }
          rows.addAll(page);
          if (page.length < 500) break;
        }
        loaded[t] = rows;
      }
      if (!currentOwner(generation)) return;
      setState(() {
        data = loaded;
        catalogRevision++;
      });
      if (fullOwner) {
        final events = List<RecordData>.from(
          await db
              .rpc('owner_notification_status')
              .timeout(const Duration(seconds: 20)),
        );
        if (currentOwner(generation)) {
          setState(() => notifications = events);
        }
      }
      if (!partialFailure) {
        if (error == lastRefreshFailure) setState(() => error = null);
        lastRefreshFailure = null;
      }
    } catch (_) {
      if (currentOwner(generation)) {
        reportRefreshFailure(
          'Could not refresh Studio. Your existing content is still available.',
        );
      }
    } finally {
      refreshRunning = false;
      if (mounted && generation == authGeneration) {
        setState(() => refreshing = false);
      }
      if (refreshAgain) {
        refreshAgain = false;
        queueRefresh();
      }
    }
  }

  Future<void> act(Future<void> Function() action) async {
    if (!owner || db.auth.currentUser == null || busy) return;
    final generation = authGeneration;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
      await refresh();
    } catch (e) {
      if (currentOwner(generation)) setState(() => error = '$e');
    } finally {
      if (mounted && generation == authGeneration) setState(() => busy = false);
    }
  }

  RecordData? record(String t, dynamic id) {
    for (final r in data[t] ?? <RecordData>[]) {
      if (r['id'] == id) return r;
    }
    return null;
  }

  String label(String t, dynamic id) {
    final row = record(t, id);
    return '${row?['title'] ?? row?['name'] ?? id}';
  }

  Future<void> remove(RecordData row) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Permanently delete?'),
        content: Text(
          '${row['title'] ?? row['name']}\n\nReferenced content cannot be deleted. Unpublish or deactivate it instead to preserve viewer records.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) {
      final t = table;
      await act(() async {
        await db.from(t).delete().eq('id', row['id']);
      });
    }
  }

  Future<void> edit([RecordData? row]) async {
    final t = table;
    if (!canPublish(t) &&
        (row?['status'] == 'published' || row?['active'] == true)) {
      setState(
        () => error =
            'Publisher permission is required to change visible content.',
      );
      return;
    }
    final result = await showDialog<RecordData>(
      context: context,
      builder: (_) => ContentForm(
        table: t,
        row: row,
        data: data,
        canPublish: canPublish(t),
        canManageYoutube: fullOwner,
      ),
    );
    if (result == null) return;
    await act(() async {
      if (row == null && t == 'quizzes') {
        await db.rpc(
          'owner_create_quiz',
          params: {
            'video_id': result['video_id'],
            'title': result['title'],
            'question': result['question'],
          },
        );
      } else if (row == null) {
        await db.from(t).insert(result);
      } else {
        await db.from(t).update(result).eq('id', row['id']);
      }
    });
  }

  Future<void> importQuiz() async {
    final generation = authGeneration;
    if (!currentOwner(generation)) return;
    final uploaded = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => QuizImportDialog(
        videos: data['videos'] ?? <RecordData>[],
        upload: (videoId, quiz) async {
          if (!currentOwner(generation)) throw StateError('Sign in again.');
          await db
              .rpc(
                'owner_import_quiz',
                params: {
                  'video_id': videoId,
                  'title': quiz['title'],
                  'items': quiz['questions'],
                },
              )
              .timeout(const Duration(seconds: 30));
        },
      ),
    );
    if (mounted && currentOwner(generation) && uploaded == true) {
      await refresh();
    }
  }

  Future<void> questions(RecordData row) async {
    final generation = authGeneration;
    if (!currentOwner(generation)) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final items = List<RecordData>.from(
        await db.rpc('owner_quiz_questions', params: {'target': row['id']}),
      );
      if (!mounted || !currentOwner(generation)) return;
      await showDialog<void>(
        context: context,
        builder: (_) => QuestionEditor(db: db, quiz: row, items: items),
      );
    } catch (e) {
      if (currentOwner(generation)) setState(() => error = '$e');
    } finally {
      if (mounted && generation == authGeneration) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!owner) {
      return Scaffold(
        appBar: AppBar(
          actions: [
            IconButton(
              onPressed: () => showStudioPreferences(context),
              icon: const Icon(Icons.tune),
              tooltip: 'Appearance and guide',
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          child: Center(
            child: SizedBox(
              width: 440,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Image.asset(
                          'assets/curlymax_logo.png',
                          width: 72,
                          height: 72,
                          excludeFromSemantics: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'CURLYmax Studio',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text('Your creator workspace'),
                      const SizedBox(height: 8),
                      const Text(
                        'Manage videos, playlists and quizzes. Only approved owners and editors can access this workspace.',
                      ),
                      if (!kIsWeb)
                        const Text(
                          'For your security, sign in again after closing the app.',
                        ),
                      if (db.auth.currentUser == null) ...[
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: authenticatingWithGoogle
                              ? null
                              : () async {
                                  setState(() {
                                    authenticatingWithGoogle = true;
                                    error = null;
                                  });
                                  try {
                                    if (!kIsWeb &&
                                        defaultTargetPlatform ==
                                            TargetPlatform.android) {
                                      final token =
                                          await studioGoogleCredentials();
                                      await db.auth.signInWithIdToken(
                                        provider: OAuthProvider.google,
                                        idToken: token.idToken,
                                        accessToken: token.accessToken,
                                      );
                                    } else {
                                      await db.auth.signInWithOAuth(
                                        OAuthProvider.google,
                                        redirectTo: kIsWeb
                                            ? Uri.base.origin
                                            : 'com.curlymax.studio://login-callback/',
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      setState(
                                        () => error = studioGoogleSignInMessage(
                                          e,
                                        ),
                                      );
                                    }
                                  } finally {
                                    if (mounted) {
                                      setState(
                                        () => authenticatingWithGoogle = false,
                                      );
                                    }
                                  }
                                },
                          child: Text(
                            authenticatingWithGoogle
                                ? 'Signing in…'
                                : 'Continue with Google',
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 20),
                        SelectableText(
                          ownerChecked
                              ? 'This account is not an approved editor.\nUser ID: ${db.auth.currentUser!.id}\n\nAsk the owner to add your Google email in Studio.'
                              : 'Studio access could not be verified. Retry when your connection is available.',
                        ),
                        TextButton(
                          onPressed: checkOwner,
                          child: const Text('Check access again'),
                        ),
                        TextButton(
                          onPressed: () => db.auth.signOut(),
                          child: const Text('Sign out'),
                        ),
                      ],
                      if (error != null)
                        SelectableText(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final compact = MediaQuery.sizeOf(context).width < 700;
    final visibleTabs = [
      for (var i = 0; i < tables.length; i++)
        if (fullOwner ||
            (editorCapabilities['scopes'] as List? ?? []).contains(
              editorTabScopes[i],
            ))
          i,
    ];
    final videos = data['videos'] ?? <RecordData>[];
    final selectedQuizVideo = videos.any((v) => v['id'] == quizVideoFilter)
        ? quizVideoFilter
        : null;
    final rows =
        (table == 'Notifications'
                ? notifications
                : data[table] ?? <RecordData>[])
            .where(
              (r) =>
                  (table != 'quizzes' ||
                      selectedQuizVideo == null ||
                      r['video_id'] == selectedQuizVideo) &&
                  '${r['title'] ?? r['name'] ?? ''} ${r['handle'] ?? ''} ${r['status'] ?? r['state'] ?? ''}'
                      .toLowerCase()
                      .contains(search.toLowerCase()),
            )
            .toList();
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/curlymax_logo.png',
              width: 32,
              height: 32,
              excludeFromSemantics: true,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                compact ? 'Studio' : 'CURLYmax Studio',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          if (table == 'quizzes' && !compact)
            TextButton.icon(
              onPressed: busy ? null : importQuiz,
              icon: const Icon(Icons.upload_file),
              label: const Text('Import quiz JSON'),
            ),
          if (table == 'quizzes' && compact)
            IconButton(
              onPressed: busy ? null : importQuiz,
              icon: const Icon(Icons.upload_file),
              tooltip: 'Import quiz JSON',
            ),
          IconButton(
            onPressed: refresh,
            icon: refreshing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
          PopupMenuButton<String>(
            tooltip: 'Workspace options',
            onSelected: (value) {
              if (value == 'settings') {
                showStudioPreferences(context);
              } else if (value == 'editors' && fullOwner) {
                showDialog<void>(
                  context: context,
                  builder: (_) => EditorAccessDialog(db: db),
                );
              } else {
                db.auth.signOut();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'settings',
                child: Text('Appearance and guide'),
              ),
              if (fullOwner)
                const PopupMenuItem(
                  value: 'editors',
                  child: Text('Manage editors'),
                ),
              const PopupMenuItem(value: 'logout', child: Text('Sign out')),
            ],
          ),
        ],
      ),
      drawer: compact
          ? Drawer(
              child: SafeArea(
                child: ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Row(
                        children: [
                          Image.asset(
                            'assets/curlymax_logo.png',
                            width: 40,
                            height: 40,
                            excludeFromSemantics: true,
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text(
                              'CURLYmax Studio',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (final i in visibleTabs)
                      ListTile(
                        selected: selected == i,
                        selectedTileColor: Theme.of(
                          context,
                        ).colorScheme.primaryContainer,
                        selectedColor: Theme.of(
                          context,
                        ).colorScheme.onPrimaryContainer,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        leading: Icon(navigationIcons[i]),
                        title: Text(navigationLabels[i]),
                        onTap: busy
                            ? null
                            : () {
                                setState(() {
                                  selected = i;
                                  search = '';
                                });
                                Navigator.pop(context);
                              },
                      ),
                  ],
                ),
              ),
            )
          : null,
      body: SafeArea(
        child: Row(
          children: [
            if (!compact)
              NavigationRail(
                selectedIndex: visibleTabs.indexOf(selected),
                labelType: NavigationRailLabelType.all,
                scrollable: true,
                onDestinationSelected: busy
                    ? null
                    : (i) => setState(() {
                        selected = visibleTabs[i];
                        search = '';
                      }),
                destinations: [
                  for (final i in visibleTabs)
                    NavigationRailDestination(
                      icon: Icon(navigationIcons[i]),
                      label: Text(navigationLabels[i]),
                    ),
                ],
              ),
            if (!compact) const VerticalDivider(width: 1),
            Expanded(
              child: table == 'YouTube'
                  ? YoutubeWorkspace(
                      db: db,
                      channels: data['channels'] ?? [],
                      sections: data['sections'] ?? [],
                      catalogRevision: catalogRevision,
                      onChanged: refresh,
                    )
                  : Padding(
                      padding: EdgeInsets.all(compact ? 12 : 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${navigationLabels[selected]} · ${rows.length}',
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineMedium,
                              ),
                              if (table != 'Notifications')
                                FilledButton.icon(
                                  onPressed: busy ? null : () => edit(),
                                  icon: const Icon(Icons.add),
                                  label: Text(addLabels[selected]),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (table == 'videos' ||
                              table == 'quizzes' ||
                              table == 'announcements')
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  Chip(
                                    avatar: const Icon(
                                      Icons.edit_note,
                                      size: 18,
                                    ),
                                    label: Text(
                                      '${(data[table] ?? []).where((r) => r['status'] == 'draft').length} drafts to review',
                                    ),
                                  ),
                                  Chip(
                                    avatar: const Icon(Icons.public, size: 18),
                                    label: Text(
                                      '${(data[table] ?? []).where((r) => r['status'] == 'published').length} published',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          TextField(
                            key: ValueKey(table),
                            onChanged: (v) => setState(() => search = v),
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              labelText: 'Search title, name, or status',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          if (table == 'quizzes') ...[
                            const SizedBox(height: 12),
                            InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Filter by video',
                                border: OutlineInputBorder(),
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  key: const ValueKey('quiz-video-filter'),
                                  value: selectedQuizVideo ?? '',
                                  isExpanded: true,
                                  items: [
                                    const DropdownMenuItem(
                                      value: '',
                                      child: Text('All videos'),
                                    ),
                                    for (final video in videos)
                                      DropdownMenuItem(
                                        value: '${video['id']}',
                                        child: Text(
                                          '${video['title'] ?? 'Untitled video'}',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (value) => setState(
                                    () => quizVideoFilter = value == ''
                                        ? null
                                        : value,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (busy || (refreshing && data.isEmpty))
                            const LinearProgressIndicator(),
                          if (error != null)
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: SelectableText(
                                'Could not complete request: $error',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          if (table == 'Notifications')
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                'Last 100 publication events. Pending normally clears at the next sender run (about one minute). Sent means Firebase accepted the alert; Android may display it later. Failed or dispatching events need review.',
                              ),
                            ),
                          Expanded(
                            child: rows.isEmpty
                                ? Center(
                                    child: Text(
                                      busy || (refreshing && data.isEmpty)
                                          ? 'Loading…'
                                          : search.isNotEmpty
                                          ? 'No matches. Try another search.'
                                          : table == 'quizzes' &&
                                                selectedQuizVideo != null
                                          ? 'No quizzes for this video yet.'
                                          : table == 'announcements'
                                          ? 'No announcements yet. Add one as a draft, then publish it.'
                                          : table == 'Notifications'
                                          ? 'No publication alerts yet.'
                                          : 'No ${navigationLabels[selected].toLowerCase()} yet. Use ${addLabels[selected]} to get started.',
                                    ),
                                  )
                                : table == 'videos' || table == 'quizzes'
                                ? GridView.builder(
                                    gridDelegate:
                                        SliverGridDelegateWithMaxCrossAxisExtent(
                                          maxCrossAxisExtent: 420,
                                          mainAxisExtent:
                                              160 +
                                              48 *
                                                  (MediaQuery.textScalerOf(
                                                        context,
                                                      ).scale(1) -
                                                      1),
                                          crossAxisSpacing: 10,
                                          mainAxisSpacing: 10,
                                        ),
                                    itemCount: rows.length,
                                    itemBuilder: (_, i) {
                                      final row = rows[i];
                                      return table == 'videos'
                                          ? StudioVideoCard(
                                              video: row,
                                              channel: label(
                                                'channels',
                                                row['channel_id'],
                                              ),
                                              section: label(
                                                'sections',
                                                row['section_id'],
                                              ),
                                              busy: busy,
                                              onEdit: () => edit(row),
                                              onDelete: () => remove(row),
                                            )
                                          : StudioQuizCard(
                                              quiz: row,
                                              video: record(
                                                'videos',
                                                row['video_id'],
                                              ),
                                              busy: busy,
                                              onEdit: () => edit(row),
                                              onQuestions: () => questions(row),
                                              onDelete: () => remove(row),
                                            );
                                    },
                                  )
                                : ListView.builder(
                                    itemCount: rows.length,
                                    itemBuilder: (_, i) {
                                      final r = rows[i];
                                      final sub = table == 'quizzes'
                                          ? '${label('videos', r['video_id'])}\n${r['status']}'
                                          : table == 'announcements'
                                          ? '${r['status']} · ${r['event_at'] ?? 'No event time'}\n${r['details'] ?? ''}'
                                          : table == 'sections'
                                          ? '${label('channels', r['channel_id'])} · ${r['active'] == true ? 'Active' : 'Hidden'}'
                                          : table == 'channels'
                                          ? '${r['handle']} · ${r['active'] == true ? 'Active' : 'Hidden'}'
                                          : table == 'playlists'
                                          ? '${label('channels', r['channel_id'])} · ${r['active'] == true ? 'Active' : 'Hidden'}'
                                          : '${r['kind']} · ${r['state']} · ${r['created_at']}\n${r['detail'] ?? ''}';
                                      final channel = table == 'sections'
                                          ? record('channels', r['channel_id'])
                                          : table == 'channels'
                                          ? r
                                          : null;
                                      final eventVideo =
                                          table != 'Notifications'
                                          ? null
                                          : r['kind'] == 'video'
                                          ? record('videos', r['item_id'])
                                          : record(
                                              'videos',
                                              record(
                                                'quizzes',
                                                r['item_id'],
                                              )?['video_id'],
                                            );
                                      final imageUrl = channel != null
                                          ? channelImageUrl(channel)
                                          : table == 'playlists'
                                          ? studioImageUrl(r['thumbnail_url'])
                                          : eventVideo != null
                                          ? videoImageUrl(eventVideo)
                                          : null;
                                      final imageKey = table == 'channels'
                                          ? 'studio-channel-image-${r['id']}'
                                          : table == 'sections'
                                          ? 'studio-section-image-${r['id']}'
                                          : table == 'playlists'
                                          ? 'studio-playlist-image-${r['id']}'
                                          : 'studio-alert-image-${r['id']}';
                                      return Card(
                                        child: Padding(
                                          padding: const EdgeInsets.all(16),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  if (channel != null ||
                                                      table == 'playlists' ||
                                                      imageUrl != null) ...[
                                                    StudioThumbnail(
                                                      key: ValueKey(imageKey),
                                                      url: imageUrl,
                                                      label:
                                                          'Image for ${r['title'] ?? r['name'] ?? 'alert'}',
                                                      icon: channel != null
                                                          ? Icons.tv_outlined
                                                          : table == 'playlists'
                                                          ? Icons.playlist_play
                                                          : Icons
                                                                .play_arrow_rounded,
                                                      width: channel != null
                                                          ? 60
                                                          : 92,
                                                      height: channel != null
                                                          ? 60
                                                          : 62,
                                                      circular: channel != null,
                                                    ),
                                                    const SizedBox(width: 12),
                                                  ],
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          '${r['title'] ?? r['name']}',
                                                          style:
                                                              Theme.of(context)
                                                                  .textTheme
                                                                  .titleLarge,
                                                        ),
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        SelectableText(sub),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              if (table != 'Notifications')
                                                Wrap(
                                                  spacing: 8,
                                                  children: [
                                                    TextButton.icon(
                                                      onPressed: busy
                                                          ? null
                                                          : () => edit(r),
                                                      icon: const Icon(
                                                        Icons.edit,
                                                      ),
                                                      label: const Text('Edit'),
                                                    ),
                                                    if (table == 'quizzes')
                                                      TextButton.icon(
                                                        onPressed: busy
                                                            ? null
                                                            : () =>
                                                                  questions(r),
                                                        icon: const Icon(
                                                          Icons.checklist,
                                                        ),
                                                        label: const Text(
                                                          'Questions & answers',
                                                        ),
                                                      ),
                                                    TextButton.icon(
                                                      onPressed: busy
                                                          ? null
                                                          : () => remove(r),
                                                      icon: const Icon(
                                                        Icons.delete_outline,
                                                      ),
                                                      label: const Text(
                                                        'Delete',
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class ContentForm extends StatefulWidget {
  final String table;
  final RecordData? row;
  final Map<String, List<RecordData>> data;
  final bool canPublish;
  final bool canManageYoutube;
  const ContentForm({
    super.key,
    required this.table,
    this.row,
    required this.data,
    this.canPublish = true,
    this.canManageYoutube = true,
  });
  @override
  State<ContentForm> createState() => _ContentFormState();
}

class _ContentFormState extends State<ContentForm> {
  final form = GlobalKey<FormState>();
  final fields = <String, TextEditingController>{};
  String? channel, section, video;
  int? firstCorrect;
  bool active = true;
  bool syncManaged = false;
  String status = 'draft';
  @override
  void initState() {
    super.initState();
    final r = widget.row ?? {};
    for (final k in [
      'prompt',
      'option1',
      'option2',
      'option3',
      'option4',
      'explanation',
      'name',
      'handle',
      'avatar_url',
      'title',
      'description',
      'details',
      'event_at',
      'location',
      'link_url',
      'youtube_url',
      'position',
      'youtube_playlist_id',
      'thumbnail_url',
    ]) {
      final raw = r[k];
      final localEvent = k == 'event_at'
          ? DateTime.tryParse('$raw')?.toLocal()
          : null;
      fields[k] = TextEditingController(
        text: localEvent == null
            ? '${raw ?? (k == 'position' ? 0 : '')}'
            : localEvent
                  .toIso8601String()
                  .substring(0, 16)
                  .replaceFirst('T', ' '),
      );
    }
    channel = r['channel_id'];
    section = r['section_id'];
    video = r['video_id'];
    active = r['active'] ?? widget.canPublish;
    syncManaged = r['sync_managed'] == true;
    status = r['status'] ?? 'draft';
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> chooseEventTime() async {
    final current =
        DateTime.tryParse(fields['event_at']!.text)?.toLocal() ??
        DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: current.year >= 1900 && current.year <= 2200
          ? current
          : DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null || !mounted) return;
    fields['event_at']!.text = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
  }

  Widget field(
    String k,
    String title, {
    bool required = true,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: fields[k],
      maxLines: lines,
      onChanged: k == 'avatar_url' || k == 'thumbnail_url' || k == 'youtube_url'
          ? (_) => setState(() {})
          : null,
      decoration: InputDecoration(
        labelText: title,
        border: const OutlineInputBorder(),
        suffixIcon: k == 'event_at'
            ? IconButton(
                tooltip: 'Choose event date and time',
                icon: const Icon(Icons.event),
                onPressed: chooseEventTime,
              )
            : null,
      ),
      validator: (v) {
        if (required && (v == null || v.trim().isEmpty)) return 'Required';
        if (widget.table == 'announcements') {
          final maximum = switch (k) {
            'title' || 'location' => 200,
            'details' => 5000,
            'link_url' => 1000,
            _ => null,
          };
          if (maximum != null && (v?.trim().length ?? 0) > maximum) {
            return 'Use at most $maximum characters';
          }
        }
        if (k == 'position' && int.tryParse(v ?? '') == null) {
          return 'Enter a whole number';
        }
        if (k == 'event_at' &&
            (v?.trim().isNotEmpty ?? false) &&
            DateTime.tryParse(v!.trim()) == null) {
          return 'Use a valid date and time';
        }
        if (k == 'link_url' && (v?.trim().isNotEmpty ?? false)) {
          final uri = Uri.tryParse(v!.trim());
          if (uri == null ||
              uri.scheme != 'https' ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty ||
              uri.hasPort) {
            return 'Use a public HTTPS link without credentials or port';
          }
        }
        if (k == 'youtube_playlist_id' &&
            !RegExp(r'^[A-Za-z0-9_-]{10,100}$').hasMatch(v ?? '')) {
          return 'Enter the playlist ID, not its URL';
        }
        if ((k == 'thumbnail_url' || k == 'avatar_url') &&
            (v?.isNotEmpty ?? false) &&
            studioImageUrl(v) == null) {
          return 'Use a public HTTPS image URL';
        }
        if (k == 'youtube_url' &&
            !RegExp(
              r'^https?://(?:(?:www\.|m\.)?youtube\.com/(?:watch\?.*\bv=|shorts/)|youtu\.be/)[A-Za-z0-9_-]{11}(?:[?&#/].*)?$',
            ).hasMatch(v ?? '')) {
          return 'Use a YouTube watch, Shorts or youtu.be URL';
        }
        return null;
      },
    ),
  );
  Widget pick(
    String title,
    String? value,
    List<RecordData> rows,
    void Function(String?) changed,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: title,
        border: const OutlineInputBorder(),
      ),
      items: rows
          .map(
            (r) => DropdownMenuItem(
              value: '${r['id']}',
              child: Text(
                '${r['name'] ?? r['title']}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: changed,
      validator: (v) => v == null ? 'Choose $title' : null,
    ),
  );
  @override
  Widget build(BuildContext context) {
    final t = widget.table;
    final action = addLabels[tables.indexOf(t)];
    final selectedVideo = (widget.data['videos'] ?? <RecordData>[])
        .where((v) => v['id'] == video)
        .firstOrNull;
    final channelPreview = t == 'channels'
        ? channelImageUrl({
            ...?widget.row,
            'avatar_url': fields['avatar_url']!.text.trim(),
          })
        : null;
    final playlistPreview = t == 'playlists'
        ? studioImageUrl(fields['thumbnail_url']!.text.trim())
        : null;
    final videoPreview = t == 'videos'
        ? videoImageUrl(
            fields['youtube_url']!.text.trim() == widget.row?['youtube_url']
                ? {...?widget.row}
                : {'youtube_url': fields['youtube_url']!.text.trim()},
          )
        : null;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      title: Text(
        widget.row == null ? action : action.replaceFirst('Add', 'Edit'),
      ),
      content: SizedBox(
        width: studioDialogWidth(context, 620),
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (t == 'channels' || t == 'sections') field('name', 'Name'),
                if (t == 'channels') ...[
                  field('handle', 'YouTube handle, e.g. @ashiy_ish'),
                  field(
                    'avatar_url',
                    'Channel icon HTTPS URL (optional)',
                    required: false,
                  ),
                  if (channelPreview != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: StudioThumbnail(
                        key: const ValueKey('studio-form-channel-image'),
                        url: channelPreview,
                        label: 'Channel icon preview',
                        icon: Icons.tv_outlined,
                        width: 72,
                        height: 72,
                        circular: true,
                      ),
                    ),
                ],
                if (t == 'sections' || t == 'videos' || t == 'playlists')
                  pick(
                    'Channel',
                    channel,
                    widget.data['channels'] ?? [],
                    (v) => setState(() {
                      channel = v;
                      section = null;
                    }),
                  ),
                if (t == 'videos')
                  KeyedSubtree(
                    key: ValueKey(channel),
                    child: pick(
                      'Section',
                      section,
                      (widget.data['sections'] ?? [])
                          .where((s) => s['channel_id'] == channel)
                          .toList(),
                      (v) => setState(() => section = v),
                    ),
                  ),
                if (t == 'quizzes')
                  pick(
                    'Video',
                    video,
                    widget.data['videos'] ?? [],
                    (v) => setState(() => video = v),
                  ),
                if (t == 'quizzes' && selectedVideo != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(
                      children: [
                        StudioThumbnail(
                          key: const ValueKey('studio-form-video-image'),
                          url: videoImageUrl(selectedVideo),
                          label: 'Selected video thumbnail',
                          icon: Icons.play_arrow_rounded,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '${selectedVideo['title'] ?? 'Untitled video'}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (t == 'videos' ||
                    t == 'quizzes' ||
                    t == 'playlists' ||
                    t == 'announcements')
                  field('title', t == 'quizzes' ? 'Quiz title' : 'Title'),
                if (t == 'announcements') ...[
                  field('details', 'Details', lines: 5),
                  field('event_at', 'Event time (optional)', required: false),
                  field('location', 'Location (optional)', required: false),
                  field(
                    'link_url',
                    'HTTPS event link (optional)',
                    required: false,
                  ),
                  const Text(
                    'Save a draft, then publish when ready. Publishing alerts viewers now; the event time is information, not a scheduled reminder.',
                  ),
                ],
                if (t == 'quizzes' && widget.row == null) ...[
                  field(
                    'prompt',
                    'First question (optional; uses quiz title)',
                    required: false,
                  ),
                  for (var i = 1; i <= 4; i++)
                    field(
                      'option$i',
                      'Answer option $i${i > 2 ? ' (optional)' : ''}',
                      required: i <= 2,
                    ),
                  DropdownButtonFormField<int>(
                    initialValue: firstCorrect,
                    decoration: const InputDecoration(
                      labelText: 'Correct answer (required)',
                    ),
                    items: List.generate(
                      4,
                      (i) => DropdownMenuItem(
                        value: i,
                        child: Text('Answer option ${i + 1}'),
                      ),
                    ),
                    onChanged: (v) => firstCorrect = v,
                    validator: (v) =>
                        v == null ||
                            fields['option${v + 1}']!.text.trim().isEmpty
                        ? 'Choose a non-empty correct answer'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  field(
                    'explanation',
                    'Explanation (optional)',
                    required: false,
                    lines: 3,
                  ),
                  const Text(
                    'Saved as a draft. Review your quiz, then publish it when ready.',
                  ),
                ],
                if (t == 'playlists') ...[
                  const Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: Text(
                      'When YouTube management is on, sync refreshes playlist membership. Your title, description, thumbnail, visibility and display order stay under your control.',
                    ),
                  ),
                  SwitchListTile(
                    title: const Text('Manage this playlist from YouTube'),
                    value: syncManaged,
                    onChanged: widget.canManageYoutube
                        ? (v) => setState(() => syncManaged = v)
                        : null,
                  ),
                  field('youtube_playlist_id', 'YouTube playlist ID'),
                  field('position', 'Sort position'),
                  field(
                    'description',
                    'Description',
                    required: false,
                    lines: 3,
                  ),
                  field(
                    'thumbnail_url',
                    'Thumbnail HTTPS URL',
                    required: false,
                  ),
                  if (playlistPreview != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: StudioThumbnail(
                        key: const ValueKey('studio-form-playlist-image'),
                        url: playlistPreview,
                        label: 'Playlist cover preview',
                        icon: Icons.playlist_play,
                      ),
                    ),
                  SwitchListTile(
                    title: const Text('Active / visible'),
                    value: active,
                    onChanged: widget.canPublish
                        ? (v) => setState(() => active = v)
                        : null,
                  ),
                ],
                if (t == 'videos') ...[
                  field('youtube_url', 'YouTube URL'),
                  if (videoPreview != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: StudioThumbnail(
                        key: const ValueKey('studio-form-video-image'),
                        url: videoPreview,
                        label: 'Video thumbnail preview',
                        icon: Icons.play_arrow_rounded,
                      ),
                    ),
                  field(
                    'description',
                    'Description',
                    required: false,
                    lines: 4,
                  ),
                ],
                if (t == 'channels' || t == 'sections') ...[
                  field('position', 'Sort position'),
                  SwitchListTile(
                    title: const Text('Active / visible'),
                    value: active,
                    onChanged: widget.canPublish
                        ? (v) => setState(() => active = v)
                        : null,
                  ),
                ],
                if (t == 'videos' ||
                    (t == 'announcements' && widget.row != null) ||
                    (t == 'quizzes' && widget.row != null)) ...[
                  DropdownButtonFormField<String>(
                    initialValue: status,
                    decoration: const InputDecoration(
                      labelText: 'Publication status',
                    ),
                    items: ['draft', 'published']
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: widget.canPublish
                        ? (v) => setState(() => status = v!)
                        : null,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Publishing creates a notification event the first time. Quizzes need a published video and valid questions/answers. Save a new quiz as a draft first. Unpublish quizzes before changing questions.',
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!form.currentState!.validate()) return;
            final r = <String, dynamic>{};
            for (final k
                in (t == 'channels'
                    ? ['name', 'handle', 'avatar_url']
                    : t == 'sections'
                    ? ['name']
                    : t == 'videos'
                    ? ['title', 'youtube_url', 'description']
                    : t == 'announcements'
                    ? ['title', 'details', 'event_at', 'location', 'link_url']
                    : t == 'playlists'
                    ? [
                        'title',
                        'youtube_playlist_id',
                        'description',
                        'thumbnail_url',
                      ]
                    : ['title'])) {
              r[k] = fields[k]!.text.trim();
            }
            if (t == 'channels' && fields['avatar_url']!.text.trim().isEmpty) {
              r['avatar_url'] = null;
            }
            if (t == 'channels' || t == 'sections') {
              r['position'] = int.parse(fields['position']!.text);
              r['active'] = active;
            }
            if (t == 'sections' || t == 'videos' || t == 'playlists') {
              r['channel_id'] = channel;
            }
            if (t == 'videos') r['section_id'] = section;
            if (t == 'announcements') {
              r['event_at'] = fields['event_at']!.text.trim().isEmpty
                  ? null
                  : DateTime.parse(
                      fields['event_at']!.text.trim(),
                    ).toUtc().toIso8601String();
              for (final key in ['location', 'link_url']) {
                if ((r[key] as String).isEmpty) r[key] = null;
              }
            }
            if (t == 'quizzes') r['video_id'] = video;
            if (t == 'quizzes' && widget.row == null) {
              final supplied = List.generate(
                4,
                (i) => fields['option${i + 1}']!.text.trim(),
              );
              final kept = [
                for (var i = 0; i < 4; i++)
                  if (supplied[i].isNotEmpty) i,
              ];
              r['question'] = {
                'prompt': fields['prompt']!.text.trim().isEmpty
                    ? fields['title']!.text.trim()
                    : fields['prompt']!.text.trim(),
                'options': [for (final i in kept) supplied[i]],
                'correct_index': kept.indexOf(firstCorrect!),
                'explanation': fields['explanation']!.text.trim(),
              };
            }
            if (t == 'playlists') {
              r['sync_managed'] = syncManaged;
              r['active'] = active;
              r['position'] = int.parse(fields['position']!.text);
            }
            if (t == 'videos' || t == 'quizzes' || t == 'announcements') {
              r['status'] = status;
            }
            Navigator.pop(context, r);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class QuestionEditor extends StatefulWidget {
  final SupabaseClient db;
  final RecordData quiz;
  final List<RecordData> items;
  const QuestionEditor({
    super.key,
    required this.db,
    required this.quiz,
    required this.items,
  });
  @override
  State<QuestionEditor> createState() => _QuestionEditorState();
}

class _QuestionEditorState extends State<QuestionEditor> {
  late final List<RecordData> items = widget.items
      .map((q) => Map<String, dynamic>.from(q))
      .toList();
  bool saving = false;
  String? error;
  bool get editable => widget.quiz['status'] == 'draft';
  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
    contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    title: Text('Questions · ${widget.quiz['title']}'),
    content: SizedBox(
      width: studioDialogWidth(context, 700),
      height: MediaQuery.sizeOf(context).height * .65,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            editable
                ? 'Use 2–4 options and choose the correct answer. Existing 5–6 option questions are preserved; you cannot add more options to them.'
                : 'Published quiz: read only. Close and change its status to draft to edit.',
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: items.length,
              itemBuilder: (_, i) {
                final q = items[i];
                final choices = List<String>.from(q['options']);
                return Card(
                  key: ObjectKey(q),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        TextFormField(
                          initialValue: q['prompt'],
                          enabled: editable && !saving,
                          decoration: InputDecoration(
                            labelText: 'Question ${i + 1}',
                          ),
                          onChanged: (v) => q['prompt'] = v,
                        ),
                        TextFormField(
                          initialValue: q['explanation'] ?? '',
                          enabled: editable && !saving,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText:
                                'Why this answer? (optional explanation)',
                          ),
                          onChanged: (v) => q['explanation'] = v,
                        ),
                        for (var j = 0; j < choices.length; j++)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: TextFormField(
                              initialValue: choices[j],
                              enabled: editable && !saving,
                              decoration: InputDecoration(
                                labelText: 'Option ${j + 1}',
                              ),
                              onChanged: (v) {
                                final a = List<String>.from(q['options']);
                                a[j] = v;
                                q['options'] = a;
                              },
                            ),
                          ),
                        DropdownButtonFormField<int>(
                          key: ValueKey(
                            '${q['correct_index']}-${choices.length}',
                          ),
                          initialValue: q['correct_index'],
                          decoration: const InputDecoration(
                            labelText: 'Correct answer (required)',
                            hintText: 'Choose an option',
                          ),
                          items: List.generate(
                            choices.length,
                            (j) => DropdownMenuItem(
                              value: j,
                              child: Text('Option ${j + 1}'),
                            ),
                          ),
                          onChanged: editable && !saving
                              ? (v) => setState(() => q['correct_index'] = v)
                              : null,
                        ),
                        if (editable)
                          Wrap(
                            children: [
                              TextButton(
                                onPressed: saving || choices.length >= 4
                                    ? null
                                    : () => setState(
                                        () => q['options'] = [
                                          ...q['options'],
                                          '',
                                        ],
                                      ),
                                child: const Text('Add option'),
                              ),
                              TextButton(
                                onPressed: saving || choices.length <= 2
                                    ? null
                                    : () => setState(() {
                                        q['options'] = choices.sublist(
                                          0,
                                          choices.length - 1,
                                        );
                                        if ((q['correct_index'] ?? 0) >=
                                            choices.length - 1) {
                                          q['correct_index'] = null;
                                        }
                                      }),
                                child: const Text('Remove last option'),
                              ),
                              TextButton(
                                onPressed: saving
                                    ? null
                                    : () => setState(() => items.removeAt(i)),
                                child: const Text('Delete question'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (editable)
            TextButton.icon(
              onPressed: saving
                  ? null
                  : () => setState(
                      () => items.add({
                        'prompt': '',
                        'options': ['', '', '', ''],
                        'correct_index': null,
                      }),
                    ),
              icon: const Icon(Icons.add),
              label: const Text('Add question'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      if (editable)
        FilledButton(
          onPressed: saving
              ? null
              : () async {
                  if (items.any(
                    (q) =>
                        '${q['prompt']}'.trim().isEmpty ||
                        (q['options'] as List).any(
                          (o) => '$o'.trim().isEmpty,
                        ) ||
                        q['correct_index'] == null,
                  )) {
                    setState(
                      () => error =
                          'Complete every prompt, option and correct answer.',
                    );
                    return;
                  }
                  setState(() {
                    saving = true;
                    error = null;
                  });
                  try {
                    await widget.db.rpc(
                      'owner_save_questions',
                      params: {
                        'target': widget.quiz['id'],
                        'items': items
                            .map(
                              (q) => {
                                'prompt': q['prompt'],
                                'options': q['options'],
                                'correct_index': q['correct_index'],
                                'explanation': q['explanation'] ?? '',
                              },
                            )
                            .toList(),
                      },
                    );
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    if (mounted) setState(() => error = '$e');
                  } finally {
                    if (mounted) setState(() => saving = false);
                  }
                },
          child: Text(saving ? 'Saving…' : 'Save questions'),
        ),
    ],
  );
}
