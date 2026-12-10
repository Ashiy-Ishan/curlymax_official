import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:curlymax/main.dart';
import 'package:curlymax/app_theme.dart';
import 'package:curlymax/notifications.dart';
import 'package:curlymax/store.dart';

class NoteStore extends Store {
  NoteStore(super.prefs, {required super.client});
  final saved = <String>[];
  List<RecordData> noteRows = [];
  int noteReads = 0;
  @override
  Future<List<RecordData>> notes(String video) async {
    noteReads++;
    return noteRows;
  }

  @override
  Future<String> saveNote(
    String video,
    String body, {
    String? id,
    bool create = false,
  }) async {
    saved.add(body);
    return id!;
  }
}

class HistoryStore extends Store {
  HistoryStore(super.prefs, {required super.client});
  int attemptReads = 0;
  final attemptRows = <RecordData>[
    {
      'quiz_id': 'q',
      'score': 2,
      'total': 3,
      'points': 200,
      'submitted_at': '2026-12-09T10:00:00Z',
    },
  ];
  @override
  bool get signedIn => true;
  @override
  Future<List<RecordData>> attempts() async {
    attemptReads++;
    return attemptRows;
  }
}

class RefreshTrackingStore extends Store {
  RefreshTrackingStore(
    super.prefs, {
    required super.client,
    required super.backendUrl,
  });
  int refreshCalls = 0;
  @override
  Future<void> refresh() async {
    refreshCalls++;
    error = null;
    notifyListeners();
  }
}

