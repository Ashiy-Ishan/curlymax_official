import 'dart:convert';
import 'package:curlymax/notification_inbox.dart';
import 'package:curlymax/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late SharedPreferences prefs;
  late SupabaseClient client;
  final paths = <String>[];
  const event = '11111111-1111-1111-1111-111111111111';
  const quiz = '22222222-2222-2222-2222-222222222222';
  const announcement = '33333333-3333-3333-3333-333333333333';
  var showNewAnnouncement = false;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    paths.clear();
    showNewAnnouncement = false;
    client = SupabaseClient(
      'https://unit.test',
      'public-test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        paths.add(request.url.path);
        final kind = request.url.queryParameters['kind'] ?? '';
        return http.Response(
          jsonEncode(
            [
                  {
                    'id': event,
                    'kind': 'quiz',
                    'item_id': quiz,
                    'title': 'Published quiz',
                    'created_at': '2026-11-19T10:00:00Z',
                  },
                  {
                    'id': '44444444-4444-4444-4444-444444444444',
                    'kind': 'announcement',
                    'item_id': announcement,
                    'title': 'Live class next week',
                    'details': 'Bring your questions.',
                    'event_at': '2027-01-02T12:00:00Z',
                    'location': 'Online',
                    'created_at': '2026-11-19T11:00:00Z',
                  },
                  if (showNewAnnouncement)
                    {
                      'id': '55555555-5555-5555-5555-555555555555',
                      'kind': 'announcement',
                      'item_id': '66666666-6666-6666-6666-666666666666',
                      'title': 'New event',
                      'details': 'See you there.',
                      'created_at': '2026-11-20T11:00:00Z',
                    },
                ]
                .where(
                  (row) => kind.contains('announcement')
                      ? row['kind'] == 'announcement'
                      : row['kind'] != 'announcement',
                )
                .toList(),
          ),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDown(() => client.dispose());
  testWidgets(
    'Guest inbox loads only public updates and opens the exact quiz destination',
    (tester) async {
      final store = Store(prefs, client: client);
      addTearDown(store.dispose);

      RecordData? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: NotificationInbox(
            store: store,
            onOpen: (value) => opened = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Live class next week'), findsOneWidget);
      expect(find.text('Published quiz'), findsNothing);
      await tester.tap(find.text('Live class next week'));
      await tester.pumpAndSettle();
      expect(find.text('Bring your questions.'), findsOneWidget);
      expect(find.text('Online'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Videos & quizzes'));
      await tester.pumpAndSettle();
      expect(find.text('Published quiz'), findsOneWidget);
      expect(find.textContaining('Sign in to synchronize'), findsOneWidget);
      expect(paths, ['/rest/v1/notifications', '/rest/v1/notifications']);
      await tester.tap(find.text('Published quiz'));
      await tester.pumpAndSettle();
      expect(opened, {'kind': 'quiz', 'item_id': quiz, 'event_id': event});
      expect(
        paths.any((path) => path.contains('mark_notification_read')),
        false,
      );
    },
  );

  testWidgets('Open inbox refreshes when the catalog receives a live update', (
    tester,
  ) async {
    final store = Store(prefs, client: client);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationInbox(store: store, onOpen: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('New event'), findsNothing);
    showNewAnnouncement = true;
    store.notifyListeners();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('New event'), findsOneWidget);
  });
}
