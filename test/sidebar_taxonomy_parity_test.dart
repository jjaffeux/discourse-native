import 'dart:async';
import 'dart:convert';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/sidebar_tag.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/user_preferences.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/sidebar_taxonomy_editor.dart';
import 'package:discourse_native/src/shell/tags_page.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/native_ui_evidence.dart';

const _site = 'https://meta.discourse.org';
const _topics = [
  Topic(
    id: 101,
    title: 'Building accessible navigation',
    slug: 'accessible-navigation',
    categoryId: 3,
    postsCount: 8,
    replyCount: 7,
    views: 248,
    excerpt: 'Making forum navigation work for everyone.',
    tags: [TopicTag(id: 11, name: 'howto')],
  ),
  Topic(
    id: 102,
    title: 'A guide to category hierarchies',
    slug: 'category-hierarchies',
    categoryId: 3,
    postsCount: 4,
    replyCount: 3,
    views: 126,
    excerpt: 'Organize a growing community with categories and tags.',
    tags: [TopicTag(id: 11, name: 'howto')],
  ),
];
const _categories = [
  TopicCategory(
    id: 1,
    name: 'Product',
    slug: 'product',
    color: '7755AA',
    position: 0,
  ),
  TopicCategory(
    id: 2,
    name: 'Design',
    slug: 'design',
    color: '4488CC',
    parentCategoryId: 1,
    position: 0,
  ),
  TopicCategory(
    id: 3,
    name: 'Development',
    slug: 'development',
    color: 'CC6633',
    parentCategoryId: 1,
    position: 1,
  ),
  TopicCategory(
    id: 5,
    name: 'Feature requests',
    slug: 'feature-requests',
    color: 'CCAA33',
    parentCategoryId: 3,
    position: 0,
  ),
  TopicCategory(
    id: 4,
    name: 'Support',
    slug: 'support',
    color: '33AA88',
    position: 1,
  ),
];
const _release = SidebarTag(
  id: 10,
  name: 'release',
  slug: 'release',
  count: 12,
);
const _tags = [
  _release,
  SidebarTag(id: 11, name: 'howto', slug: 'howto', count: 148),
  SidebarTag(id: 12, name: 'accessibility', slug: 'accessibility', count: 46),
  SidebarTag(id: 13, name: 'design-system', slug: 'design-system', count: 31),
];
const _user = DiscourseUser(
  id: 7,
  username: 'reader',
  displaySidebarTags: true,
  sidebarCategoryIds: [1, 2, 4],
  sidebarTags: [_release],
);
const _config = SiteConfig(
  fixedCategoryPositions: true,
  defaultNavigationMenuCategoryIds: [4],
  defaultNavigationMenuTagNames: ['accessibility'],
);

