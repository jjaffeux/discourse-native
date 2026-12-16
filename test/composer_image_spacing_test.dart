import 'dart:async';
import 'dart:ui' as ui;

import 'package:discourse_native/src/models/composer_upload.dart';
import 'package:discourse_native/src/shell/composer/components/gallery.dart';
import 'package:discourse_native/src/shell/composer/components/image.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/projected_component_input.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kDoubleTapMinTime;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _intro =
    "Yeah so far we haven't done much in the way of discovery apart from adding "
    'a link to the global sidebar section as you say:';
const _middle =
    'Though it is an interesting idea I think to have something like the '
    'Categories sidebar block, which would let a user configure which boards '
    'they see over here easily:';
const _last =
    'Maybe even an "Add/remove to/from my sidebar..." entry in the board menu?';
const _image = '![pasted-image|340x500](upload://image.png)';
const _target = ReplyComposerTarget(
  privateMessageTopic: false,
  siteUrl: 'https://example.test',
  topicId: 7,
  slug: 'image-spacing',
  topicTitle: 'Image spacing',
);

void main() {
  testWidgets(
    'double tap keeps the highlight and handle on a short first line',
    (tester) async {
      final composer = ComposerController(_target);
      addTearDown(composer.dispose);
      await _pumpEditor(tester, composer);
      final field = find.byType(EditableText);
      await tester.enterText(field, 'test\n\nwhat do you want to do today');
      await tester.pumpAndSettle();

      final render = tester.state<EditableTextState>(field).renderEditable;
      final tap = render.localToGlobal(
        render.getLocalRectForCaret(const TextPosition(offset: 2)).center,
      );
      await tester.tapAt(tap);
      await tester.pump(kDoubleTapMinTime);
      await tester.tapAt(tap);
      await tester.pumpAndSettle();

      final selection = composer.text.selection;
      expect(selection.textInside(composer.text.text), 'test');
      final end = render.getLocalRectForCaret(selection.extent).center.dx;
      expect(
        render.getBoxesForSelection(selection).last.right,
        closeTo(end, 2),
      );
      expect(
        render.getEndpointsForSelection(selection).last.point.dx,
        closeTo(end, 2),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'text selection excludes paragraph spacing at each scale',
    (tester) async {
      const source = '**word**\n\n**word**';
      final composer = ComposerController(_target);
      addTearDown(composer.dispose);
      for (final scale in [1.0, 1.5]) {
        composer.text.value = const TextEditingValue(
          text: source,
          selection: TextSelection(baseOffset: 2, extentOffset: 6),
        );
        await _pumpEditor(tester, composer, textScale: scale);
        final render = tester
            .state<EditableTextState>(find.byType(EditableText))
            .renderEditable;
        final first = render
            .getBoxesForSelection(
              const TextSelection(baseOffset: 2, extentOffset: 6),
            )
            .single
            .toRect();
        final last = render
            .getBoxesForSelection(
              const TextSelection(baseOffset: 12, extentOffset: 16),
            )
            .single
            .toRect();
        expect(first.height, closeTo(last.height, .01));
        expect(last.top - first.top, greaterThan(render.preferredLineHeight));
        expect(composer.raw, source);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  const spacingCases = [
    ('\n', 1, false, 1.0),
    ('\n', 1, true, 1.5),
    ('\n', 2, false, 1.5),
    ('\n', 2, true, 1.0),
    ('\r\n', 1, false, 1.5),
    ('\r\n', 1, true, 1.0),
    ('\r\n', 2, false, 1.0),
    ('\r\n', 2, true, 1.5),
  ];
  testWidgets('image and gallery gaps match paragraphs across line endings', (
    tester,
  ) async {
    final composer = ComposerController(_target);
    addTearDown(composer.dispose);
    for (final (newline, breaks, gallery, scale) in spacingCases) {
      final separator = newline * breaks;
      final caseName = (newline.codeUnits, breaks, gallery, scale);
      const image = '![image|80x40](upload://image.png)';
      final media = gallery ? '[grid]$newline$image$newline[/grid]' : image;
      final source =
          'First$newline${newline}Second$separator$media'
          '$separator$media${separator}Last';
      composer.text.value = TextEditingValue(
        text: source,
        selection: const TextSelection.collapsed(offset: 0),
      );
      await _pumpEditor(tester, composer, textScale: scale);
      final render = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      expect(render.selectionHeightStyle, ui.BoxHeightStyle.tight);
      final previews = find.byType(
        gallery ? ComposerImageGalleryPreview : ComposerImagePreview,
      );
      var previewIndex = 0;
      final rects = composer.blocks.index.blocks.map((block) {
        final component = gallery
            ? composer.text.galleryAtOffset(block.start)
            : composer.text.imageAtOffset(block.start);
        if (component != null) {
          final box = tester.renderObject<RenderBox>(
            previews.at(previewIndex++),
          );
          return Rect.fromPoints(
            box.localToGlobal(Offset.zero),
            box.localToGlobal(box.size.bottomRight(Offset.zero)),
          );
        }
        return render
            .getBoxesForSelection(
              TextSelection(
                baseOffset: block.start,
                extentOffset: block.start + 1,
              ),
            )
            .single
            .toRect()
            .shift(render.localToGlobal(Offset.zero));
      }).toList();
      expect(rects, hasLength(5));
      final paragraphGap = rects[1].top - rects[0].bottom;
      for (var i = 2; i < rects.length; i++) {
        expect(
          rects[i].top - rects[i - 1].bottom,
          closeTo(paragraphGap, 1),
          reason: 'gap before block $i ($caseName)',
        );
      }
      expect(composer.raw, source);
      expect(render.plainText.length, source.length);
      if (separator == '$newline$newline') {
        final withEmptyLines = source.replaceFirst(
          '$separator$media',
          '$separator$newline$newline$media',
        );
        composer.text.value = TextEditingValue(
          text: withEmptyLines,
          selection: const TextSelection.collapsed(offset: 0),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(previews.first).dy - rects[2].top,
          closeTo(render.preferredLineHeight * 2, 1),
        );
        expect(composer.raw, withEmptyLines);
        expect(render.plainText.length, withEmptyLines.length);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('terminal image and gallery have no extra caret line', (
    tester,
  ) async {
    final composer = ComposerController(_target);
    addTearDown(composer.dispose);
    for (final gallery in [false, true]) {
      final source = gallery ? '[grid]\n$_image\n[/grid]' : _image;
      composer.text.value = TextEditingValue(
        text: source,
        selection: TextSelection.collapsed(offset: source.length),
      );
      await _pumpEditor(tester, composer);
      final render = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final height = render.size.height;
      expect(render.plainText, isNot(contains('\n')));
      expect(render.plainText.length, source.length);

      composer.text.selectPillForKeyboard(
        gallery
            ? ComposerGalleryInput(composer.text.galleryBlocks.single)
            : ComposerImageInput(composer.text.imageBlocks.single),
      );
      await tester.pumpAndSettle();
      expect(render.size.height, height);
      expect(composer.raw, source);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'pasting images between paragraphs saves the visible line breaks',
    (tester) async {
      final uploads = <Completer<ComposerUploadResult>>[];
      final composer = ComposerController(
        _target,
        imageUploader: (file, {required onProgress, required abortTrigger}) {
          final completion = Completer<ComposerUploadResult>();
          uploads.add(completion);
          return completion.future;
        },
      );
      addTearDown(composer.dispose);
      await _pumpEditor(tester, composer);
      await tester.enterText(find.byType(EditableText), _intro);

      for (final paragraph in [_middle, _last]) {
        final count = uploads.length;
        await _pasteImage(tester);
        expect(uploads, hasLength(count + 1));
        uploads.last.complete(_result);
        await tester.pumpAndSettle();
        await _type(tester, composer, paragraph);
        if (count == 0) {
          final image = composer.text.imageBlocks.single;
          expect(composer.text.text[image.end], '\n');
          final render = tester
              .state<EditableTextState>(find.byType(EditableText))
              .renderEditable;
          final textRect = render
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: image.end + 1,
                  extentOffset: image.end + 2,
                ),
              )
              .single
              .toRect();
          expect(
            render.localToGlobal(textRect.topLeft).dy,
            greaterThanOrEqualTo(
              tester.getRect(find.byType(ComposerImagePreview)).bottom,
            ),
          );
        }
      }
      await _type(tester, composer, '\n\n');
      await _pasteImage(tester);
      uploads.last.complete(_result);
      await tester.pumpAndSettle();

      expect(
        composer.raw,
        '$_intro\n$_image\n$_middle\n$_image\n$_last\n\n$_image',
      );
      expect(composer.text.imageBlocks, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('continued typing stays after an unfinished upload batch', (
    tester,
  ) async {
    final uploads = <Completer<ComposerUploadResult>>[];
    final composer = ComposerController(
      _target,
      imageUploader: (file, {required onProgress, required abortTrigger}) {
        final completion = Completer<ComposerUploadResult>();
        uploads.add(completion);
        return completion.future;
      },
    );
    addTearDown(composer.dispose);
    composer.text.value = const TextEditingValue(
      text: 'Before\nAfter',
      selection: TextSelection.collapsed(offset: 6),
    );
    await _pumpEditor(tester, composer);
    composer.addImages([_file, _file], 6);
    uploads.first.complete(_result);
    await tester.pump();
    await _type(tester, composer, 'Caption');
    uploads.last.complete(_result);
    await tester.pumpAndSettle();

    expect(composer.raw, 'Before\n$_image\n$_image\nCaptionAfter');
    expect(composer.text.selection.extentOffset, composer.raw.indexOf('After'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final gallery in [false, true]) {
    final block = gallery
        ? '[grid]\n$_image\n$_image\n$_image\n[/grid]'
        : _image;
    testWidgets(
      'typing after ${gallery ? 'gallery' : 'image'} placement preserves spacing',
      (tester) async {
        late Completer<ComposerUploadResult> completion;
        final composer = ComposerController(
          _target,
          imageUploader: (file, {required onProgress, required abortTrigger}) =>
              completion.future,
        );
        addTearDown(composer.dispose);
        for (final (label, source, offset, expected) in [
          ('end of draft', 'Before', 6, 'Before\n$block\nTyped'),
          ('empty draft', '', 0, '$block\nTyped'),
          (
            'before existing text',
            'BeforeAfter',
            6,
            'Before\n$block\nTypedAfter',
          ),
          (
            'before existing newline',
            'Before\nAfter',
            6,
            'Before\n$block\nTypedAfter',
          ),
          (
            'before blank line',
            'Before\n\nAfter',
            6,
            gallery
                ? 'Before\n$block\n\nTypedAfter'
                : 'Before\n$block\nTyped\nAfter',
          ),
        ]) {
          completion = Completer<ComposerUploadResult>();
          composer.text.value = TextEditingValue(
            text: source,
            selection: TextSelection.collapsed(offset: offset),
          );
          composer.history.reset();
          await _pumpEditor(tester, composer);
          composer.addImages([
            _file,
            if (gallery) ...[_file, _file],
          ], offset);
          completion.complete(_result);
          await tester.pumpAndSettle();
          await _type(tester, composer, 'Typed');

          expect(composer.raw, expected, reason: label);
          expect(composer.text.galleryBlocks, hasLength(gallery ? 1 : 0));
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }
}

Future<void> _pumpEditor(
  WidgetTester tester,
  ComposerController composer, {
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: ComposerEditor(
            composer: composer,
            hintText: 'Write a reply',
            textStyle: const TextStyle(fontSize: 16, height: 1.5),
            hintStyle: null,
            readClipboardFiles: () async => [_file],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.showKeyboard(find.byType(EditableText));
}

Future<void> _pasteImage(WidgetTester tester) async {
  final modifier = defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

Future<void> _type(
  WidgetTester tester,
  ComposerController composer,
  String insertion,
) async {
  final old = composer.text.value;
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: old.text.replaceRange(
        old.selection.start,
        old.selection.end,
        insertion,
      ),
      selection: TextSelection.collapsed(
        offset: old.selection.start + insertion.length,
      ),
    ),
  );
  await tester.pump();
}

final _file = ComposerUploadFile(
  name: 'pasted-image.png',
  length: () async => 3,
  openRead: () => Stream.value([1, 2, 3]),
);

const _result = ComposerUploadResult(
  id: 1,
  originalFilename: 'pasted-image.png',
  shortUrl: 'upload://image.png',
  url: 'https://example.test/image.png',
  thumbnailWidth: 340,
  thumbnailHeight: 500,
);