void main() {
  test('Learning theme keeps light purple and uses OLED lime in dark mode', () {
    expect(
      curlyTheme(Brightness.light).colorScheme.primary,
      const Color(0xFF6D28D2),
    );
    expect(curlyTheme(Brightness.light).colorScheme.surface, Colors.white);
    expect(
      curlyTheme(Brightness.dark).colorScheme.primary,
      const Color(0xFFCEFF5E),
    );
    expect(
      curlyTheme(Brightness.dark).colorScheme.surface,
      const Color(0xFF0A0D08),
    );
  });
  test('Playlist counts read naturally', () {
    expect(videoCountLabel(1), '1 video');
    expect(videoCountLabel(2), '2 videos');
  });
  test('Quiz scorecard counts unique quizzes and retries separately', () {
    final totals = quizScoreTotals([
      {'quiz_id': 'a', 'score': 2, 'total': 3, 'points': 200},
      {'quiz_id': 'a', 'score': 3, 'total': 3, 'points': 350},
      {'quiz_id': 'b', 'score': 1, 'total': 2, 'points': 100},
    ]);
    expect(totals.quizzesCompleted, 2);
    expect(totals.attempts, 3);
    expect(totals.correct, 6);
    expect(totals.wrong, 2);
    expect(totals.points, 650);
    expect(totals.accuracy, 75);
  });
  test(
    'Channel logos prefer a manual override and fall back to the automatic YouTube logo',
    () {
      const automatic = 'https://yt3.ggpht.com/channel';
      expect(channelLogoUrl({'youtube_avatar_url': automatic}), automatic);
      expect(
        channelLogoUrl({'avatar_url': '', 'youtube_avatar_url': automatic}),
        automatic,
      );
      expect(
        channelLogoUrl({
          'avatar_url': 'https://example.test/manual.png',
          'youtube_avatar_url': automatic,
        }),
        'https://example.test/manual.png',
      );
      expect(
        channelLogoUrl({
          'avatar_url': 'http://example.test/icon',
          'youtube_avatar_url': automatic,
        }),
        automatic,
      );
      expect(
        channelLogoUrl({'avatar_url': 'https://user:secret@example.test/icon'}),
        isNull,
      );
      expect(channelLogoUrl(null), isNull);
    },
  );
  late Store store;
  late SupabaseClient client;
  late Notifications notifications;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = SupabaseClient(
      'https://unit.test',
      'public-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    store = Store(
      await SharedPreferences.getInstance(),
      client: client,
      backendUrl: 'https://unit.test',
    );
    notifications = Notifications();
  });
  tearDown(() async {
    store.dispose();
    notifications.dispose();
    await client.dispose();
  });
  Widget home() => MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: Home(key: UniqueKey(), store: store, notifications: notifications),
  );

  testWidgets(
    'Unconfigured build gives a real setup state and no sample content',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: const ConfigurationScreen(details: 'Missing project settings'),
        ),
      );
      expect(
        find.text('This installation is not connected yet.'),
        findsOneWidget,
      );
      expect(find.textContaining('DEMO'), findsNothing);
      expect(find.text('Continue as demo viewer'), findsNothing);
      expect(find.bySemanticsLabel('CURLYmax app logo'), findsOneWidget);
    },
  );

  testWidgets('Guest sees only supplied catalog content and latest upload', (
    tester,
  ) async {
    store.channels = [
      {'id': 'c1', 'name': 'Ashiy Ish', 'handle': '@ashiy_ish'},
    ];
    store.sections = [
      {'id': 's1', 'channel_id': 'c1', 'name': 'Latest videos'},
    ];
    store.videos = [
      {
        'id': 'v1',
        'channel_id': 'c1',
        'section_id': 's1',
        'title': 'Published channel upload',
        'youtube_id': 'abcdefghijk',
      },
    ];
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    expect(find.text('LATEST UPLOAD'), findsOneWidget);
    expect(find.text('Published channel upload'), findsWidgets);
    expect(find.textContaining('DEMO'), findsNothing);
    expect(store.signedIn, isFalse);
  });

  testWidgets('No catalog produces an honest empty state', (tester) async {
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    expect(find.text('Something good is on the way'), findsOneWidget);
    expect(find.text('LATEST UPLOAD'), findsNothing);
  });

  testWidgets(
    'Channel selector appears dynamically and filters channel content',
    (tester) async {
      store.channels = [
        {'id': 'c1', 'name': 'Ashiy Ish', 'handle': '@ashiy_ish'},
      ];
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Choose channel'), findsOneWidget);
      store.channels.add({
        'id': 'c2',
        'name': 'CURLYmax Tech',
        'handle': '@curlymaxtech',
      });
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      final selector = find.byTooltip('Choose channel');
      expect(selector, findsOneWidget);
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.text('CURLYmax Tech').last);
      await tester.pumpAndSettle();
      expect(find.text('@curlymaxtech'), findsOneWidget);
      expect(store.prefs.getString('selected_channel:https://unit.test'), 'c2');
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.text('@curlymaxtech'), findsOneWidget);
      expect(find.text('Something good is on the way'), findsOneWidget);
    },
  );

  testWidgets('Sign-in presents real Google and email controls only', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: AuthScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Sign in with email'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('Continue as demo viewer'), findsNothing);
    await tester.tap(find.text('Sign in with email'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter an email and a password of at least 8 characters.'),
      findsOneWidget,
    );
  });
  test('Catalog sorting uses upload timestamps and real view counts only', () {
    store.videos = [
      {
        'id': 'old',
        'channel_id': 'c',
        'youtube_published_at': '2020-01-01',
        'published_at': '2025-01-01',
        'view_count': 900,
      },
      {
        'id': 'new',
        'channel_id': 'c',
        'youtube_published_at': '2024-01-01',
        'view_count': 100,
      },
      {'id': 'manual', 'channel_id': 'c', 'published_at': '2023-01-01'},
    ];
    store.playlistVideos = [
      {'playlist_id': 'p', 'video_id': 'new'},
      {'playlist_id': 'p', 'video_id': 'old'},
    ];
    expect(store.channelUploads('c').map((v) => v['id']), [
      'new',
      'manual',
      'old',
    ]);
    expect(store.channelUploads('c', playlistId: 'p').map((v) => v['id']), [
      'new',
      'old',
    ]);
    expect(store.popularUploads('c').map((v) => v['id']), ['old', 'new']);
  });

  test(
    'Playlist defaults to YouTube positions and can sort by upload time',
    () {
      final videos = [
        {'id': 'new', 'youtube_published_at': '2024-01-01'},
        {'id': 'old', 'youtube_published_at': '2020-01-01'},
      ];
      final membership = [
        {'playlist_id': 'p', 'video_id': 'old', 'position': 0},
        {'playlist_id': 'p', 'video_id': 'new', 'position': 1},
      ];
      sortPlaylistVideos(videos, membership, 'p', PlaylistOrder.youtube);
      expect(videos.map((v) => v['id']), ['old', 'new']);
      sortPlaylistVideos(videos, membership, 'p', PlaylistOrder.newest);
      expect(videos.map((v) => v['id']), ['new', 'old']);
      sortPlaylistVideos(videos, membership, 'p', PlaylistOrder.oldest);
      expect(videos.map((v) => v['id']), ['old', 'new']);
    },
  );

  testWidgets('Welcome explains guest access and account benefits', (
    tester,
  ) async {
    var guest = false;
    await tester.pumpWidget(
      MaterialApp(
        home: WelcomeScreen(onGuest: () => guest = true, onSignIn: () {}),
      ),
    );
    expect(find.textContaining('private notes across devices'), findsOneWidget);
    expect(find.text('Continue as guest'), findsOneWidget);
    await tester.tap(find.text('Continue as guest'));
    expect(guest, isTrue);
  });

  testWidgets('Video shows its thumbnail until Play is tapped', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VideoScreen(
          store: store,
          video: {
            'id': 'v1',
            'title': 'Learn something',
            'youtube_id': 'abcdefghijk',
            'description': 'A lesson',
          },
        ),
      ),
    );
    final poster = find.byKey(const Key('video-poster'));
    expect(poster, findsOneWidget);
    expect(
      (tester
                  .widget<Image>(
                    find.descendant(of: poster, matching: find.byType(Image)),
                  )
                  .image
              as NetworkImage)
          .url,
      'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg',
    );
    expect(find.text('Play video'), findsOneWidget);
  });

  testWidgets('Note editor saves only after tapping Save note', (tester) async {
    final noteStore = NoteStore(
      await SharedPreferences.getInstance(),
      client: client,
    );
    RecordData? savedNote;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  savedNote = await Navigator.push<RecordData>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => NoteEditor(store: noteStore, video: 'v'),
                    ),
                  ),
              child: const Text('Open note'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open note'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Checklist'));
    await tester.enterText(find.byType(TextField), '☐ Try this idea');
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(noteStore.saved, isEmpty);
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Save note'));
    await tester.pumpAndSettle();
    expect(noteStore.saved, ['☐ Try this idea']);
    expect(savedNote?['body'], '☐ Try this idea');
    noteStore.dispose();
  });

  testWidgets('Saved note appears with its date without another fetch', (
    tester,
  ) async {
    final noteStore = NoteStore(
      await SharedPreferences.getInstance(),
      client: client,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotesPanel(store: noteStore, video: 'v'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'My thought');
    await tester.tap(find.text('Save note'));
    await tester.pumpAndSettle();
    expect(find.text('My thought'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d{4}')), findsWidgets);
    expect(noteStore.noteReads, 1);
    noteStore.dispose();
  });

  testWidgets(
    'Note cards reveal actions on tap and keep New note uncluttered',
    (tester) async {
      final noteStore = NoteStore(
        await SharedPreferences.getInstance(),
        client: client,
      );
      noteStore.noteRows = [
        {
          'id': 'n1',
          'body': 'A useful lesson to remember',
          'updated_at': '2026-12-10T10:00:00Z',
        },
        {
          'id': 'n2',
          'body': 'Another learning note',
          'updated_at': '2026-12-10T11:00:00Z',
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotesPanel(store: noteStore, video: 'v'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('New note'), findsOneWidget);
      expect(find.byTooltip('Refresh notes'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Delete'), findsNothing);
      final firstCard = find
          .ancestor(
            of: find.text('A useful lesson to remember'),
            matching: find.byType(Card),
          )
          .first;
      final compactHeight = tester.getSize(firstCard).height;
      expect(compactHeight, lessThan(128));
      await tester.tap(find.text('A useful lesson to remember'));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(tester.getSize(firstCard).height, greaterThan(compactHeight));
      await tester.tap(find.text('Another learning note'));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Save note'), findsOneWidget);
      await tester.tap(find.byTooltip('Done editing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this note?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(
        tester.binding.platformDispatcher.clearTextScaleFactorTestValue,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      noteStore.dispose();
    },
  );

  testWidgets(
    'Mobile playlist selection filters compact cards and exposes play semantics',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.channels = [
        {'id': 'c', 'name': 'Channel', 'handle': '@channel'},
      ];
      store.playlists = [
        {'id': 'p1', 'channel_id': 'c', 'title': 'Learning'},
        {'id': 'p2', 'channel_id': 'c', 'title': 'Empty collection'},
      ];
      store.videos = [
        {
          'id': 'v',
          'channel_id': 'c',
          'title': 'Learn something',
          'youtube_id': 'abcdefghijk',
          'published_at': '2024-01-01',
        },
      ];
      store.playlistVideos = [
        {'playlist_id': 'p1', 'video_id': 'v'},
      ];
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Videos'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('featured-playlist-carousel')),
        findsOneWidget,
      );
      expect(find.widgetWithText(ChoiceChip, 'Learning'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.byType(CompactVideoCard), findsOneWidget);
      expect(find.text('Learn something'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(RegExp('Play Learn something')),
        findsOneWidget,
      );
      semantics.dispose();
      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, 'Empty collection'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Empty collection'));
      await tester.pumpAndSettle();
      expect(find.text('This playlist is waiting for videos'), findsOneWidget);
      expect(find.byType(CompactVideoCard), findsNothing);
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Videos').last);
      await tester.pumpAndSettle();
      expect(find.text('This playlist is waiting for videos'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'All'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await tester.pumpAndSettle();
      expect(find.text('Learn something'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Playlist tab without catalog explains empty state', (
    tester,
  ) async {
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Videos'));
    await tester.pumpAndSettle();
    expect(find.text('No playlists yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Playlist detail searches only its own videos', (tester) async {
    store.playlists = [
      {
        'id': 'p',
        'channel_id': 'c',
        'title': 'Flutter lessons',
        'description': 'Learn Flutter',
      },
    ];
    store.videos = [
      {
        'id': 'v1',
        'channel_id': 'c',
        'title': 'Widgets',
        'youtube_id': 'abcdefghijk',
      },
      {
        'id': 'v2',
        'channel_id': 'c',
        'title': 'Layouts',
        'youtube_id': 'abcdefghijl',
      },
    ];
    store.playlistVideos = [
      {'playlist_id': 'p', 'video_id': 'v1', 'position': 0},
      {'playlist_id': 'p', 'video_id': 'v2', 'position': 1},
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: PlaylistDetailScreen(
          store: store,
          playlist: store.playlists.first,
          channelId: 'c',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 videos'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(find.text('Widgets'), findsOneWidget);
    expect(find.text('Layouts'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'widgets');
    await tester.pumpAndSettle();
    expect(find.text('Widgets'), findsOneWidget);
    expect(find.text('Layouts'), findsNothing);
  });
  testWidgets(
    'Carousel indicators open a page without changing the selected filter',
    (tester) async {
      store.playlists = [
        {'id': 'p1', 'channel_id': 'c', 'title': 'First'},
        {'id': 'p2', 'channel_id': 'c', 'title': 'Second'},
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturedPlaylistCarousel(
              playlists: store.playlists,
              store: store,
              channelId: 'c',
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Show playlist 2'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(find.byTooltip('Resume carousel'), findsOneWidget);
      await tester.tap(find.byTooltip('Resume carousel'));
      await tester.pump();
      expect(find.byTooltip('Pause carousel'), findsOneWidget);
    },
  );
  testWidgets(
    'Start learning opens the first video in YouTube playlist order',
    (tester) async {
      final playlist = {'id': 'p', 'channel_id': 'c', 'title': 'Course'};
      store.playlists = [playlist];
      store.videos = [
        {
          'id': 'new',
          'channel_id': 'c',
          'title': 'Second lesson',
          'description': '',
          'youtube_id': 'abcdefghijk',
        },
        {
          'id': 'old',
          'channel_id': 'c',
          'title': 'First lesson',
          'description': '',
          'youtube_id': 'abcdefghijl',
        },
      ];
      store.playlistVideos = [
        {'playlist_id': 'p', 'video_id': 'old', 'position': 0},
        {'playlist_id': 'p', 'video_id': 'new', 'position': 1},
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturedPlaylistCarousel(
              playlists: store.playlists,
              store: store,
              channelId: 'c',
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start learning'));
      await tester.pumpAndSettle();
      expect(find.text('First lesson'), findsOneWidget);
    },
  );
  testWidgets('Playlist carousel fits a narrow phone with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    store.playlists = [
      {
        'id': 'p',
        'channel_id': 'c',
        'title': 'A long learning playlist title',
        'description': 'An introduction with many lessons',
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: FeaturedPlaylistCarousel(
              playlists: store.playlists,
              store: store,
              channelId: 'c',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('Home content stays readable on a wide tablet', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    store.channels = [
      {'id': 'c', 'name': 'Channel'},
    ];
    store.videos = [
      {
        'id': 'v',
        'channel_id': 'c',
        'title': 'Wide lesson',
        'description': '',
        'youtube_id': 'abcdefghijk',
      },
    ];
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(VideoCard)).width,
      lessThanOrEqualTo(850),
    );
  });
  testWidgets(
    'Compact video remains readable at large text on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: CompactVideoCard(
                  video: {
                    'title': 'A longer video title that remains readable',
                    'youtube_id': 'abcdefghijk',
                    'view_count': 123456,
                  },
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('A longer video title that remains readable'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Channel picker shows icons and updates while open', (
    tester,
  ) async {
    store.channels = [
      {'id': 'a', 'name': 'Ashiy Ish', 'handle': '@a'},
    ];
    await tester.pumpWidget(home());
    await tester.tap(find.byTooltip('Choose channel'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a channel'), findsOneWidget);
    expect(find.text('AI'), findsWidgets);
    store.channels.addAll([
      {'id': 'b', 'name': 'Tech', 'handle': '@tech'},
      {'id': 'hidden', 'name': 'Inactive', 'active': false},
    ]);
    // A catalog refresh notifies the same listener used by the open picker.
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    store.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Tech'), findsOneWidget);
    expect(find.text('Inactive'), findsNothing);
    await tester.tap(find.text('Tech'));
    await tester.pumpAndSettle();
    expect(find.text('@tech'), findsOneWidget);
    expect(find.text('Choose a channel'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Invalid remembered channel falls back to an active channel', (
    tester,
  ) async {
    await store.prefs.setString(
      'selected_channel:https://unit.test',
      'removed',
    );
    store.channels = [
      {'id': 'a', 'name': 'Active', 'handle': '@active'},
    ];
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    expect(find.text('@active'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Four tabs keep selection and offer quizzes and settings', (
    tester,
  ) async {
    store.channels = [
      {'id': 'c', 'name': 'Channel', 'handle': '@channel'},
    ];
    store.videos = [
      {
        'id': 'v',
        'channel_id': 'c',
        'title': 'Flutter basics',
        'description': 'A Flutter lesson',
        'youtube_id': 'abcdefghijk',
        'published_at': '2024-01-01',
      },
    ];
    store.quizzes = [
      {'id': 'q', 'video_id': 'v', 'title': 'Check your Flutter knowledge'},
    ];
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(
      tester
          .widgetList<AnimatedSwitcher>(find.byType(AnimatedSwitcher))
          .any(
            (switcher) =>
                switcher.duration == const Duration(milliseconds: 250),
          ),
      isTrue,
    );
    await tester.tap(find.text('Quizzes').last);
    await tester.pumpAndSettle();
    expect(find.text('Check your Flutter knowledge'), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
    await tester.tap(find.text('Check your Flutter knowledge'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to CURLYmax'), findsOneWidget);
    expect(store.pending?['item_id'], 'q');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.text('Refresh catalog'), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      3,
    );
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    expect(find.text('Your next idea starts here.'), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
  });

  testWidgets('Navigation remains usable on a narrow phone with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: curlyTheme(Brightness.dark),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Home(store: store, notifications: notifications),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Quiz scores live in Quizzes and not Settings', (tester) async {
    final history = HistoryStore(
      await SharedPreferences.getInstance(),
      client: client,
    );
    addTearDown(history.dispose);
    history.channels = [
      {'id': 'c', 'name': 'Channel'},
    ];
    history.videos = [
      {
        'id': 'v',
        'channel_id': 'c',
        'title': 'Lesson',
        'youtube_id': 'abcdefghijk',
      },
    ];
    history.quizzes = [
      {'id': 'q', 'video_id': 'v', 'title': 'Lesson quiz'},
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Home(store: history, notifications: notifications),
      ),
    );
    await tester.tap(find.text('Quizzes').last);
    await tester.pumpAndSettle();
    expect(find.text('Your scorecard'), findsOneWidget);
    expect(find.text('Completed quizzes'), findsOneWidget);
    expect(find.text('Correct answers'), findsOneWidget);
    expect(find.text('Wrong answers'), findsOneWidget);
    expect(find.text('200 points earned'), findsOneWidget);
    expect(find.text('67% accuracy'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('2 / 3'), 240);
    expect(find.text('2 / 3'), findsOneWidget);
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.text('Your scorecard'), findsNothing);
    history.attemptRows.add({
      'quiz_id': 'q',
      'score': 3,
      'total': 3,
      'points': 350,
      'submitted_at': '2026-12-09T11:00:00Z',
    });
    await tester.tap(find.text('Quizzes').last);
    await tester.pumpAndSettle();
    expect(find.text('550 points earned'), findsOneWidget);
    expect(history.attemptReads, 2);
  });

  testWidgets(
    'Channel avatar shows refresh and connection status in theme colors',
    (tester) async {
      store.channels = [
        {'id': 'c', 'name': 'Channel'},
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: curlyTheme(Brightness.dark),
          home: Home(store: store, notifications: notifications),
        ),
      );
      await tester.pumpAndSettle();
      var ring = tester.widget<CircularProgressIndicator>(
        find.byKey(const Key('channel-status-ring')),
      );
      final button = find.ancestor(
        of: find.byKey(const Key('channel-status-ring')),
        matching: find.byType(IconButton),
      );
      expect(tester.getSize(button), const Size(48, 48));
      expect(
        tester.getCenter(find.byKey(const Key('channel-status-ring'))),
        tester.getCenter(find.byType(ChannelAvatar)),
      );
      expect(ring.value, 1);
      expect(ring.color, const Color(0xFFCEFF5E));
      store.loading = true;
      store.notifyListeners();
      await tester.pump();
      ring = tester.widget<CircularProgressIndicator>(
        find.byKey(const Key('channel-status-ring')),
      );
      expect(ring.value, isNull);
      store.loading = false;
      store.error = 'Can’t reach CURLYmax';
      store.notifyListeners();
      await tester.pumpAndSettle();
      ring = tester.widget<CircularProgressIndicator>(
        find.byKey(const Key('channel-status-ring')),
      );
      expect(ring.value, 1);
      expect(ring.color, curlyTheme(Brightness.dark).colorScheme.error);
    },
  );

  testWidgets(
    'Home keeps latest upload visible and retries from channel icon',
    (tester) async {
      store.dispose();
      final tracking = RefreshTrackingStore(
        await SharedPreferences.getInstance(),
        client: client,
        backendUrl: 'https://unit.test',
      );
      store = tracking;
      store.channels = [
        {'id': 'c', 'name': 'CURLYmax'},
      ];
      store.videos = [
        {
          'id': 'v',
          'channel_id': 'c',
          'title': 'Latest lesson',
          'youtube_id': 'abcdefghijk',
        },
      ];
      store.error = 'Can’t reach CURLYmax. Saved catalog may be out of date.';
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.text('LATEST UPLOAD'), findsOneWidget);
      expect(find.text('Latest lesson'), findsWidgets);
      expect(find.text('Retry connection'), findsNothing);
      await tester.tap(find.byTooltip('Channel connection issue'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(store.error!), findsOneWidget);
      expect(find.text('Choose channel'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(tracking.refreshCalls, 1);
      expect(find.text('LATEST UPLOAD'), findsOneWidget);

      store.loading = true;
      store.notifyListeners();
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('LATEST UPLOAD'), findsOneWidget);
    },
  );
}
