import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/examples/field_examples.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  Widget child, {
  double width = 500,
  double scale = 1,
  bool rtl = false,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(
        textScaler: TextScaler.linear(scale),
        disableAnimations: true,
      ),
      child: Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('all Field examples wrap at 280px with 200% RTL text', (
    tester,
  ) async {
    for (final example in fieldExamples.examples) {
      await tester.pumpWidget(
        host(
          Builder(key: ValueKey(example.title), builder: example.builder),
          width: 280,
          scale: 2,
          rtl: true,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: example.title);
      expect(example.code, contains('void main()'), reason: example.title);
    }
  });
  testWidgets(
    'merged Input label focuses and retains the editable name and help',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(host(const FieldEditorsExample()));
        await tester.tap(find.text('Username'));
        await tester.enterText(find.byType(TextField).first, 'reader');
        await tester.pump();
        final control = find.byWidgetPredicate(
          (widget) => widget is DFieldControl && widget.label == 'Username',
        );
        final node = tester.getSemantics(control);
        expect(node.label, 'Username');
        final editor = node.getSemanticsData();
        expect(editor.value, 'reader');
        expect(node.hint, 'Choose a unique username for your account.');
        expect(editor.hasAction(SemanticsAction.setText), isTrue);
        expect(
          tester.widget<DInput>(find.byType(DInput).first).focusNode!.hasFocus,
          isTrue,
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('merged Textarea keeps one multiline Form and semantics owner', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host(const FieldEditorsExample()));
      await tester.tap(find.text('Feedback'));
      await tester.pump();

      final textarea = find.byType(DTextarea);
      expect(textarea, findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      final widget = tester.widget<DTextarea>(textarea);
      expect(widget.focusNode!.hasFocus, isTrue);
      expect(widget.labelText, 'Feedback');

      final editable = find.descendant(
        of: textarea,
        matching: find.byType(EditableText),
      );
      final node = tester.getSemantics(editable);
      expect(node.label, startsWith('Feedback'));
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.setText),
        isTrue,
      );
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('merged Checkbox row toggles once by label and Space', (
    tester,
  ) async {
    await tester.pumpWidget(host(const FieldCheckboxExample()));
    await tester.tap(find.text('Hard disks'));
    await tester.pump();
    expect(
      tester.widget<DCheckbox>(find.byType(DCheckbox).first).value,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(
      tester.widget<DCheckbox>(find.byType(DCheckbox).first).value,
      isFalse,
    );
  });

  testWidgets('merged Switch tile keeps one compact row activation owner', (
    tester,
  ) async {
    await tester.pumpWidget(host(const FieldNotificationsExample()));
    final control = find.byType(DSwitch);
    expect(control, findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(tester.widget<DSwitch>(control).value, isFalse);

    await tester.tap(find.text('Multi-factor authentication'));
    await tester.pump();

    expect(tester.widget<DSwitch>(control).value, isTrue);
  });

  testWidgets('merged Slider keeps each range thumb as its own owner', (
    tester,
  ) async {
    await tester.pumpWidget(host(const FieldSliderExample()));
    final slider = tester.widget<DMultiSlider>(find.byType(DMultiSlider));
    expect(slider.values, const [200, 800]);
    expect(slider.semanticLabels, const ['Minimum price', 'Maximum price']);
    expect(find.byType(RangeSlider), findsNothing);
  });

  testWidgets('merged Select keeps selection and metadata ownership', (
    tester,
  ) async {
    await tester.pumpWidget(host(const FieldEditorsExample()));
    final select = find.byType(DSelect<String>);
    expect(select, findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    var widget = tester.widget<DSelect<String>>(select);
    expect((widget.label as Text).data, 'Department');
    expect(
      (widget.description as Text).data,
      'Select your department or area of work.',
    );
    expect(widget.value, isNull);

    await tester.tap(select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marketing').last);
    await tester.pumpAndSettle();

    widget = tester.widget<DSelect<String>>(select);
    expect(widget.value, 'Marketing');

    await tester.tap(select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose').last);
    await tester.pumpAndSettle();

    expect(tester.widget<DSelect<String>>(select).value, isNull);
  });

  testWidgets(
    'merged Radio choice label focuses its item and arrows preserve group ownership',
    (tester) async {
      await tester.pumpWidget(host(const FieldChoiceExample()));
      await tester.ensureVisible(find.text('Virtual Machine'));
      await tester.tap(find.text('Virtual Machine'));
      await tester.pump();
      final item = tester.widget<DRadioGroupItem<String>>(
        find.byWidgetPredicate(
          (widget) =>
              widget is DRadioGroupItem<String> &&
              widget.value == 'Virtual Machine',
        ),
      );
      tester
          .widget<RawRadio<String>>(
            find.descendant(
              of: find.byWidgetPredicate((widget) => identical(widget, item)),
              matching: find.byType(RawRadio<String>),
            ),
          )
          .focusNode
          .requestFocus();
      await tester.pump();
      expect(
        tester
            .widget<DRadioGroup<String>>(find.byType(DRadioGroup<String>).last)
            .groupValue,
        'Virtual Machine',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(
        tester
            .widget<DRadioGroup<String>>(find.byType(DRadioGroup<String>).last)
            .groupValue,
        'Kubernetes',
      );
      await tester.tap(
        find.text('Unavailable environment'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(
        tester
            .widget<DRadioGroup<String>>(find.byType(DRadioGroup<String>).last)
            .groupValue,
        'Kubernetes',
      );
    },
  );

  testWidgets(
    'responsive example validates saves and resets its sole field owner',
    (tester) async {
      await tester.pumpWidget(host(const FieldResponsiveExample()));
      await tester.tap(find.text('Submit profile'));
      await tester.pump();
      expect(find.text('Provide your full name.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Evil Rabbit');
      await tester.tap(find.text('Submit profile'));
      await tester.pump();
      expect(find.text('Saved locally: Evil Rabbit'), findsOneWidget);
      await tester.pumpWidget(
        host(const FieldResponsiveExample(), width: 280, scale: 2),
      );
      expect(find.text('Evil Rabbit'), findsNWidgets(2));
      await tester.ensureVisible(find.text('Reset profile'));
      await tester.tap(find.text('Reset profile'));
      await tester.pump();
      expect(find.text('Saved locally: Evil Rabbit'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      expect(find.text('Provide your full name.'), findsNothing);
    },
  );
}
