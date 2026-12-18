import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/presentation.dart';
import 'package:discourse_native/src/shell/composer/tag_removal_notice.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_category_path.dart';
import 'package:discourse_native/src/shell/topic_scope_picker.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/keyboard_test_harness.dart';
import 'support/native_ui_evidence.dart';

void main() {
  final extraCategories = [
    for (var id = 100; id < 111; id++)
      TopicCategory(
        id: id,
        name: 'Category $id',
        color: '0088CC',
        permission: 1,
      ),
  ];
  Future<ShellController> pumpComposer(
    WidgetTester tester, {
    required TargetPlatform platform,
    bool fullScreen = false,
    List<TopicCategory> categories = const [
      TopicCategory(id: 5, name: 'Support', color: '0088CC', permission: 1),
    ],
    Map<String, List<TopicCategory>> categorySearches = const {
      '': [
        TopicCategory(id: 5, name: 'Support', color: '0088CC', permission: 1),
      ],
    },
  }) async {
    await prepareNativeUiEvidence(tester);
    final shell = ShellController(
      instanceStore: FakeInstanceStore([
        instance(
          'meta.discourse.org',
        ).copyWith(user: const DiscourseUser(id: 1, username: 'reader')),
      ]),
      api: FakeDiscourseApi(
        feeds: const {'/latest.json': <Topic>[]},
        creatableFeedPaths: const {'/latest.json'},
        categoryList: categories,
        categorySearches: categorySearches,
        composerCapabilities: const TopicComposerCapabilities(
          canTagTopics: true,
        ),
        topicTagSearches: const {
          '': TopicTagSearch(
            tags: [
              TopicTag(id: 7, name: 'design'),
              TopicTag(id: 8, name: 'mobile'),
            ],
          ),
          'mobile': TopicTagSearch(tags: [TopicTag(id: 8, name: 'mobile')]),
        },
      ),
      authenticator: FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'api-key',
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
    );
    addTearDown(shell.dispose);
    // Real async: the composer opens off several awaited reads, which the
    // test's fake clock would never let finish.
    await tester.runAsync(() async {
      await shell.load();
      await pumpEventQueue();
      await shell.openNewTopic();
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: nativeUiEvidenceBuilder,
        theme: AppTheme.dark.copyWith(platform: platform),
        home: ShellScope(
          controller: shell,
          child: fullScreen
              ? const ComposerPresentationHost(
                  child: Scaffold(body: ComposerDock(child: SizedBox.expand())),
                )
              : Scaffold(
                  body: ComposerPanel(
                    composer: shell.visibleComposer!,
                    height: 500,
                  ),
                ),
        ),
      ),
    );
    // Never pumpAndSettle here: the composer's caret keeps blinking.
    await tester.pump();
    return shell;
  }

  Future<void> open(WidgetTester tester, Key actionKey) async {
    await tester.ensureVisible(find.byKey(actionKey));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(actionKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  EditableText focusedSearch(WidgetTester tester, String key) {
    final search = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(EditableText),
      ),
    );
    expect(search.focusNode.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    return search;
  }

  void expectPickerSearch(WidgetTester tester, Finder field) {
    final input = tester.widget<DComboboxInput<Object>>(field);
    expect(input.size, DControlSize.filter);
    expect(input.variant, DInputGroupVariant.quiet);
    expect((input.addons.single.child as DIcon).icon, DIcons.magnifyingGlass);
  }

  testWidgets(
    'category filtering floats a dismissible notice over the editor',
    (tester) async {
      final shell = await pumpComposer(tester, platform: TargetPlatform.macOS);
      final composer = shell.visibleComposer!;
      composer.setTags(const [
        TopicTag(id: 7, name: 'design'),
        TopicTag(id: 8, name: 'mobile'),
      ]);
      await tester.pump();
      final editorBounds = tester.getRect(find.byType(ComposerEditor));
      final submitBounds = tester.getRect(
        find.widgetWithText(DButton, 'Create topic'),
      );

      await shell.changeComposerCategory(composer, 5);
      await tester.pump();

      expect(composer.tags, const [TopicTag(id: 8, name: 'mobile')]);
      expect(find.text('Some tags were removed'), findsOneWidget);
      expect(find.text('They aren’t available in Support.'), findsOneWidget);
      expect(composer.notice, isNull);
      expect(tester.getRect(find.byType(ComposerEditor)), editorBounds);
      expect(
        tester.getRect(find.widgetWithText(DButton, 'Create topic')),
        submitBounds,
      );
      final notice = find.byType(ComposerTagRemovalNotice);
      final noticeBounds = tester.getRect(notice);
      // Find the shared body through the notice; the editor's nearest Stack
      // belongs to its padded draft preview.
      final body = find
          .ancestor(of: notice, matching: find.byType(Stack))
          .first;
      expect(
        find.descendant(of: body, matching: find.byType(ComposerEditor)),
        findsOneWidget,
      );
      expect(
        noticeBounds.center.dx,
        closeTo(tester.getRect(body).center.dx, 1),
      );
      expect(noticeBounds.bottom, lessThanOrEqualTo(editorBounds.bottom));
      expect(noticeBounds.top, greaterThan(editorBounds.top));

      await tester.tap(
        find.descendant(of: notice, matching: find.byType(DButton)),
      );
      await tester.pump();

      expect(notice, findsNothing);
      expect(composer.tagRemovalNotice, isNull);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('keeping every tag does not show a removal notice', (
    tester,
  ) async {
    final shell = await pumpComposer(tester, platform: TargetPlatform.macOS);
    final composer = shell.visibleComposer!;
    composer.setTags(const [TopicTag(id: 8, name: 'mobile')]);

    await shell.changeComposerCategory(composer, 5);
    await tester.pump();

    expect(composer.tags, const [TopicTag(id: 8, name: 'mobile')]);
    expect(find.byType(ComposerTagRemovalNotice), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('shows real taxonomy controls beside the creation action', (
    tester,
  ) async {
    final shell = await pumpComposer(tester, platform: TargetPlatform.macOS);

    expect(find.text('Category'), findsOneWidget);
    expect(find.text('Tags'), findsOneWidget);
    final title = find.byKey(const ValueKey('composer-topic-title'));
    final editor = find.byType(ComposerEditor);
    final category = tester.getRect(
      find.byKey(const ValueKey('composer-category-action')),
    );
    final tags = tester.getRect(find.byKey(const ValueKey('composer-add-tag')));
    expect(category.top, greaterThan(tester.getRect(title).bottom));
    expect(tester.widget<DInput>(title).borderless, isTrue);
    expect(
      category.center.dy,
      tester.getCenter(find.byKey(const ValueKey('composer-submit'))).dy,
    );
    expect(tags.top, greaterThanOrEqualTo(tester.getRect(editor).bottom));
    expect(tags.center.dy, category.center.dy);
    expect(tags.left, greaterThan(category.right));

    shell.visibleComposer!
      ..setCategory(5)
      ..setTags(const [TopicTag(name: 'design'), TopicTag(name: 'mobile')]);
    await tester.pump();

    expect(shell.visibleComposer!.categoryId, 5);
    expect(find.text('Support'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('composer-tags')),
        matching: find.text('2 tags'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('composer-add-tag')), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('long taxonomy values scroll into reachable controls at 320px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const category = TopicCategory(
      id: 5,
      name: 'Discourse Native App Development and Support',
      color: '0088CC',
      permission: 1,
    );
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.iOS,
      categories: const [category],
    );
    shell.visibleComposer!
      ..setCategory(category.id)
      ..setTags(const [
        TopicTag(name: 'user-interface-improvements'),
        TopicTag(name: 'mobile-accessibility'),
      ]);
    await tester.pump();

    final categoryBounds = tester.getRect(
      find.byKey(const ValueKey('composer-category-action')),
    );
    final tagsBounds = tester.getRect(
      find.byKey(const ValueKey('composer-add-tag')),
    );
    expect(tagsBounds.top, categoryBounds.top);
    expect(categoryBounds.right, lessThanOrEqualTo(304));
    expect(tagsBounds.width, lessThanOrEqualTo(288));
    final controlHeight = DControlStyle.height(
      DControlSize.large,
      context: tester.element(
        find.byKey(const ValueKey('composer-category-action')),
      ),
    );
    expect(categoryBounds.height, controlHeight);
    expect(tagsBounds.height, controlHeight);
    for (final action in [
      find.byKey(const ValueKey('composer-close')),
      find.byTooltip('Create topic'),
    ]) {
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.getRect(action).right, lessThanOrEqualTo(320));
    }
    expect(tester.takeException(), isNull);

    await tester.pump();
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('composer-add-tag'))),
    );
    await tester.pumpAndSettle();
    await open(tester, const ValueKey('composer-add-tag'));
    expect(find.byType(DComboboxContent), findsOneWidget);
    expect(find.byType(DDrawerContent), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the composer uses the shared category dropdown on desktop', (
    tester,
  ) async {
    final shell = await pumpComposer(tester, platform: TargetPlatform.macOS);

    await open(tester, const ValueKey('composer-category-action'));

    expect(
      find.byKey(const ValueKey('category-selector-popover')),
      findsOneWidget,
    );
    expectPickerSearch(
      tester,
      find.byKey(const ValueKey('category-selector-query')),
    );
    await captureNativeUi(tester, 'desktop-composer-category-search');
    expect(find.byType(DComboboxContent), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(DDrawerContent), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey(('category-selector-option', 5))),
    );
    await tester.pump();
    expect(shell.visibleComposer!.categoryId, 5);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('composer local category choices keep authoring permissions', (
    tester,
  ) async {
    await pumpComposer(
      tester,
      platform: TargetPlatform.macOS,
      categories: const [
        TopicCategory(id: 5, name: 'Support', color: '0088CC', permission: 1),
        TopicCategory(id: 6, name: 'Read only', color: '0088CC', permission: 2),
        TopicCategory(id: 7, name: 'Unknown permission', color: '0088CC'),
      ],
      categorySearches: const {},
    );
    await open(tester, const ValueKey('composer-category-action'));
    expect(
      find.byKey(const ValueKey(('category-selector-option', 5))),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey(('category-selector-option', 6))),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey(('category-selector-option', 7))),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('uses the configured icon in the category value and picker', (
    tester,
  ) async {
    const category = TopicCategory(
      id: 5,
      name: 'General',
      color: '3498DB',
      permission: 1,
      styleType: 'icon',
      icon: 'folder-open',
    );
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.macOS,
      categories: const [category],
      categorySearches: const {
        '': [category],
      },
    );
    shell.visibleComposer!.setCategory(category.id);
    await tester.pump();

    Finder configuredIcon(Finder ancestor) => find.descendant(
      of: ancestor,
      matching: find.byWidgetPredicate(
        (widget) => widget is DIcon && widget.icon == DIcons.folderOpen,
      ),
    );

    expect(
      configuredIcon(find.byKey(const ValueKey('composer-category'))),
      findsOneWidget,
    );

    await open(tester, const ValueKey('composer-category-action'));

    expect(
      configuredIcon(find.byKey(const ValueKey(('category-selector-icon', 5)))),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a selected subcategory has separate parent and child controls', (
    tester,
  ) async {
    const parent = TopicCategory(
      id: 5,
      name: 'Support',
      color: '0088CC',
      permission: 1,
    );
    const child = TopicCategory(
      id: 6,
      name: 'Bugs',
      color: 'FF6600',
      parentCategoryId: 5,
      permission: 1,
    );
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.macOS,
      categories: const [parent, child],
      categorySearches: const {
        '': [parent, child],
      },
    );
    final categoryPath = topicCategoryPathLabel(child, parent: parent);

    shell.visibleComposer!.setCategory(child.id);
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('composer-category')),
        matching: find.text(parent.name),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('composer-subcategory')),
        matching: find.text(child.name),
      ),
      findsOneWidget,
    );

    await open(tester, const ValueKey('composer-category-action'));

    expect(
      find.descendant(
        of: find.byKey(const ValueKey(('category-selector-option', 6))),
        matching: find.text(categoryPath),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('selecting and clearing a subcategory rechecks category rules', (
    tester,
  ) async {
    const parent = TopicCategory(
      id: 5,
      name: 'Support',
      color: '0088CC',
      permission: 1,
    );
    const child = TopicCategory(
      id: 6,
      name: 'Bugs',
      color: 'FF6600',
      parentCategoryId: 5,
      permission: 1,
      minimumRequiredTags: 2,
    );
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.macOS,
      categories: const [parent, child],
      categorySearches: const {
        '': [parent, child],
      },
    );
    await open(tester, const ValueKey('composer-category-action'));
    await tester.tap(
      find.byKey(const ValueKey(('category-selector-option', 5))),
    );
    await tester.pump();
    final composer = shell.visibleComposer!;
    composer.setTags(const [
      TopicTag(id: 7, name: 'design'),
      TopicTag(id: 8, name: 'mobile'),
    ]);
    await open(tester, const ValueKey('composer-subcategory-action'));
    expect(find.text('No subcategory'), findsOneWidget);
    expect(find.text('All subcategories'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey(('composer-subcategory-option', 6))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(composer.categoryId, child.id);
    expect(composer.tags, const [TopicTag(id: 8, name: 'mobile')]);
    expect(
      composer.taxonomyValidationMessage,
      'Choose at least 2 tags for this category.',
    );
    expect(find.byType(ComposerTagRemovalNotice), findsOneWidget);

    await open(tester, const ValueKey('composer-subcategory-action'));
    await tester.tap(
      find.byKey(const ValueKey(('composer-subcategory-option', 0))),
    );
    await tester.pump();
    expect(composer.categoryId, parent.id);
    expect(composer.taxonomyValidationMessage, isNull);
    expect(find.text('Subcategories'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('subcategory choices follow the parent and create permissions', (
    tester,
  ) async {
    const parent = TopicCategory(
      id: 5,
      name: 'Support',
      color: '0088CC',
      permission: 1,
    );
    const child = TopicCategory(
      id: 6,
      name: 'Bugs',
      color: 'FF6600',
      parentCategoryId: 5,
      permission: 1,
    );
    const restricted = TopicCategory(
      id: 7,
      name: 'Announcements',
      color: 'FF6600',
      parentCategoryId: 5,
      permission: 2,
    );
    const other = TopicCategory(
      id: 8,
      name: 'Development',
      color: '0088CC',
      permission: 1,
    );
    const otherChild = TopicCategory(
      id: 9,
      name: 'Plugins',
      color: '0088CC',
      parentCategoryId: 8,
      permission: 1,
    );
    const categories = [parent, child, restricted, other, otherChild];
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.macOS,
      categories: categories,
      categorySearches: const {
        '': categories,
        'Bugs': [child],
      },
    );
    final composer = shell.visibleComposer!;
    composer.setCategory(parent.id);
    await tester.pump();
    await open(tester, const ValueKey('composer-subcategory-action'));
    expect(
      find.byKey(const ValueKey(('composer-subcategory-option', 6))),
      findsOneWidget,
    );
    for (final id in [5, 7, 8, 9]) {
      expect(
        find.byKey(ValueKey(('composer-subcategory-option', id))),
        findsNothing,
      );
    }
    await tester.enterText(
      find.byKey(const ValueKey('composer-subcategory-query')),
      'Bugs',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(composer.categoryId, child.id);

    await open(tester, const ValueKey('composer-category-action'));
    await tester.tap(
      find.byKey(const ValueKey(('category-selector-option', 8))),
    );
    await tester.pump();
    expect(composer.categoryId, other.id);
    expect(find.text('Subcategories'), findsOneWidget);
    await open(tester, const ValueKey('composer-subcategory-action'));
    expect(
      find.byKey(const ValueKey(('composer-subcategory-option', 9))),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey(('composer-subcategory-option', 6))),
      findsNothing,
    );
    composer.setCategory(parent.id);
    await tester.pump();
    expect(find.byType(DComboboxContent), findsNothing);
    await open(tester, const ValueKey('composer-subcategory-action'));
    expect(
      find.byKey(const ValueKey(('composer-subcategory-option', 6))),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a subcategory cannot be cleared into a restricted parent', (
    tester,
  ) async {
    const parent = TopicCategory(
      id: 5,
      name: 'Support',
      color: '0088CC',
      permission: 2,
    );
    const child = TopicCategory(
      id: 6,
      name: 'Bugs',
      color: 'FF6600',
      parentCategoryId: 5,
      permission: 1,
    );
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.macOS,
      categories: const [parent, child],
      categorySearches: const {
        '': [parent, child],
      },
    );
    shell.visibleComposer!.setCategory(child.id);
    await tester.pump();
    await open(tester, const ValueKey('composer-subcategory-action'));
    expect(find.text('No subcategory'), findsNothing);
    expect(
      find.byKey(const ValueKey(('composer-subcategory-option', 0))),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey(('composer-subcategory-option', 6))),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'one category chip opens children for a parent and siblings for a leaf',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const parent = TopicCategory(
        id: 5,
        name: 'Discourse Native App',
        color: '0088CC',
        permission: 1,
      );
      const child = TopicCategory(
        id: 6,
        name: 'Interface improvements',
        color: 'FF6600',
        parentCategoryId: 5,
        permission: 1,
      );
      final shell = await pumpComposer(
        tester,
        platform: TargetPlatform.iOS,
        categories: const [parent, child],
        categorySearches: const {
          '': [parent, child],
        },
      );
      shell.visibleComposer!.setCategory(parent.id);
      await tester.pump();
      final control = find.byKey(const ValueKey('composer-category-action'));
      final trigger = find.byKey(const ValueKey('composer-category'));
      expect(
        tester.widget<DButton>(trigger).variant,
        DButtonVariant.quietSelected,
      );
      expect(
        find.descendant(of: control, matching: find.text(parent.name)),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('composer-subcategory-action')),
        findsNothing,
      );
      await open(tester, const ValueKey('composer-category-action'));
      final popup = tester.getRect(find.byType(DComboboxContent));
      expect(popup.left, greaterThanOrEqualTo(0));
      expect(popup.right, lessThanOrEqualTo(320));
      final row = find.byKey(const ValueKey(('category-selector-option', 6)));
      expect(row.hitTestable(), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.categoryId, child.id);
      expect(
        find.descendant(of: control, matching: find.text(child.name)),
        findsOneWidget,
      );
      expect(find.byType(DSheetContent), findsNothing);
      await open(tester, const ValueKey('composer-category-action'));
      expect(row.hitTestable(), findsOneWidget);
      final noChild = find.text('No subcategory');
      expect(noChild.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(row).dy,
        lessThan(tester.getTopLeft(noChild).dy),
      );
      await tester.tap(
        find.byKey(const ValueKey('category-selector-parent-back')),
      );
      await tester.pumpAndSettle();
      final browse = find.byKey(
        const ValueKey(('category-selector-option', 5)),
      );
      await tester.tap(browse);
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.categoryId, child.id);
      expect(row.hitTestable(), findsOneWidget);
      await tester.tap(noChild);
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.categoryId, parent.id);
      expect(find.byType(DSheetContent), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'the composer scope sheet clears a selected subcategory or No subcategory in place',
    (tester) async {
      const parent = TopicCategory(
        id: 5,
        name: 'Product',
        color: '0088CC',
        permission: 1,
      );
      const sibling = TopicCategory(
        id: 6,
        name: 'Design',
        color: '0088CC',
        parentCategoryId: 5,
        permission: 1,
      );
      const child = TopicCategory(
        id: 7,
        name: 'Mobile',
        color: '0088CC',
        parentCategoryId: 5,
        permission: 1,
      );
      final shell = await pumpComposer(
        tester,
        platform: TargetPlatform.iOS,
        categories: const [parent, sibling, child],
        categorySearches: const {},
      );
      final composer = shell.visibleComposer!;
      composer.setCategory(child.id);
      await tester.pump();
      const trigger = ValueKey('composer-category-action');
      await open(tester, trigger);
      final sheet = find.byType(DSheetContent);
      final element = tester.element(sheet);
      final selected = find.byKey(
        ValueKey(('category-selector-option', child.id)),
      );
      final noChild = find.text('No subcategory');
      final other = find.byKey(
        ValueKey(('category-selector-option', sibling.id)),
      );
      expect(
        tester.getTopLeft(selected).dy,
        lessThan(tester.getTopLeft(noChild).dy),
      );
      expect(
        tester.getTopLeft(selected).dy,
        lessThan(tester.getTopLeft(other).dy),
      );
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(composer.categoryId, isNull);
      expect(tester.element(sheet), same(element));

      await tester.tap(noChild);
      await tester.pumpAndSettle();
      expect(composer.categoryId, parent.id);
      expect(sheet, findsNothing);
      await open(tester, trigger);
      final parentSheet = tester.element(sheet);
      expect(
        tester.getTopLeft(noChild).dy,
        lessThan(tester.getTopLeft(other).dy),
      );
      await tester.tap(noChild);
      await tester.pumpAndSettle();
      expect(composer.categoryId, isNull);
      expect(tester.element(sheet), same(parentSheet));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('the composer uses the shared tag dropdown on desktop', (
    tester,
  ) async {
    final shell = await pumpComposer(tester, platform: TargetPlatform.macOS);

    await open(tester, const ValueKey('composer-add-tag'));

    expect(find.byKey(const ValueKey('tag-selector-popover')), findsOneWidget);
    expectPickerSearch(
      tester,
      find.byKey(const ValueKey('tag-selector-query')),
    );
    await captureNativeUi(tester, 'desktop-composer-tag-search');
    expect(find.byType(DComboboxContent), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(DDrawerContent), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey(('tag-selector-option', 'design'))),
    );
    await tester.pump();
    expect(shell.visibleComposer!.tags, const [
      TopicTag(id: 7, name: 'design'),
    ]);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'tag removals apply immediately and survive reopening the picker',
    (tester) async {
      final shell = await pumpComposer(tester, platform: TargetPlatform.macOS);
      const support = TopicTag(id: 9, name: 'support');
      shell.visibleComposer!.setTags(const [
        TopicTag(id: 7, name: 'design'),
        TopicTag(id: 8, name: 'mobile'),
        support,
      ]);
      await tester.pump();

      for (final name in ['design', 'mobile']) {
        await open(tester, const ValueKey('composer-add-tag'));
        final option = find.byKey(ValueKey(('tag-selector-option', name)));
        expect(option.hitTestable(), findsOneWidget);
        await tester.tap(option);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(DComboboxContent), findsNothing);
        expect(
          shell.visibleComposer!.tags.map((tag) => tag.name),
          isNot(contains(name)),
        );
      }

      await open(tester, const ValueKey('composer-add-tag'));
      await tester.tapAt(
        tester.getBottomRight(find.byType(ComposerEditor)) -
            const Offset(16, 16),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(DComboboxContent), findsNothing);
      expect(shell.visibleComposer!.tags, const [support]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('composer-tags')),
          matching: find.text('support'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'phone topic tags and category share a sheet and enforce category rules',
    (tester) async {
      final shell = await pumpComposer(tester, platform: TargetPlatform.iOS);
      final composer = shell.visibleComposer!;
      final category = find.byKey(const ValueKey('composer-category-action'));
      final tags = find.byKey(const ValueKey('composer-add-tag'));
      expect(tester.getRect(category).right, tester.getRect(tags).left);
      await open(tester, const ValueKey('composer-add-tag'));
      final sheet = find.byType(DSheetContent);
      final element = tester.element(sheet);
      for (final name in ['design', 'mobile']) {
        await tester.tap(find.byKey(ValueKey(('tag-selector-option', name))));
        await tester.pumpAndSettle();
      }
      expect(find.byType(DComboboxChip<TopicTag>), findsNothing);
      expect(
        find.byKey(const ValueKey(('tag-selector-option', 'design'))),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('scope-mode')), findsNothing);
      expect(find.byType(DToggleGroup<String>), findsNothing);
      expect(
        find.descendant(of: tags, matching: find.text('2 tags')),
        findsOneWidget,
      );
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();
      expect(tester.element(sheet), same(element));
      focusedSearch(tester, 'category-selector-query');
      await tester.tap(find.text('Tags'));
      await tester.pumpAndSettle();
      expect(tester.element(sheet), same(element));
      focusedSearch(tester, 'tag-selector-query');
      expect(find.byType(DComboboxChip<TopicTag>), findsNothing);
      expect(
        find.byKey(const ValueKey(('tag-selector-option', 'design'))),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('scope-mode')), findsNothing);
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('category-selector-option', 5))),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(composer.categoryId, 5);
      expect(composer.tags, const [TopicTag(id: 8, name: 'mobile')]);
      expect(find.byType(ComposerTagRemovalNotice), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    },
  );

  testWidgets(
    'composer category and tag switch follows the keyboard down and back up',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);
      final shell = await pumpComposer(tester, platform: TargetPlatform.iOS);
      shell.visibleComposer!.focus.requestFocus();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      const channel = MethodChannel('org.discourse.native/keyboard');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'keyboardTransition'
            ? keyboardFramePayload(elapsedMilliseconds: 400)
            : true,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpAndSettle();
      final trigger = find.byKey(const ValueKey('composer-add-tag'));
      await tester.ensureVisible(trigger);
      await tester.pumpAndSettle();
      await tester.tap(trigger);
      final toggle = find.byType(DToggleGroup<TopicScope>);
      final grip = find.byKey(const ValueKey('sheet-drag-handle'));
      double? initialGap;
      for (var ms = 0; ms <= 448; ms += 16) {
        if (ms == 64) {
          await sendKeyboardFrame(tester, inset: 0, milliseconds: 250);
        }
        final progress = ((ms - 64) / 250).clamp(0.0, 1.0);
        final inset = 300 * (1 - Curves.easeInOut.transform(progress));
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump(const Duration(milliseconds: 16));
        if (toggle.evaluate().isEmpty) continue;
        // Account for both the sheet's entrance and the keyboard's retreat.
        final gap =
            tester.getCenter(toggle).dy -
            tester.getCenter(grip).dy +
            math.max(34, inset);
        initialGap ??= gap;
        expect(gap, closeTo(initialGap, .01), reason: 'at ${ms}ms');
      }
      expect(toggle.hitTestable(), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tag-selector-query')));
      await tester.pumpAndSettle();
      await sendKeyboardFrame(tester, milliseconds: 0);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(toggle).dy, lessThanOrEqualTo(844 - 300));
    },
  );

  const phonePlatforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  testWidgets(
    'switching composer categories and tags keeps search aligned and focused',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final shell = await pumpComposer(
        tester,
        platform: defaultTargetPlatform,
        fullScreen: true,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await open(tester, const ValueKey('composer-category-action'));
      await tester.pumpAndSettle();
      focusedSearch(tester, 'category-selector-query');
      final categoryField = tester.getRect(
        find.byKey(const ValueKey('category-selector-query')),
      );
      final toggle = find.byType(DToggleGroup<TopicScope>);
      final bounds = tester.getRect(toggle);
      expect(bounds.bottom, lessThanOrEqualTo(844 - 300));

      void expectTogglePosition() {
        // The selected label's weight can change its width with system fonts.
        final current = tester.getRect(toggle);
        expect(current.center, bounds.center);
        expect(current.height, bounds.height);
      }

      for (final (label, query, term) in [
        // Tapping the active segment should keep focus, too.
        ('Categories', 'category-selector-query', 'Supp'),
        ('Tags', 'tag-selector-query', 'mobile'),
        ('Categories', 'category-selector-query', 'Support'),
      ]) {
        tester.testTextInput.log.clear();
        await tester.tap(
          find.descendant(of: toggle, matching: find.text(label)),
        );
        await tester.pump();
        expectTogglePosition();
        await tester.pumpAndSettle();
        expect(
          tester.testTextInput.log.map((call) => call.method),
          isNot(contains('TextInput.hide')),
        );
        expectTogglePosition();
        final search = focusedSearch(tester, query);
        final field = find.byKey(ValueKey(query));
        expect(tester.getRect(field), categoryField);
        expectPickerSearch(tester, field);
        expect(search.controller.text, isEmpty);
        tester.testTextInput.enterText(term);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(search.controller.text, term);
        expect(shell.visibleComposer!.raw, isEmpty);
      }
    },
    variant: phonePlatforms,
  );

  for (final (action, query) in [
    ('composer-category-action', 'category-selector-query'),
    ('composer-add-tag', 'tag-selector-query'),
  ]) {
    testWidgets(
      '$action opens fully with search focused before the keyboard rises',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
        tester.view.padding = tester.view.viewPadding;
        addTearDown(tester.view.reset);
        final shell = await pumpComposer(
          tester,
          platform: defaultTargetPlatform,
          categories: extraCategories,
        );
        // A selected tag must not redirect a tap on Category to Tags.
        shell.visibleComposer!.setTags(const [TopicTag(id: 7, name: 'design')]);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);

        await open(tester, ValueKey(action));
        final sheet = find.byType(DSheetContent);
        expect(tester.getTopLeft(sheet).dy, closeTo(55, 1));
        final search = focusedSearch(tester, query);
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(sheet).dy, closeTo(55, 1));
        final toggle = find.byType(DToggleGroup<TopicScope>);
        expect(tester.getBottomLeft(toggle).dy, lessThanOrEqualTo(844 - 320));
        await captureNativeUi(tester, '$action-${defaultTargetPlatform.name}');
        tester.testTextInput.enterText('mobile');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(search.controller.text, 'mobile');
        expect(shell.visibleComposer!.raw, isEmpty);
      },
      variant: phonePlatforms,
    );
  }

  // The sheet scales the whole composer behind it. Measure the layout within
  // the composer so the animation cannot mask or simulate a keyboard resize.
  ({Rect footer, Rect viewport}) composerLayout(WidgetTester tester) {
    final panel = tester.renderObject<RenderBox>(find.byType(ComposerPanel));
    Rect bounds(String key) {
      final box = tester.renderObject<RenderBox>(find.byKey(ValueKey(key)));
      return box.localToGlobal(Offset.zero, ancestor: panel) & box.size;
    }

    return (
      footer: bounds('composer-footer'),
      viewport: bounds('composer-mobile-scroll'),
    );
  }

  for (final search in [false, true]) {
    testWidgets(
      search
          ? 'picker search hands its visible keyboard back to the body'
          : 'title keyboard waits until the category sheet is gone',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final shell = await pumpComposer(
          tester,
          platform: defaultTargetPlatform,
          fullScreen: true,
        );
        final composer = shell.visibleComposer!;
        final field = search ? composer.focus : composer.titleFocus;
        field.requestFocus();
        const keyboard = FakeViewPadding(bottom: 300);
        tester.view.viewInsets = keyboard;
        await tester.pumpAndSettle();
        expect(field.hasPrimaryFocus, isTrue);
        final layout = composerLayout(tester);
        void expectSteadyComposer() => expect(composerLayout(tester), layout);

        await open(
          tester,
          ValueKey(search ? 'composer-add-tag' : 'composer-category-action'),
        );
        expect(field.hasFocus, isFalse);
        if (search) {
          final searchField = focusedSearch(tester, 'tag-selector-query');
          tester.testTextInput.enterText('mobile');
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(searchField.controller.text, 'mobile');
          expect(composer.raw, isEmpty);
        } else {
          focusedSearch(tester, 'category-selector-query');
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
        }
        expectSteadyComposer();

        final sheet = find.byWidgetPredicate(
          (widget) =>
              widget is DSheetContent &&
              widget.variant == DSheetVariant.adaptiveMenu,
        );
        tester.testTextInput.log.clear();
        await tester.drag(
          find.byKey(const ValueKey('sheet-drag-handle')).last,
          const Offset(0, 400),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 32));
        expect(sheet, findsOneWidget);
        expect(field.hasFocus, search);
        expectSteadyComposer();
        final keyboardCalls = tester.testTextInput.log.map(
          (call) => call.method,
        );
        if (!search) expect(keyboardCalls, isNot(contains('TextInput.show')));
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(sheet, findsNothing);
        expect(field.hasPrimaryFocus, isTrue);
        if (search) expect(keyboardCalls, isNot(contains('TextInput.hide')));
        expectSteadyComposer();
        for (final inset in [
          if (search) ...[150.0, 0.0],
          150.0,
          300.0,
        ]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 16));
          expectSteadyComposer();
        }
        // After the keyboard has returned, an ordinary dismissal resizes the
        // composer immediately.
        field.unfocus();
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pump();
        expect(
          composerLayout(tester).viewport.height,
          greaterThan(layout.viewport.height),
        );
        await tester.pump(const Duration(seconds: 2));
      },
      variant: phonePlatforms,
    );
  }

  for (final action in ['composer-category-action', 'composer-add-tag']) {
    testWidgets(
      'the composer keeps its height when $action takes the keyboard',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final shell = await pumpComposer(
          tester,
          platform: defaultTargetPlatform,
          fullScreen: true,
        );
        shell.visibleComposer!.focus.requestFocus();
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        final trigger = find.byKey(ValueKey(action));
        await tester.ensureVisible(trigger);
        await tester.pumpAndSettle();
        final layout = composerLayout(tester);

        tester.testTextInput.log.clear();
        await tester.tap(trigger);
        // A phone starts hiding its keyboard on the frame after the editor
        // releases it, without waiting for the picker's route.
        var inset = 300.0;
        for (var frame = 0; frame < 24; frame++) {
          if (!tester.testTextInput.isVisible) {
            inset = math.max(0, inset - 25);
          }
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            composerLayout(tester),
            layout,
            reason: 'frame $frame, keyboard at $inset',
          );
        }
        expect(inset, 300);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(
          tester.testTextInput.log.map((call) => call.method),
          isNot(contains('TextInput.hide')),
        );
        await tester.pump(const Duration(seconds: 2));
      },
      variant: phonePlatforms,
    );
  }

  testWidgets('phone composer search distinguishes categories by parent path', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const categories = [
      TopicCategory(id: 5, name: 'Product', color: '0088CC', permission: 1),
      TopicCategory(id: 6, name: 'Community', color: '663399', permission: 2),
      TopicCategory(
        id: 7,
        name: 'Mobile',
        color: '0088CC',
        parentCategoryId: 5,
        permission: 1,
      ),
      TopicCategory(
        id: 8,
        name: 'Help',
        color: '0088CC',
        parentCategoryId: 7,
        permission: 1,
      ),
      TopicCategory(
        id: 9,
        name: 'Help',
        color: '663399',
        parentCategoryId: 6,
        permission: 1,
      ),
    ];
    final shell = await pumpComposer(
      tester,
      platform: defaultTargetPlatform,
      categories: [...categories, ...extraCategories],
      categorySearches: const {},
    );
    await open(tester, const ValueKey('composer-category-action'));
    expect(find.text('Community'), findsNothing);

    final search = find.byKey(const ValueKey('category-selector-query'));
    expectPickerSearch(tester, search);
    await tester.enterText(search, 'Help');
    await tester.pumpAndSettle();
    final productHelp = find.text(
      'Help  in Product › Mobile',
      findRichText: true,
    );
    final communityHelp = find.text('Help  in Community', findRichText: true);
    expect(productHelp.hitTestable(), findsOneWidget);
    expect(communityHelp.hitTestable(), findsOneWidget);
    expect(find.text('2 categories found'), findsNothing);
    await captureNativeUi(
      tester,
      'phone-composer-category-search-${defaultTargetPlatform.name}',
    );

    await tester.tap(productHelp);
    await tester.pumpAndSettle();
    expect(shell.visibleComposer!.categoryId, 8);
    expect(find.byType(DSheetContent), findsNothing);
    expect(productHelp, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
  }, variant: phonePlatforms);

  testWidgets(
    'a searched parent opens its children before changing the draft',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const categories = [
        TopicCategory(id: 5, name: 'Product', color: '0088CC', permission: 1),
        TopicCategory(
          id: 6,
          name: 'Mobile',
          color: '0088CC',
          parentCategoryId: 5,
          permission: 1,
        ),
        TopicCategory(
          id: 7,
          name: 'Android',
          color: '663399',
          parentCategoryId: 6,
          permission: 1,
        ),
      ];
      final shell = await pumpComposer(
        tester,
        platform: defaultTargetPlatform,
        fullScreen: true,
        categories: [...categories, ...extraCategories],
        categorySearches: const {},
      );
      final composer = shell.visibleComposer!;
      composer.setTags(const [TopicTag(id: 7, name: 'design')]);
      composer.focus.requestFocus();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      await open(tester, const ValueKey('composer-category-action'));
      final search = find.byKey(const ValueKey('category-selector-query'));
      await tester.enterText(search, 'prod');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Product'));
      await tester.pumpAndSettle();
      expect(
        focusedSearch(tester, 'category-selector-query').controller.text,
        isEmpty,
      );
      expect(composer.categoryId, isNull);
      expect(composer.tags.single.name, 'design');
      expect(find.text('No subcategory').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Mobile'));
      await tester.pumpAndSettle();
      expect(find.text('Android').hitTestable(), findsOneWidget);
      expect(composer.categoryId, isNull);
      await captureNativeUi(
        tester,
        'subcategories-${defaultTargetPlatform.name}',
      );
      await tester.tap(find.text('No subcategory'));
      await tester.pumpAndSettle();
      expect(composer.categoryId, 6);
      expect(find.byType(DComboboxContent), findsNothing);
      expect(composer.focus.hasPrimaryFocus, isTrue);
      await tester.pump(const Duration(seconds: 7));
    },
    variant: phonePlatforms,
  );

  testWidgets('phone category search keeps empty and private results aligned', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.padding = tester.view.viewPadding;
    addTearDown(tester.view.reset);
    const category = TopicCategory(
      id: 5,
      name: 'Discourse Native App',
      color: '663399',
      styleType: 'icon',
      icon: 'folder',
      readRestricted: true,
      permission: 1,
    );
    final shell = await pumpComposer(
      tester,
      platform: defaultTargetPlatform,
      categories: [category, ...extraCategories],
      categorySearches: const {},
    );
    await open(tester, const ValueKey('composer-category-action'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('category-selector-query'));
    final field = tester.getRect(search);
    final toggle = find.byType(DToggleGroup<TopicScope>);
    final footer = tester.getRect(toggle);

    await tester.enterText(search, 'natx');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await captureNativeUi(
      tester,
      'empty-categories-${defaultTargetPlatform.name}',
    );
    final empty = find.text('Nothing matches “natx”');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(empty, findsOneWidget);
    expect(find.text('0 categories found'), findsNothing);
    expect(find.text('No matching categories.'), findsNothing);
    expect(field.left, 15);
    expect(field.right, 415);
    expect(field.height, 48);
    expect(tester.getTopLeft(empty).dx, field.left);
    expect(tester.getTopLeft(empty).dy - field.bottom, closeTo(26.5, 1));
    expect(tester.getRect(search), field);
    expect(tester.getRect(toggle), footer);

    await tester.enterText(search, 'nat');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(empty, findsNothing);
    expect(find.text('1 category found'), findsNothing);
    final option = find.byKey(const ValueKey(('category-selector-option', 5)));
    final lock = find.descendant(
      of: option,
      matching: find.byWidgetPredicate(
        (widget) => widget is DIcon && widget.icon == DIcons.lock,
      ),
    );
    final name = tester.getRect(find.text(category.name));
    expect(tester.getTopLeft(lock).dx, greaterThan(name.right));
    expect(tester.getRect(option).top - field.bottom, closeTo(16, 1));
    expect(tester.getRect(search), field);
    expect(tester.getRect(toggle), footer);
    await captureNativeUi(
      tester,
      'private-category-${defaultTargetPlatform.name}',
    );
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(shell.visibleComposer!.categoryId, category.id);
    expect(find.byType(DSheetContent), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  }, variant: phonePlatforms);

  testWidgets('long empty searches leave the field and tabs usable at 320pt', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpComposer(tester, platform: TargetPlatform.iOS);
    await open(tester, const ValueKey('composer-category-action'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final search = find.byKey(const ValueKey('category-selector-query'));
    final term = 'unmatched ' * 60;
    await tester.enterText(search, term);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final empty = find.text('Nothing matches “${term.trim()}”');
    expect(empty, findsOneWidget);
    final tabs = find.byType(DToggleGroup<TopicScope>);
    expect(tester.getBottomLeft(tabs).dy, lessThan(568 - 270));
    expect(search.hitTestable(), findsOneWidget);
    expect(tabs.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(empty, findsNothing);
    expect(find.text('Support').hitTestable(), findsOneWidget);
  });

  testWidgets('the phone picker keeps category results above the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.padding = tester.view.viewPadding;
    addTearDown(tester.view.reset);
    final shell = await pumpComposer(
      tester,
      platform: TargetPlatform.iOS,
      categories: [
        const TopicCategory(
          id: 5,
          name: 'Support',
          color: '0088CC',
          permission: 1,
        ),
        ...extraCategories,
      ],
    );

    await open(tester, const ValueKey('composer-category-action'));

    final sheet = find.byType(DSheetContent);
    final grip = find.byKey(const ValueKey('sheet-drag-handle'));
    expect(find.byType(DSheetTitle), findsNothing);
    expect(find.text('Categories').hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.byTooltip('Close')),
      findsNothing,
    );
    await tester.drag(grip, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);

    await open(tester, const ValueKey('composer-category-action'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(sheet).dy, greaterThanOrEqualTo(54));
    final search = find.byKey(const ValueKey('category-selector-query'));
    await tester.enterText(search, 'support');
    await tester.pumpAndSettle();
    final option = find.byKey(const ValueKey(('category-selector-option', 5)));
    expect(tester.getBottomRight(option).dy, lessThan(844 - 320));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(shell.visibleComposer!.categoryId, 5);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('phone composer picker swipes continue through dismissal', (
    tester,
  ) async {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final action in ['composer-category-action', 'composer-add-tag']) {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pumpComposer(tester, platform: platform);
        await open(tester, ValueKey(action));
        await tester.pump(const Duration(milliseconds: 400));

        final sheet = find.byType(DSheetContent);
        final grip = find.descendant(
          of: sheet,
          matching: find.byKey(const ValueKey('sheet-drag-handle')),
        );
        // Release while part of the sheet is still on screen, so the exit
        // that must keep the release velocity is a visible one.
        final samples = math.min(
          24,
          (tester.getSize(sheet).height * .6 / 12).floor(),
        );
        final gesture = await tester.startGesture(tester.getCenter(grip));
        var elapsed = Duration.zero;
        for (var sample = 0; sample < samples; sample++) {
          elapsed += const Duration(milliseconds: 8);
          await gesture.moveBy(const Offset(0, 12), timeStamp: elapsed);
          await tester.pump(const Duration(milliseconds: 8));
        }
        var previousTop = tester.getTopLeft(sheet).dy;
        var previousSpeed = 1500.0;
        var moving = false;
        await gesture.up(timeStamp: elapsed);

        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (sheet.evaluate().isEmpty) break;
          final top = tester.getTopLeft(sheet).dy;
          expect(
            top,
            greaterThanOrEqualTo(previousTop - .01),
            reason:
                'The sheet must not move upward after release (frame $frame).',
          );
          // Controlled picker owners first propagate the close request.
          // Once the exit starts, it must retain the release velocity.
          if (top > previousTop + .01 || moving) {
            moving = true;
            final speed = (top - previousTop) / .016;
            expect(speed, greaterThanOrEqualTo(previousSpeed - 5));
            previousSpeed = speed;
          }
          previousTop = top;
        }
        expect(moving, isTrue);
        expect(previousTop + previousSpeed * .032, greaterThanOrEqualTo(844));
        expect(sheet, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('the tag selector uses the same dropdown on touch', (
    tester,
  ) async {
    await pumpComposer(tester, platform: TargetPlatform.iOS);

    await open(tester, const ValueKey('composer-add-tag'));

    expect(find.byType(DComboboxContent), findsOneWidget);
    expect(find.byType(DDrawerContent), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    await tester.drag(
      find.descendant(
        of: find.byType(DSheetContent),
        matching: find.byKey(const ValueKey('sheet-drag-handle')),
      ),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DSheetContent), findsNothing);
    await open(tester, const ValueKey('composer-add-tag'));
    expect(find.byType(DSheetContent), findsOneWidget);
  });
}
