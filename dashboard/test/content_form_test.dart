import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:curlymax_dashboard/main.dart';
import 'package:curlymax_dashboard/studio_video_card.dart';

void main() {
  testWidgets('Existing event time is shown in local editing format', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ContentForm(
            table: 'announcements',
            row: {
              'title': 'Live lesson',
              'details': 'Join us',
              'event_at': '2027-01-02T12:00:00Z',
            },
            data: {},
          ),
        ),
      ),
    );
    final field = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Event time (optional)'),
    );
    expect(field.controller!.text, isNot(contains('Z')));
    expect(field.controller!.text, isNot(contains('T')));
  });
  testWidgets('Announcement form saves event details as a draft', (
    tester,
  ) async {
    RecordData? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => saved = await showDialog<RecordData>(
                context: context,
                builder: (_) =>
                    const ContentForm(table: 'announcements', data: {}),
              ),
              child: const Text('New announcement'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('New announcement'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title'),
      'Live lesson',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Details'),
      'Join the learning session.',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Event time (optional)'),
      '2027-01-02 18:00',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved?['status'], 'draft');
    expect(saved?['title'], 'Live lesson');
    expect(saved?['details'], 'Join the learning session.');
    expect(saved?['event_at'], isNotNull);
  });
  testWidgets(
    'One-form quiz saves a draft and safely remaps optional choices',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      RecordData? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<RecordData>(
                    context: context,
                    builder: (_) => const ContentForm(
                      table: 'quizzes',
                      data: {
                        'videos': [
                          {
                            'id': 'v1',
                            'title': 'Video one',
                            'youtube_id': 'abcdefghijk',
                          },
                        ],
                      },
                    ),
                  );
                },
                child: const Text('New quiz'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('New quiz'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video one').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-form-video-image')),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz title'),
        'Which answer?',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Answer option 1'),
        'A',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Answer option 2'),
        'B',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Answer option 4 (optional)'),
        'D',
      );
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(find.text('Choose a non-empty correct answer'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Answer option 4').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(result?['status'], 'draft');
      expect(result?['question'], {
        'prompt': 'Which answer?',
        'options': ['A', 'B', 'D'],
        'correct_index': 2,
        'explanation': '',
      });
    },
  );

  testWidgets('Channel icons reject non-HTTPS URLs', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ContentForm(
            table: 'channels',
            row: {'name': 'CURLYmax', 'handle': '@ashiy_ish'},
            data: {},
          ),
        ),
      ),
    );
    final icon = find.widgetWithText(
      TextFormField,
      'Channel icon HTTPS URL (optional)',
    );
    await tester.enterText(icon, 'http://example.com/icon.png');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Use a public HTTPS image URL'), findsOneWidget);
  });
  testWidgets('Image URLs cannot embed credentials or custom ports', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ContentForm(
            table: 'channels',
            row: {'name': 'CURLYmax', 'handle': '@ashiy_ish'},
            data: {},
          ),
        ),
      ),
    );
    final icon = find.widgetWithText(
      TextFormField,
      'Channel icon HTTPS URL (optional)',
    );
    for (final url in [
      'https://user:password@example.com/icon.png',
      'https://example.com:8443/icon.png',
    ]) {
      await tester.enterText(icon, url);
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(find.text('Use a public HTTPS image URL'), findsOneWidget);
    }
  });
  testWidgets('Channel image preview updates when its URL changes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ContentForm(table: 'channels', data: {}),
        ),
      ),
    );
    final image = find.byKey(const ValueKey('studio-form-channel-image'));
    expect(image, findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Channel icon HTTPS URL (optional)'),
      'https://example.test/icon.png',
    );
    await tester.pump();
    expect(image, findsOneWidget);
  });

  testWidgets(
    'Video form rejects empty input and filters sections by channel',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ContentForm(
              table: 'videos',
              data: {
                'channels': [
                  {'id': 'c1', 'name': 'One'},
                  {'id': 'c2', 'name': 'Two'},
                ],
                'sections': [
                  {'id': 's1', 'channel_id': 'c1', 'name': 'First section'},
                  {'id': 's2', 'channel_id': 'c2', 'name': 'Other section'},
                ],
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(find.text('Required'), findsWidgets);
      await tester.tap(find.text('Channel').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('One').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Section').first);
      await tester.pumpAndSettle();
      expect(find.text('First section'), findsOneWidget);
      expect(find.text('Other section'), findsNothing);
    },
  );
  testWidgets('Video preview follows the edited YouTube link', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ContentForm(
            table: 'videos',
            row: {
              'id': 'v1',
              'title': 'Lesson',
              'youtube_id': 'abcdefghijk',
              'youtube_url': 'https://youtu.be/abcdefghijk',
            },
            data: {},
          ),
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'YouTube URL'),
      'https://youtu.be/lmnopqrstuv',
    );
    await tester.pump();
    expect(
      tester
          .widget<StudioThumbnail>(
            find.byKey(const ValueKey('studio-form-video-image')),
          )
          .url,
      'https://i.ytimg.com/vi/lmnopqrstuv/mqdefault.jpg',
    );
  });
  testWidgets(
    'New quizzes default to draft and explain publication prerequisites',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ContentForm(table: 'quizzes', data: {}),
          ),
        ),
      );
      expect(find.text('Publication status'), findsNothing);
      expect(find.textContaining('Saved as a draft'), findsOneWidget);
    },
  );
}
