import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/examples/message_examples.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(
    WidgetBuilder builder, {
    double width = 640,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('every frozen example renders narrow, scaled, and RTL', (
    tester,
  ) async {
    for (final example in messageExamples.examples) {
      await tester.pumpWidget(
        host(
          example.builder,
          width: 280,
          scale: 2,
          direction: TextDirection.rtl,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: example.title);
    }
  });

  testWidgets('sender messages put the avatar and bubble at the end', (
    tester,
  ) async {
    for (final (title, sent) in [
      (
        'Overview and composition',
        ['Deploying to prod real quick.', "It's a one-line change."],
      ),
      ('Avatar alignment', ['Can you share the exact error?']),
    ]) {
      final example = messageExamples.examples.singleWhere(
        (value) => value.title == title,
      );
      await tester.pumpWidget(host(example.builder));
      for (final text in sent) {
        final message = find.ancestor(
          of: find.text(text),
          matching: find.byType(DMessage),
        );
        final avatar = find.descendant(
          of: message,
          matching: find.byType(DAvatar),
        );
        Rect rectOf(Type type) => tester.getRect(
          find.ancestor(of: find.text(text), matching: find.byType(type)).first,
        );
        expect(
          tester.getRect(avatar).right,
          moreOrLessEquals(tester.getRect(message).right),
          reason: text,
        );
        expect(
          rectOf(DBubbleContent).right,
          moreOrLessEquals(rectOf(DBubble).right),
          reason: text,
        );
      }
    }
  });

  testWidgets('footer metadata follows an end-aligned message', (tester) async {
    final example = messageExamples.examples.singleWhere(
      (value) => value.title == 'Header and footer',
    );
    await tester.pumpWidget(host(example.builder));
    final footer = tester.getRect(find.text('Read Yesterday'));
    final message = tester.getRect(
      find.ancestor(
        of: find.text('Read Yesterday'),
        matching: find.byType(DMessage),
      ),
    );

    expect(message.right - footer.right, lessThan(footer.left - message.left));
  });

  testWidgets('sender messages without avatars keep every part at the end', (
    tester,
  ) async {
    Future<void> show(String title) => tester.pumpWidget(
      host(
        messageExamples.examples
            .singleWhere((value) => value.title == title)
            .builder,
      ),
    );
    Rect messageAround(Finder part) => tester.getRect(
      find.ancestor(of: part, matching: find.byType(DMessage)).first,
    );
    void expectBubbleAtEnd(String text) {
      final surface = find
          .ancestor(of: find.text(text), matching: find.byType(DBubbleContent))
          .first;
      expect(
        tester.getRect(surface).right,
        moreOrLessEquals(messageAround(surface).right),
        reason: text,
      );
    }

    void expectStatusAtEnd(String label) {
      final status = find.text(label);
      final rect = tester.getRect(status);
      final message = messageAround(status);
      expect(
        message.right - rect.right,
        lessThan(rect.left - message.left),
        reason: label,
      );
    }

    await show('Actions and delivery states');
    expectBubbleAtEnd('Okay, drop me a link. Taking a look...');
    expectStatusAtEnd('Failed to send');

    await show('Attachments');
    expectBubbleAtEnd(
      "Here's the image. Can you add it to the PDF? Use it for the cover page.",
    );
    expectBubbleAtEnd('Thanks. Looks good.');
    final image = find.byType(DAttachment).first;
    expect(
      tester.getRect(image).right,
      moreOrLessEquals(messageAround(image).right),
    );

    await show('Accessibility and status updates');
    expectBubbleAtEnd('Publish the release notes.');
    expectStatusAtEnd('Sending');
  });

  testWidgets('actions expose independent labels and update local state', (
    tester,
  ) async {
    final example = messageExamples.examples.singleWhere(
      (value) => value.title == 'Actions and delivery states',
    );
    await tester.pumpWidget(host(example.builder));

    for (final label in ['Copy', 'Like', 'Dislike', 'Retry']) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    await tester.tap(find.bySemanticsLabel('Copy'));
    await tester.pump();
    expect(find.text('Message copied'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Like'));
    await tester.pump();
    expect(find.text('Helpful feedback selected'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Dislike'));
    await tester.pump();
    expect(find.text('Not helpful feedback selected'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Retry'));
    await tester.pump();
    expect(find.text('Delivered'), findsOneWidget);
  });

  testWidgets('attachment download is a real independently labeled action', (
    tester,
  ) async {
    final example = messageExamples.examples.singleWhere(
      (value) => value.title == 'Attachments',
    );
    await tester.pumpWidget(host(example.builder));

    expect(find.byType(DAttachment), findsNWidgets(2));
    await tester.tap(find.bySemanticsLabel('Download'));
    await tester.pump();
    expect(find.text('Download started'), findsOneWidget);
  });

  testWidgets('status controls preserve live status semantics', (tester) async {
    final example = messageExamples.examples.singleWhere(
      (value) => value.title == 'Accessibility and status updates',
    );
    await tester.pumpWidget(host(example.builder));

    var status = tester.getSemantics(find.byType(DMessageStatus).first);
    expect(status.label, 'Sending');
    expect(status.flagsCollection.isLiveRegion, isTrue);
    await tester.tap(find.text('failed'));
    await tester.pump();
    status = tester.getSemantics(find.byType(DMessageStatus).first);
    expect(status.label, 'Failed to send');
    expect(status.flagsCollection.isLiveRegion, isTrue);
  });
}
