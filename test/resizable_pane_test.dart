import 'dart:ui' show PointerDeviceKind, SemanticsAction, SemanticsActionEvent;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/shell/resizable_pane.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'resize observers report pointer and keyboard interaction boundaries',
    (tester) async {
      final controller = _controller();
      addTearDown(controller.dispose);
      final events = <String>[];
      await _pumpPane(
        tester,
        controller: controller,
        onResizeStart: () => events.add('start'),
        onResizeEnd: () => events.add('end'),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('shared-resize-handle'))),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(events, ['start']);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(events, ['start', 'end']);
      await _requestResizeFocus(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(events, ['start', 'end', 'start']);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(events, ['start', 'end', 'start', 'end']);
    },
  );

  testWidgets('resize grip follows its logical edge and keyboard binding', (
    tester,
  ) async {
    for (final testCase
        in <
          ({
            String name,
            ResizablePaneEdge edge,
            TextDirection direction,
            LogicalKeyboardKey growKey,
            bool handleOnLeft,
          })
        >[
          (
            name: 'LTR leading',
            edge: ResizablePaneEdge.leading,
            direction: TextDirection.ltr,
            growKey: LogicalKeyboardKey.arrowLeft,
            handleOnLeft: true,
          ),
          (
            name: 'LTR trailing',
            edge: ResizablePaneEdge.trailing,
            direction: TextDirection.ltr,
            growKey: LogicalKeyboardKey.arrowRight,
            handleOnLeft: false,
          ),
          (
            name: 'RTL leading',
            edge: ResizablePaneEdge.leading,
            direction: TextDirection.rtl,
            growKey: LogicalKeyboardKey.arrowRight,
            handleOnLeft: false,
          ),
          (
            name: 'RTL trailing',
            edge: ResizablePaneEdge.trailing,
            direction: TextDirection.rtl,
            growKey: LogicalKeyboardKey.arrowLeft,
            handleOnLeft: true,
          ),
        ]) {
      final writes = <double>[];
      final controller = _controller(writes: writes);
      addTearDown(controller.dispose);
      await _pumpPane(
        tester,
        controller: controller,
        edge: testCase.edge,
        direction: testCase.direction,
      );

      final pane = tester.getRect(find.byKey(const ValueKey('pane')));
      final handle = tester.getRect(
        find.byKey(const ValueKey('shared-resize-handle')),
      );
      if (testCase.handleOnLeft) {
        expect(handle.left, pane.left, reason: testCase.name);
      } else {
        expect(handle.right, pane.right, reason: testCase.name);
      }

      await _requestResizeFocus(tester);
      await tester.sendKeyEvent(testCase.growKey);
      await tester.pump();

      expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 256);
      expect(writes, [256], reason: testCase.name);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'gutter resizes without covering content on either edge: $direction',
      (tester) async {
        for (final edge in ResizablePaneEdge.values) {
          final writes = <double>[];
          final controller = _controller(writes: writes);
          addTearDown(controller.dispose);
          const contentKey = ValueKey('gutter-content');
          await _pumpPane(
            tester,
            controller: controller,
            direction: direction,
            edge: edge,
            gap: 12,
            platform: TargetPlatform.macOS,
            child: const SizedBox.expand(key: contentKey),
          );
          final handle = find.byKey(const ValueKey('shared-resize-handle'));
          final content = find.byKey(contentKey);
          final contentRect = tester.getRect(content);
          final handleRect = tester.getRect(handle);
          expect(handleRect.size, const Size(4, 36));
          expect(contentRect.width, 228);
          expect(contentRect.overlaps(handleRect), isFalse);
          final growsRight =
              (edge == ResizablePaneEdge.trailing) ==
              (direction == TextDirection.ltr);
          // Every corner of the visible grip resizes; the surrounding gutter
          // does not own pointer input.
          for (final fraction in [
            const Offset(.05, .05),
            const Offset(.95, .05),
            const Offset(.05, .95),
            const Offset(.95, .95),
          ]) {
            final rect = tester.getRect(handle);
            final before = controller.value;
            final gesture = await tester.startGesture(
              Offset(
                rect.left + rect.width * fraction.dx,
                rect.top + rect.height * fraction.dy,
              ),
            );
            await gesture.moveBy(Offset(growsRight ? 20 : -20, 0));
            await gesture.moveBy(Offset(growsRight ? 20 : -20, 0));
            await gesture.up();
            await tester.pumpAndSettle();
            expect(controller.value, greaterThan(before));
          }
          expect(tester.getSize(content).width, greaterThan(228));
          expect(
            tester.getRect(content).overlaps(tester.getRect(handle)),
            isFalse,
          );
          expect(writes, isNotEmpty);
          final width = controller.value;
          final outside = await tester.startGesture(
            tester.getRect(handle).centerLeft - const Offset(1, 0),
          );
          await outside.moveBy(Offset(growsRight ? 40 : -40, 0));
          await outside.up();
          await tester.pumpAndSettle();
          expect(controller.value, width);
          await _requestResizeFocus(tester);
          await tester.sendKeyEvent(
            growsRight
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft,
          );
          await tester.pumpAndSettle();
          expect(controller.value, width + 16);
          expect(tester.takeException(), isNull, reason: edge.name);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }

  for (final direction in TextDirection.values) {
    testWidgets('resize edge and scrollbar stay independent in $direction', (
      tester,
    ) async {
      final controller = _controller();
      final scroll = ScrollController();
      addTearDown(controller.dispose);
      addTearDown(scroll.dispose);
      await _pumpPane(
        tester,
        controller: controller,
        direction: direction,
        platform: TargetPlatform.macOS,
        child: DScrollBar(
          controller: scroll,
          child: ListView.builder(
            controller: scroll,
            itemCount: 100,
            itemExtent: 40,
            itemBuilder: (_, index) => Text('Item $index'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final handle = tester.getRect(
        find.byKey(const ValueKey('shared-resize-handle')),
      );
      final viewport = tester.getRect(find.byType(ListView));
      final ltr = direction == TextDirection.ltr;
      expect(handle.width, 1);
      // Content still paints all the way to the pane edge: no exposed gutter.
      expect(viewport, tester.getRect(find.byKey(const ValueKey('pane'))));

      // Even the outermost pixel must belong to resize, not the scroll thumb.
      final edge = Offset(ltr ? handle.right - 0.5 : handle.left + 0.5, 10);
      final resize = await tester.startGesture(
        edge,
        kind: PointerDeviceKind.mouse,
      );
      await resize.moveBy(Offset(ltr ? 30 : -30, 0));
      await resize.moveBy(Offset(ltr ? 20 : -20, 0));
      await resize.up();
      await tester.pumpAndSettle();
      expect(controller.value, greaterThan(240));
      expect(scroll.offset, 0);

      final width = controller.value;
      final resizedViewport = tester.getRect(find.byType(ListView));
      final thumb = Offset(
        ltr ? resizedViewport.right - 4 : resizedViewport.left + 4,
        resizedViewport.top + 10,
      );
      final drag = await tester.startGesture(
        thumb,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, 60));
      await drag.up();
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(controller.value, width);
    });
  }

  testWidgets('pointer bursts retain every delta before the next frame', (
    tester,
  ) async {
    final writes = <double>[];
    final controller = _controller(writes: writes);
    addTearDown(controller.dispose);
    await _pumpPane(tester, controller: controller);
    final handle = find.byKey(const ValueKey('shared-resize-handle'));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    final startWidth = controller.value;

    // A high-frequency pointer can deliver several updates per display frame.
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(2, 0));
    }
    expect(controller.value - startWidth, 16);
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('pane'))).width,
      startWidth + 16,
    );
    expect(writes, isEmpty);
    await gesture.up();
    expect(writes, [startWidth + 16]);
  });

  testWidgets(
    'pointer bursts clamp and immediately reverse at a temporary maximum',
    (tester) async {
      final writes = <double>[];
      final controller = _controller(initialWidth: 480, writes: writes);
      addTearDown(controller.dispose);
      await _pumpPane(tester, controller: controller, maximumWidth: 376);
      final handle = find.byKey(const ValueKey('shared-resize-handle'));
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(2, 0));
      }
      expect(controller.value, 480);
      expect(writes, isEmpty);
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(-2, 0));
      }
      expect(controller.value, 360);
      await gesture.up();
      await tester.pump();
      expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 360);
      expect(writes, [360]);
    },
  );

  testWidgets('narrow constraints clamp without replacing the preference', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final writes = <double>[];
    final controller = _controller(initialWidth: 480, writes: writes);
    addTearDown(controller.dispose);
    await _pumpPane(tester, controller: controller, maximumWidth: 376);

    final handle = find.byKey(const ValueKey('shared-resize-handle'));
    expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 376);
    expect(
      tester
          .getSemantics(handle)
          .getSemanticsData()
          .hasAction(SemanticsAction.increase),
      isFalse,
    );
    expect(controller.resizeBy(16, maximum: 376), isFalse);
    await controller.flush();
    expect(writes, isEmpty);

    await _pumpPane(tester, controller: controller, maximumWidth: 600);
    expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 480);
    expect(controller.value, 480);
    semantics.dispose();
  });

  testWidgets('live direction changes retain resize focus and reverse growth', (
    tester,
  ) async {
    final writes = <double>[];
    final controller = _controller(writes: writes);
    addTearDown(controller.dispose);
    await _pumpPane(tester, controller: controller);
    await _requestResizeFocus(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.value, 256);

    await _pumpPane(
      tester,
      controller: controller,
      direction: TextDirection.rtl,
    );
    final pane = tester.getRect(find.byKey(const ValueKey('pane')));
    final handle = tester.getRect(
      find.byKey(const ValueKey('shared-resize-handle')),
    );
    expect(handle.left, pane.left);
    expect(
      tester
          .widget<Focus>(find.byKey(const ValueKey('shared-resize-focus')))
          .focusNode!
          .hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(controller.value, 272);
    expect(writes, [256, 272]);
  });

  testWidgets('semantics actions resize and persist the shared controller', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final writes = <double>[];
    final controller = _controller(writes: writes);
    addTearDown(controller.dispose);
    await _pumpPane(tester, controller: controller);

    final handle = find.byKey(const ValueKey('shared-resize-handle'));
    var node = tester.getSemantics(handle);
    var data = node.getSemanticsData();
    expect(data.label, 'Resize shared pane');
    expect(data.value, '240 pixels wide');
    expect(data.increasedValue, '256 pixels wide');
    expect(data.decreasedValue, '224 pixels wide');

    tester.platformDispatcher.onSemanticsActionEvent!(
      SemanticsActionEvent(
        type: SemanticsAction.increase,
        viewId: tester.view.viewId,
        nodeId: node.id,
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 256);
    expect(writes, [256]);

    node = tester.getSemantics(handle);
    data = node.getSemanticsData();
    expect(data.value, '256 pixels wide');
    tester.platformDispatcher.onSemanticsActionEvent!(
      SemanticsActionEvent(
        type: SemanticsAction.decrease,
        viewId: tester.view.viewId,
        nodeId: node.id,
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 240);
    expect(writes, [256, 240]);
    semantics.dispose();
  });

  testWidgets('keyboard repeats persist once when the key ends', (
    tester,
  ) async {
    final writes = <double>[];
    final controller = _controller(writes: writes);
    addTearDown(controller.dispose);
    await _pumpPane(tester, controller: controller);
    await _requestResizeFocus(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 272);
    expect(writes, isEmpty);

    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(writes, [272]);
  });

  testWidgets('focus loss and disposal flush pending keyboard widths', (
    tester,
  ) async {
    final writes = <double>[];
    final controller = _controller(writes: writes);
    addTearDown(controller.dispose);
    final otherFocus = FocusNode(debugLabel: 'other control');
    addTearDown(otherFocus.dispose);
    await _pumpPane(
      tester,
      controller: controller,
      sibling: Focus(
        focusNode: otherFocus,
        child: const SizedBox(key: ValueKey('other-focus')),
      ),
    );
    await _requestResizeFocus(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(writes, isEmpty);
    otherFocus.requestFocus();
    await tester.pump();
    expect(writes, [256]);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);

    await _requestResizeFocus(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(writes, [256]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(writes, [256, 272]);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
  });

  testWidgets('pointer resize highlight clears when the drag ends', (
    tester,
  ) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    await _pumpPane(tester, controller: controller, dividerWidth: 1);

    final handle = find.byKey(const ValueKey('shared-resize-handle'));
    final focus = tester
        .widget<Focus>(find.byKey(const ValueKey('shared-resize-focus')))
        .focusNode!;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();

    var divider = find.descendant(
      of: handle,
      matching: find.byType(ColoredBox),
    );
    expect(focus.hasFocus, isTrue);
    expect(tester.getSize(divider).width, 3);
    expect(
      tester.widget<ColoredBox>(divider).color,
      Theme.of(tester.element(divider)).colorScheme.primary,
    );

    await gesture.up();
    await tester.pump();

    divider = find.descendant(of: handle, matching: find.byType(ColoredBox));
    expect(focus.hasFocus, isFalse);
    expect(tester.getSize(divider).width, 1);
    expect(
      tester.widget<ColoredBox>(divider).color,
      Theme.of(tester.element(divider)).shell.divider,
    );
  });

  testWidgets('live width changes rebuild neither the frame nor pane content', (
    tester,
  ) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    var frameBuilds = 0;
    var paneContentBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) {
            frameBuilds++;
            return Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                height: 200,
                child: ResizablePane(
                  key: const ValueKey('pane'),
                  controller: controller,
                  edge: ResizablePaneEdge.trailing,
                  resizeKey: 'shared',
                  semanticsLabel: 'Resize shared pane',
                  child: Builder(
                    builder: (context) {
                      paneContentBuilds++;
                      return const ColoredBox(color: Colors.blue);
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    expect((frameBuilds, paneContentBuilds), (1, 1));

    controller.resizeBy(16);
    await tester.pump();

    expect(tester.getSize(find.byKey(const ValueKey('pane'))).width, 256);
    expect((frameBuilds, paneContentBuilds), (1, 1));
  });
}

PanelWidthController _controller({
  double initialWidth = 240,
  List<double>? writes,
}) => PanelWidthController(
  initialWidth: initialWidth,
  minimumWidth: 200,
  maximumWidth: 480,
  writeWidth: writes == null ? null : (width) async => writes.add(width),
);

Future<void> _pumpPane(
  WidgetTester tester, {
  required PanelWidthController controller,
  ResizablePaneEdge edge = ResizablePaneEdge.trailing,
  TextDirection direction = TextDirection.ltr,
  double maximumWidth = double.infinity,
  double dividerWidth = 1,
  double gap = 0,
  Widget sibling = const SizedBox.shrink(),
  Widget child = const ColoredBox(color: Colors.blue),
  TargetPlatform? platform,
  VoidCallback? onResizeStart,
  VoidCallback? onResizeEnd,
}) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.light.copyWith(platform: platform),
    home: DDirection(
      textDirection: direction,
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: SizedBox(
          height: 200,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ResizablePane(
                key: const ValueKey('pane'),
                controller: controller,
                edge: edge,
                resizeKey: 'shared',
                semanticsLabel: 'Resize shared pane',
                maximumWidth: maximumWidth,
                dividerWidth: dividerWidth,
                gap: gap,
                onResizeStart: onResizeStart,
                onResizeEnd: onResizeEnd,
                child: child,
              ),
              sibling,
            ],
          ),
        ),
      ),
    ),
  ),
);

Future<void> _requestResizeFocus(WidgetTester tester) async {
  tester
      .widget<Focus>(find.byKey(const ValueKey('shared-resize-focus')))
      .focusNode!
      .requestFocus();
  await tester.pump();
}
