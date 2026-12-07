import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

enum _PageKind { column, scrollBody, slivers }

const _header = ValueKey('threshold-header');

Future<void> _mount(
  WidgetTester tester, {
  required _PageKind kind,
  required double contentHeight,
  double height = 600,
  bool reverse = false,
}) async {
  const header = SizedBox(key: _header, height: 80, child: Text('Header'));
  final content = SizedBox(
    height: contentHeight - (kind == _PageKind.slivers ? 80 : 0),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 320,
          height: height,
          child: switch (kind) {
            _PageKind.column => DPageSurface(
              framed: false,
              hideHeaderOnScroll: true,
              header: header,
              child: ListView(
                reverse: reverse,
                padding: EdgeInsets.zero,
                children: [content],
              ),
            ),
            _PageKind.scrollBody => DPageSurface(
              framed: false,
              hideHeaderOnScroll: true,

              header: header,
              child: SingleChildScrollView(reverse: reverse, child: content),
            ),
            _PageKind.slivers => DPageSurface.scrollable(
              framed: false,
              hideHeaderOnScroll: true,
              header: header,
              bodyBuilder: (_, geometry) => CustomScrollView(
                reverse: reverse,
                slivers: [
                  SliverToBoxAdapter(child: geometry.spacer),
                  SliverToBoxAdapter(child: content),
                ],
              ),
            ),
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _wheel(WidgetTester tester, double delta) async {
  await tester.sendEventToBinding(
    PointerScrollEvent(
      position: tester.getCenter(find.byType(Scrollable)),
      scrollDelta: Offset(0, delta),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'page headers toggle only at the two-viewport threshold in every scroll form',
    (tester) async {
      for (final kind in _PageKind.values) {
        for (final reverse in [false, if (kind != _PageKind.scrollBody) true]) {
          for (final ratio in [
            1.99,
            2.0,
            if (!reverse && kind != _PageKind.scrollBody) 2.01,
          ]) {
            final viewport = kind == _PageKind.slivers ? 600.0 : 520.0;
            await _mount(
              tester,
              kind: kind,
              reverse: reverse,
              contentHeight: viewport * ratio,
            );
            final position = tester
                .state<ScrollableState>(find.byType(Scrollable))
                .position;
            expect(
              position.viewportDimension,
              viewport,
              reason: 'Viewport at ratio $ratio, reverse $reverse',
            );
            if (reverse) {
              position.jumpTo(position.maxScrollExtent - 100);
              await tester.pumpAndSettle();
            }
            final before = position.pixels;
            await _wheel(tester, 64);
            expect(position.pixels, before + (reverse ? -64 : 64));
            expect(
              find.byKey(_header).hitTestable(),
              ratio < 2 ? findsOneWidget : findsNothing,
              reason: 'Ratio $ratio, reverse $reverse',
            );
            // Continued input must not make a column header cross its own cutoff.
            await _wheel(tester, 64);
            expect(
              find.byKey(_header).hitTestable(),
              ratio < 2 ? findsOneWidget : findsNothing,
              reason: 'Ratio $ratio, reverse $reverse',
            );
            await tester.pump(const Duration(milliseconds: 500));
            await _wheel(tester, -104);
            expect(find.byKey(_header).hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          }
        }
      }
    },
  );

  for (final kind in _PageKind.values) {
    testWidgets('$kind reveals when content or viewport changes ratio', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final resizeViewport in [false, true]) {
        await _mount(tester, kind: kind, contentHeight: 1300);
        await _wheel(tester, 64);
        expect(find.byKey(_header).hitTestable(), findsNothing);

        await _mount(
          tester,
          kind: kind,
          contentHeight: resizeViewport ? 1300 : 1000,
          height: resizeViewport ? 740 : 600,
        );
        expect(find.byKey(_header).hitTestable(), findsOneWidget);
        await _wheel(tester, 64);
        expect(find.byKey(_header).hitTestable(), findsOneWidget);

        await _mount(tester, kind: kind, contentHeight: 1300);
        expect(find.byKey(_header).hitTestable(), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 500));
        await _wheel(tester, 64);
        expect(find.byKey(_header).hitTestable(), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    });
  }
}