Future<({ShellController shell, FakeDiscourseApi api, FakeInstanceStore store})>
_fixture(
  WidgetTester tester, {
  bool phone = false,
  Completer<void>? writeGate,
  WriteException? writeFailure,
  List<TopicCategory> categories = _categories,
}) async {
  SharedPreferences.setMockInitialValues({});
  final api =
      FakeDiscourseApi(
          user: _user,
          categoryList: categories,
          tagList: _tags,
          userPreferencesWriteGate: writeGate,
          writeFailure: writeFailure,
          siteConfigs: const {_site: _config},
          feeds: const {
            '/latest.json': _topics,
            '/tag/howto/11.json': _topics,
            '/c/product/development/3.json': _topics,
            '/tags/c/product/development/3/howto.json': _topics,
          },
        )
        ..userPreferences = const UserPreferences(
          username: 'reader',
          canEdit: true,
          sidebarCategoryIds: [1, 2, 4],
          sidebarTags: [_release],
        );
  final store = FakeInstanceStore([
    instance(
      'meta.discourse.org',
      title: 'Discourse Meta',
    ).copyWith(user: _user, config: _config),
  ]);
  final shell = ShellController(
    instanceStore: store,
    api: api,
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    ownsApi: false,
  );
  addTearDown(shell.dispose);
  await shell.load();
  await shell.loadCategories(_site);
  tester.view.physicalSize = phone
      ? const Size(390, 844)
      : const Size(1100, 820);
  tester.view.devicePixelRatio = 1;
  if (phone) {
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
  }
  addTearDown(tester.view.reset);
  await prepareNativeUiEvidence(tester);
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        theme: phone
            ? AppTheme.light.copyWith(platform: TargetPlatform.iOS)
            : AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) =>
            nativeUiEvidenceBuilder(context, DToaster(child: child!)),
        home: Scaffold(
          body: phone
              ? const InstanceSidebar(mobile: true)
              : const Row(
                  children: [
                    SizedBox(width: 280, child: InstanceSidebar()),
                    Expanded(child: MainContent(layout: ShellLayout.expanded)),
                  ],
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (shell: shell, api: api, store: store);
}

Finder _choice(int id, {bool tag = false}) =>
    find.byKey(ValueKey('sidebar-choice-${tag ? 'tag' : 'category'}-$id'));
Finder _edit(bool categories) => find
    .descendant(
      of: find.byType(InstanceSidebar),
      matching: find.widgetWithText(DSidebarMenuButton, 'Edit'),
    )
    .at(categories ? 0 : 1);

void main() {
  setUpAll(() async {
    final fonts =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in fonts.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(entry['family'] as String);
      for (final face
          in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(face['asset'] as String));
      }
      await loader.load();
    }
  });

  testWidgets('phone sidebar uses the leaf category’s own color', (
    tester,
  ) async {
    await _fixture(tester, phone: true);

    final swatch = find.byKey(const ValueKey('sidebar-prefix-category-2'));
    expect(tester.getSize(swatch), const Size.square(12));
    final decoration =
        tester.widget<Container>(swatch).decoration as BoxDecoration;
    expect(decoration.color, const Color(0xFF4488CC));
    expect(decoration.gradient, isNull);
    expect(decoration.borderRadius, BorderRadius.circular(2.4));
    await captureNativeUi(tester, 'phone-sidebar-leaf-swatch');
  });

  testWidgets(
    'category editor filters, resets, saves server preferences and keeps saved siblings',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final (:shell, :api, :store) = await _fixture(tester);
      shell.changeSidebarScope(categoryId: 3, tag: 'howto');
      await tester.pumpAndSettle();
      final categories = shell.categorySidebarSectionFor(_site)!.destinations;
      expect(categories.map((d) => d.label), [
        'Product',
        'Design',
        'Development',
        'Feature requests',
        'Support',
        'Edit',
        'All categories',
      ]);
      expect(categories.take(5).map((d) => d.indent), [0, 1, 1, 2, 0]);
      expect(categories[2].onSecondaryTap, isNotNull);
      expect(
        find.bySemanticsLabel('Save Development to sidebar'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Save howto to sidebar'), findsOneWidget);
      await captureNativeUi(tester, 'desktop-hierarchy-transient');
      semantics.dispose();
      await tester.tap(_edit(true));
      await tester.pumpAndSettle();
      expect(find.byType(SidebarTaxonomyEditor), findsOneWidget);
      expect(tester.widget<DCheckbox>(_choice(2)).value, isTrue);
      expect(
        tester.getTopLeft(_choice(2)).dx,
        greaterThan(tester.getTopLeft(_choice(1)).dx),
      );
      await captureNativeUi(tester, 'desktop-category-editor');
      await tester.tap(find.text('Selected'));
      await tester.pumpAndSettle();
      expect(_choice(3), findsNothing);
      await tester.tap(find.text('Unselected'));
      await tester.pumpAndSettle();
      expect(_choice(1), findsNothing);
      expect(_choice(3), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.enterText(find.byType(TextField), 'Design');
      await tester.pumpAndSettle();
      expect(_choice(2), findsOneWidget);
      expect(_choice(1), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('Reset to default'));
      await tester.pumpAndSettle();
      expect(tester.widget<DCheckbox>(_choice(4)).value, isTrue);
      expect(tester.widget<DCheckbox>(_choice(1)).value, isFalse);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.userPreferenceUpdates.single.values, {
        'sidebar_category_ids': [4],
      });
      expect(shell.currentUserFor(_site)!.sidebarCategoryIds, [4]);
      expect((await store.load()).single.user!.sidebarCategoryIds, [4]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tag editor saves names and directory sorts cards by topic count with real navigation',
    (tester) async {
      final (:shell, :api, :store) = await _fixture(tester);
      await tester.tap(_edit(false));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset to default'));
      await tester.pumpAndSettle();
      expect(tester.widget<DCheckbox>(_choice(12, tag: true)).value, isTrue);
      expect(tester.widget<DCheckbox>(_choice(10, tag: true)).value, isFalse);
      await captureNativeUi(tester, 'desktop-tag-editor');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.userPreferenceUpdates.single.values, {
        'sidebar_tag_names': ['accessibility'],
      });
      expect((await store.load()).single.user!.sidebarTags.map((t) => t.name), [
        'accessibility',
      ]);
      shell.selectDestination(
        shell.tagSidebarSectionFor(_site)!.destinations.last,
      );
      await tester.pumpAndSettle();
      expect(find.byType(TagsPage), findsOneWidget);
      final cards = tester
          .widgetList<TagDirectoryRow>(find.byType(TagDirectoryRow))
          .toList();
      expect(cards.map((r) => r.tag.name), [
        'howto',
        'accessibility',
        'design-system',
        'release',
      ]);
      expect(find.text('148 topics'), findsOneWidget);
      await captureNativeUi(tester, 'desktop-tags-directory');
      await tester.tap(find.byKey(const ValueKey('tag-directory-tag-11')));
      await tester.pumpAndSettle();
      expect(api.feedPaths.last, '/tag/howto/11.json');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel discards edits and a retired account cannot save', (
    tester,
  ) async {
    final (:shell, :api, :store) = await _fixture(tester);
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    await tester.tap(_choice(3));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(api.userPreferenceUpdates, isEmpty);
    expect((await store.load()).single.user!.sidebarCategoryIds, [1, 2, 4]);
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    shell.lifecycle.invalidate(_site);
    await tester.tap(find.text('Save'));
    // Retiring the lease drops its category feed, so the sidebar pulses its
    // loading skeleton until a next session loads categories; nothing settles.
    await tester.pump();
    expect(
      find.byKey(const ValueKey('sidebar-loading-skeleton')),
      findsOneWidget,
    );
    expect(api.userPreferenceUpdates, isEmpty);
    expect((await store.load()).single.user!.sidebarCategoryIds, [1, 2, 4]);
  });

  testWidgets(
    'transient plus actions save category IDs and tag names without losing existing choices',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final (:shell, :api, :store) = await _fixture(tester);
      shell.changeSidebarScope(categoryId: 3, tag: 'howto');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is DSidebarMenuAction &&
              widget.semanticLabel == 'Save Development to sidebar',
        ),
      );
      await tester.pumpAndSettle();
      expect(shell.currentUserFor(_site)!.sidebarCategoryIds, [1, 2, 4, 3]);
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is DSidebarMenuAction &&
              widget.semanticLabel == 'Save howto to sidebar',
        ),
      );
      await tester.pumpAndSettle();
      expect(api.userPreferenceUpdates.map((update) => update.values), [
        {
          'sidebar_category_ids': [1, 2, 4, 3],
        },
        {
          'sidebar_tag_names': ['release', 'howto'],
        },
      ]);
      expect(
        (await store.load()).single.user!.sidebarTags.map((tag) => tag.name),
        ['release', 'howto'],
      );
      semantics.dispose();
    },
  );

  testWidgets(
    'failed saves keep the editor open and cancelling restores the confirmed draft',
    (tester) async {
      final (:shell, :api, :store) = await _fixture(
        tester,
        writeFailure: const WriteException(
          WriteFailure.validation,
          errors: ['Sidebar choices could not be saved.'],
        ),
      );
      await tester.tap(_edit(true));
      await tester.pumpAndSettle();
      await tester.tap(_choice(3));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Sidebar choices could not be saved.'), findsOneWidget);
      expect(find.byType(SidebarTaxonomyEditor), findsOneWidget);
      expect((await store.load()).single.user!.sidebarCategoryIds, [1, 2, 4]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        shell.preferences
            .stateFor(_site)!
            .dirty(PreferenceSection.sidebarCategories),
        isFalse,
      );
      expect(api.userPreferenceUpdates, hasLength(1));
    },
  );

  testWidgets(
    'a failed transient save reports the server error and keeps the plus action',
    (tester) async {
      final (:shell, :api, :store) = await _fixture(
        tester,
        writeFailure: const WriteException(
          WriteFailure.validation,
          errors: ['Sidebar choices could not be saved.'],
        ),
      );
      shell.changeSidebarScope(categoryId: 3);
      await tester.pumpAndSettle();
      final action = find.byWidgetPredicate(
        (widget) =>
            widget is DSidebarMenuAction &&
            widget.semanticLabel == 'Save Development to sidebar',
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Sidebar choices could not be saved.'), findsOneWidget);
      expect(action, findsOneWidget);
      expect((await store.load()).single.user!.sidebarCategoryIds, [1, 2, 4]);
      expect(api.userPreferenceUpdates, hasLength(1));
    },
  );

  testWidgets(
    'phone taxonomy actions stay pinned while a long list scrolls and the keyboard opens',
    (tester) async {
      final (:shell, :api, :store) = await _fixture(
        tester,
        phone: true,
        categories: [
          ..._categories,
          for (var index = 0; index < 40; index++)
            TopicCategory(
              id: 100 + index,
              name: 'Additional category $index',
              slug: 'additional-$index',
              color: '4488CC',
              position: 2 + index,
            ),
        ],
      );
      await tester.ensureVisible(_edit(true));
      await tester.tap(_edit(true));
      await tester.pumpAndSettle();
      final actions = find.byKey(const ValueKey('sidebar-taxonomy-actions'));
      final footerBefore = tester.getRect(actions);
      final firstBefore = tester.getTopLeft(_choice(1));
      final searchBefore = tester.getTopLeft(find.byType(TextField));
      await captureNativeUi(tester, 'phone-category-footer-partial');
      expect(find.text('Reset to default').hitTestable(), findsOneWidget);
      expect(find.text('Save').hitTestable(), findsOneWidget);
      expect(footerBefore.bottom, lessThanOrEqualTo(844 - 34));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(_choice(1)),
          scrollDelta: const Offset(0, 180),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(actions), footerBefore);
      expect(tester.getTopLeft(_choice(1)).dy, lessThan(firstBefore.dy));
      expect(
        tester.getTopLeft(find.byType(TextField)).dy,
        lessThan(searchBefore.dy),
      );
      await captureNativeUi(tester, 'phone-category-footer-scrolled');
      await tester.ensureVisible(find.byType(TextField));
      await tester.tap(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = const FakeViewPadding(top: 47);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final footerWithKeyboard = tester.getRect(actions);
      expect(footerWithKeyboard.bottom, lessThanOrEqualTo(544));
      expect(find.text('Reset to default').hitTestable(), findsOneWidget);
      expect(find.text('Save').hitTestable(), findsOneWidget);
      await tester.drag(_choice(1), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(tester.getRect(actions), footerWithKeyboard);
      await captureNativeUi(tester, 'phone-category-footer-keyboard');
      expect(api.userPreferenceUpdates, isEmpty);
      expect((await store.load()).single.user!.sidebarCategoryIds, [1, 2, 4]);
      expect(shell.currentUserFor(_site), isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone editor lays out as the mockup draws its sheet', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _fixture(tester, phone: true);
    await tester.ensureVisible(_edit(true));
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    expect(find.text('Edit your categories'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Edit your categories')).dx, 16);
    expect(find.byType(DModalHeaderAction), findsNothing);
    expect(find.byTooltip('Back'), findsNothing);

    final search = find.byKey(const ValueKey('sidebar-taxonomy-search'));
    final capsule = find.descendant(
      of: search,
      matching: find.byType(DInputGroup),
    );
    // The mockup's phone SheetSearch: a 40 tall filled capsule on the sheet's
    // inset, led by a magnifier.
    expect(tester.getRect(capsule).height, closeTo(40, 0.5));
    expect(tester.getRect(capsule).left, 21);
    expect(tester.getRect(capsule).width, 348);
    final magnifier = find.descendant(
      of: capsule,
      matching: find.byWidgetPredicate(
        (widget) => widget is DIcon && widget.icon == DIcons.magnifyingGlass,
      ),
    );
    expect(magnifier, findsOneWidget);
    expect(
      tester.getCenter(magnifier).dx,
      lessThan(tester.getRect(capsule).left + 24),
    );

    Finder filter(String name) =>
        find.byKey(ValueKey('sidebar-taxonomy-filter-$name'));
    final chips = [
      for (final label in ['All', 'Selected', 'Unselected'])
        find.widgetWithText(DButton, label),
    ];
    for (final chip in chips) {
      expect(tester.getRect(chip).height, 36);
    }
    expect(tester.getRect(chips[1]).left - tester.getRect(chips[0]).right, 8);
    expect(tester.getSemantics(filter('all')), isSemantics(isSelected: true));
    expect(
      tester.getSemantics(filter('selected')),
      isSemantics(isSelected: false),
    );
    await tester.tap(chips[1]);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(filter('selected')),
      isSemantics(isSelected: true),
    );
    expect(tester.getSemantics(filter('all')), isSemantics(isSelected: false));
    await tester.tap(chips[0]);
    await tester.pumpAndSettle();

    final row = tester.getRect(_choice(1));
    expect(row.height, closeTo(41, 1));
    expect(tester.widget<DCheckbox>(_choice(1)).value, isTrue);
    await tester.tapAt(Offset(row.right - 20, row.center.dy));
    await tester.pumpAndSettle();
    expect(tester.widget<DCheckbox>(_choice(1)).value, isFalse);

    final reset = tester.getRect(
      find.widgetWithText(DButton, 'Reset to default'),
    );
    final save = tester.getRect(find.widgetWithText(DButton, 'Save'));
    expect(
      tester
          .widgetList<DButton>(
            find.descendant(
              of: find.byKey(const ValueKey('sidebar-taxonomy-actions')),
              matching: find.byType(DButton),
            ),
          )
          .map((button) => (button.label as Text).data),
      ['Reset to default', 'Save'],
    );
    expect(save.right, 369);
    expect(save.height, 43.5);
    expect(reset.height, 43.5);
    semantics.dispose();
  });

  testWidgets(
    'phone search types from anywhere in its field and keeps focus through the list',
    (tester) async {
      await _fixture(tester, phone: true);
      await tester.ensureVisible(_edit(true));
      await tester.tap(_edit(true));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('sidebar-taxonomy-search'));
      final field = find.descendant(
        of: search,
        matching: find.byType(EditableText),
      );
      bool focused() => tester.widget<EditableText>(field).focusNode.hasFocus;
      tester.widget<EditableText>(field).focusNode.unfocus();
      await tester.pumpAndSettle();
      expect(focused(), isFalse);

      final capsule = tester.getRect(
        find.descendant(of: search, matching: find.byType(DInputGroup)),
      );
      await tester.tapAt(capsule.centerLeft + const Offset(14, 0));
      await tester.pumpAndSettle();
      expect(focused(), isTrue, reason: 'The magnifier types in the field');

      expect(tester.widget<DCheckbox>(_choice(1)).value, isTrue);
      await tester.tap(_choice(1));
      await tester.pumpAndSettle();
      expect(tester.widget<DCheckbox>(_choice(1)).value, isFalse);
      expect(focused(), isTrue, reason: 'A row leaves the keyboard up');

      await tester.tap(find.widgetWithText(DButton, 'Selected'));
      await tester.pumpAndSettle();
      expect(focused(), isTrue, reason: 'A filter leaves the keyboard up');

      await tester.tap(find.widgetWithText(DButton, 'Reset to default'));
      await tester.pumpAndSettle();
      expect(focused(), isTrue, reason: 'Reset leaves the keyboard up');
      expect(find.byType(SidebarTaxonomyEditor), findsOneWidget);
    },
  );

  testWidgets('desktop search is the sheet\'s hairline line', (tester) async {
    await _fixture(tester);
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('sidebar-taxonomy-search'));
    expect(
      find.descendant(of: search, matching: find.byType(DInputGroup)),
      findsNothing,
    );
    expect(
      find.descendant(of: search, matching: find.byType(DIcon)),
      findsNothing,
    );
    final line = tester.widget<DecoratedBox>(
      find.descendant(of: search, matching: find.byType(DecoratedBox)).first,
    );
    final border = (line.decoration as BoxDecoration).border! as Border;
    expect(border.bottom.width, 1);
    expect(border.top, BorderSide.none);
  });

  testWidgets('empty results name what was searched for', (tester) async {
    await _fixture(tester);
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No categories match.'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(_edit(false));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No tags match.'), findsOneWidget);
  });

  testWidgets('tag rows lead with a tag glyph and category rows do not', (
    tester,
  ) async {
    await _fixture(tester);
    Finder glyph(Finder row) => find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) => widget is DIcon && widget.icon == DIcons.tag,
      ),
    );
    await tester.tap(_edit(false));
    await tester.pumpAndSettle();
    expect(glyph(_choice(10, tag: true)), findsOneWidget);
    expect(glyph(_choice(11, tag: true)), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    expect(glyph(_choice(1)), findsNothing);
  });

  testWidgets(
    'desktop editor closes with an X, not a back arrow, and keeps its actions at the end',
    (tester) async {
      await _fixture(tester);
      await tester.tap(_edit(true));
      await tester.pumpAndSettle();
      expect(find.text('Edit your categories'), findsOneWidget);
      final actions = find.byType(DModalHeaderAction);
      expect(actions, findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
      final reset = tester.getRect(
        find.widgetWithText(DButton, 'Reset to default'),
      );
      final save = tester.getRect(find.widgetWithText(DButton, 'Save'));
      expect(reset.right, lessThan(save.left));
      expect(
        tester.getRect(find.byType(DDialogContent)).right - save.right,
        lessThan(30),
      );
      await tester.tap(actions);
      await tester.pumpAndSettle();
      expect(find.byType(SidebarTaxonomyEditor), findsNothing);
    },
  );

  testWidgets('phone category editor renders a Native adaptive sheet', (
    tester,
  ) async {
    final (:shell, :api, :store) = await _fixture(tester, phone: true);
    await tester.ensureVisible(_edit(true));
    await tester.tap(_edit(true));
    await tester.pumpAndSettle();
    await captureNativeUi(tester, 'phone-category-editor');
    expect(tester.takeException(), isNull);
    expect(shell.currentUserFor(_site), isNotNull);
    expect(api.userPreferenceUpdates, isEmpty);
    expect(await store.load(), hasLength(1));
  });
}
