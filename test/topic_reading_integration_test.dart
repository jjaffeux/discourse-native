import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/app.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/data/topic_recommendations_tab_store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/foundation/icons/d_native_icons.dart';
import 'package:discourse_native/src/models/bookmark.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/found_hashtag.dart';
import 'package:discourse_native/src/models/notification_totals.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/post_flag.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/user_card.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/discourse_ai/ai_related_topics.dart';
import 'package:discourse_native/src/plugins/discourse_ai/ai_summary.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/content_navigation_controls.dart';
import 'package:discourse_native/src/shell/instance_rail.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/site_emoji_image.dart';
import 'package:discourse_native/src/shell/topic_create_button.dart';
import 'package:discourse_native/src/shell/topic_list_indicators.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_title.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:discourse_native/src/theme/d_icon_glyph.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import 'support/fakes.dart';
import 'support/finders.dart';
import 'support/shell_test_harness.dart';
import 'support/topic_post_list.dart';
import 'support/topic_reading_policy_fixture.dart';

Rect _lastTitleLine(WidgetTester tester, String title) {
  final paragraphs = find
      .descendant(of: contentText(title), matching: find.byType(RichText))
      .evaluate()
      .map((e) => e.renderObject)
      .whereType<RenderParagraph>()
      .where((p) => title.endsWith(p.text.toPlainText().trim()))
      .toList();
  final paragraph = paragraphs.last;
  final text = paragraph.text.toPlainText();
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
      )
      .last;
  return MatrixUtils.transformRect(
    paragraph.getTransformTo(null),
    box.toRect(),
  );
}

/// [twoSites] with Meta signed in, for the tests that hold Meta's key.
final _signedInSites = [
  twoSites.first.copyWith(
    user: const DiscourseUser(id: 7, username: 'joffreyj'),
  ),
  twoSites.last,
];

void main() {
  _registerTopicReadingTests();
}

void _registerTopicReadingTests() {
  group('topic lists', () {
    final latest = [
      const Topic(
        id: 1,
        title: 'Welcome to the forum',
        slug: 'welcome',
        categoryId: 5,
      ),
      const Topic(
        id: 2,
        title: 'Something unread',
        slug: 'unread-one',
        unreadPosts: 3,
      ),
    ];

    testWidgets('the default destination loads latest on open', (tester) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': latest});

      await pumpShell(tester, desktop, api: api);

      expect(api.feedPaths, ['/latest.json']);
      expect(contentText('Welcome to the forum'), findsOneWidget);
      expect(topicListTitle('Something unread'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('an authorized public list offers the topic composer', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': latest},
        creatableFeedPaths: const {'/latest.json'},
        categoryList: const [
          TopicCategory(id: 5, name: 'Support', color: '0088CC', permission: 1),
        ],
        composerCapabilities: const TopicComposerCapabilities(
          canTagTopics: true,
        ),
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: _signedInSites,
        api: api,
        authenticator: authenticator,
      );

      expect(find.byKey(TopicCreateButton.buttonKey), findsOneWidget);
      await tester.tap(find.byKey(TopicCreateButton.buttonKey));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ComposerPanel),
          matching: find.text('New topic'),
        ),
        findsOneWidget,
      );
      expect(find.byType(ComposerPanel), findsOneWidget);
      expect(
        tester
            .widget<DButton>(find.byKey(const ValueKey('composer-submit')))
            .tooltip,
        'Create topic',
      );
      expect(
        find.byKey(const ValueKey('composer-category-action')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('composer-add-tag')), findsOneWidget);
      final categoryRequestCount = api.categoryRequests.length;
      final capabilityRequestCount = api.topicComposerCapabilityRequests.length;

      await tester.tap(find.byKey(const ValueKey('composer-cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);

      await tester.tap(find.byKey(TopicCreateButton.buttonKey));
      expect(
        ShellScope.read(tester.element(primaryMainContent)).visibleComposer,
        isNotNull,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsOneWidget);
      expect(api.categoryRequests, hasLength(categoryRequestCount));
      expect(
        api.topicComposerCapabilityRequests,
        hasLength(capabilityRequestCount),
      );

      final fields = find.descendant(
        of: find.byType(ComposerPanel),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), 'A native topic');
      await tester.enterText(fields.at(1), 'Created from the docked composer.');
      await tester.pump();
      final composer = ShellScope.read(
        tester.element(primaryMainContent),
      ).visibleComposer!;
      expect(composer.title.text, 'A native topic');
      expect(composer.raw, 'Created from the docked composer.');
      expect(composer.canSubmit, isTrue);
      await tester.tap(find.byKey(const ValueKey('composer-submit')));
      await tester.pumpAndSettle();

      expect(api.topicsCreated.single['title'], 'A native topic');
      expect(api.topicsCreated.single['categoryId'], isNull);
      expect(find.byType(ComposerPanel), findsNothing);
      expect(contentText('A native topic'), findsOneWidget);
      expect(
        api.feedPaths.where((path) => path == '/latest.json').length,
        greaterThanOrEqualTo(2),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'a category list starts a fresh topic with its off-page category',
      (tester) async {
        const categoryPath = '/c/discourse-native-app/features/5.json';
        const parent = TopicCategory(
          id: 4,
          name: 'Discourse Native App',
          color: '553388',
          slug: 'discourse-native-app',
        );
        const category = TopicCategory(
          id: 5,
          name: 'Features',
          color: '0088CC',
          slug: 'features',
          parentCategoryId: 4,
        );
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': [], categoryPath: []},
          creatableFeedPaths: const {categoryPath},
          categoryList: const [parent],
          draftToRestore: const (
            draft: ComposerDraft(
              reply: 'Saved draft body',
              title: 'Saved draft title',
            ),
            sequence: 1,
          ),
        );
        final authenticator = FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key';

        await pumpShell(
          tester,
          desktop,
          instances: _signedInSites,
          api: api,
          authenticator: authenticator,
        );
        final controller = ShellScope.read(tester.element(primaryMainContent));
        controller.openCategory(category);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(TopicCreateButton.buttonKey));
        await tester.pumpAndSettle();

        expect(controller.visibleComposer?.title.text, isEmpty);
        expect(controller.visibleComposer?.text.text, isEmpty);
        expect(api.draftsRequested, isEmpty);
        expect(controller.visibleComposer?.categoryId, category.id);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('composer-category')),
            matching: find.text(parent.name),
          ),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'a restored category route resolves its off-page category for composing',
      (tester) async {
        const categoryPath = '/c/discourse-native-app/features/5.json';
        const parent = TopicCategory(
          id: 4,
          name: 'Discourse Native App',
          color: '553388',
          slug: 'discourse-native-app',
        );
        const category = TopicCategory(
          id: 5,
          name: 'Features',
          color: '0088CC',
          slug: 'features',
          parentCategoryId: 4,
        );
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': [], categoryPath: []},
          creatableFeedPaths: const {categoryPath},
          categoryList: const [parent],
          categoryFindResults: const [category],
        );
        final authenticator = FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key';

        await pumpShell(
          tester,
          desktop,
          instances: _signedInSites,
          api: api,
          authenticator: authenticator,
        );
        final controller = ShellScope.read(tester.element(primaryMainContent));
        expect(
          controller.openListUrl('/c/discourse-native-app/features/5'),
          isTrue,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(TopicCreateButton.buttonKey));
        await tester.pumpAndSettle();

        expect(api.categoryIdsRequested, [
          [category.id],
        ]);
        expect(controller.visibleComposer?.categoryId, category.id);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('composer-category')),
            matching: find.text(parent.name),
          ),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'a restored category route keeps its selection when lookup is empty',
      (tester) async {
        const categoryPath = '/c/discourse-native-app/features/5.json';
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': [], categoryPath: []},
          creatableFeedPaths: const {categoryPath},
        );
        final authenticator = FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key';

        await pumpShell(
          tester,
          desktop,
          instances: _signedInSites,
          api: api,
          authenticator: authenticator,
        );
        final controller = ShellScope.read(tester.element(primaryMainContent));
        expect(
          controller.openListUrl(
            '/c/discourse-native-app/features/5',
            title: 'Features',
          ),
          isTrue,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(TopicCreateButton.buttonKey));
        await tester.pumpAndSettle();

        expect(api.categoryIdsRequested, [
          [5],
        ]);
        expect(controller.visibleComposer?.categoryId, 5);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('composer-category')),
            matching: find.text('Features'),
          ),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    for (final openReader in [false, true]) {
      final useShortcut = openReader;
      testWidgets(
        '${useShortcut ? 'C' : 'sidebar New Topic'} prefills the list subcategory '
        '${openReader ? 'beside an open topic' : 'without list creation permission'}',
        (tester) async {
          const user = DiscourseUser(
            id: 7,
            username: 'joffreyj',
            canCreateTopic: true,
          );
          const parent = TopicCategory(
            id: 4,
            name: 'Discourse Native App',
            color: '553388',
            slug: 'discourse-native-app',
          );
          const category = TopicCategory(
            id: 5,
            name: 'Features',
            color: '0088CC',
            slug: 'features',
            parentCategoryId: 4,
          );
          const categoryPath = '/c/discourse-native-app/features/5.json';
          final api = FakeDiscourseApi(
            user: user,
            feeds: {'/latest.json': latest, categoryPath: latest},
            creatableFeedPaths: openReader ? {categoryPath} : {},
            categoryList: const [parent, category],
          );
          final authenticator = FakeAuthenticator()
            ..keys['https://meta.discourse.org'] = 'meta-key';
          await pumpShell(
            tester,
            desktop,
            instances: [instance('meta.discourse.org').copyWith(user: user)],
            api: api,
            authenticator: authenticator,
          );
          final shell = ShellScope.read(tester.element(primaryMainContent));
          shell.selectTopicListCategory(category);
          await tester.pumpAndSettle();
          if (openReader) {
            shell.openTopicFromList(latest.first);
            await tester.pumpAndSettle();
          }
          expect(shell.topicListContent?.categoryId, category.id);
          expect(shell.currentContent?.isTopic, openReader);
          expect(shell.canCreateTopicHere, isFalse);

          if (useShortcut) {
            await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
          } else {
            await _openNewTopic(tester);
          }
          await tester.pumpAndSettle();

          expect(shell.visibleComposer?.categoryId, category.id);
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
              matching: find.text(category.name),
            ),
            findsOneWidget,
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    const inbox = '/topics/private-messages/joffreyj.json';

    testWidgets('the header creates topics and C opens it globally', (
      tester,
    ) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        name: 'Joffrey',
        canCreateTopic: true,
      );
      final api = FakeDiscourseApi(
        user: user,
        feeds: {
          '/latest.json': latest,
          inbox: [const Topic(id: 9, title: 'A private message', slug: 'a-pm')],
        },
        creatableFeedPaths: const {'/latest.json'},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: user),
        ],
        api: api,
        authenticator: authenticator,
      );

      final create = find.byKey(TopicCreateButton.buttonKey);
      expect(create, findsOneWidget);
      await tester.tap(create);
      await tester.pumpAndSettle();
      final shell = ShellScope.read(tester.element(primaryMainContent));
      expect(shell.visibleComposer?.target.isNewTopic, isTrue);
      expect(shell.visibleComposer?.target.originFeedId, 'latest');
      shell.closeComposer();
      await tester.pumpAndSettle();
      await tester.tap(sidebarDestination('Messages'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.pumpAndSettle();
      expect(shell.visibleComposer?.target.isNewTopic, isTrue);
      expect(shell.currentContent?.isMessages, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('C opens New Topic across forum routes', (tester) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        name: 'Joffrey',
        canCreateTopic: true,
      );
      final api = FakeDiscourseApi(
        user: user,
        feeds: {
          '/latest.json': latest,
          inbox: const [Topic(id: 9, title: 'A private message', slug: 'a-pm')],
        },
        creatableFeedPaths: const {'/latest.json'},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: user)],
        api: api,
        authenticator: authenticator,
      );

      await tester.tap(sidebarDestination('Messages'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);

      expect(await tester.sendKeyEvent(LogicalKeyboardKey.keyC), isTrue);
      await tester.pumpAndSettle();

      expect(find.byType(ComposerPanel), findsOneWidget);
      final shell = ShellScope.read(tester.element(primaryMainContent));
      expect(shell.currentContent?.isMessages, isTrue);
      expect(shell.visibleComposer?.target.isNewTopic, isTrue);

      await tester.tap(find.byKey(const ValueKey('composer-cancel')));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('New Topic reuses categories already loaded by the sidebar', (
      tester,
    ) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        canCreateTopic: true,
      );
      final api = _FailingNewTopicMetadataApi(user: user);
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';
      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: user)],
        api: api,
        authenticator: authenticator,
      );
      final shell = ShellScope.read(tester.element(primaryMainContent));
      expect(shell.topicComposerCategories('https://meta.discourse.org'), [
        _FailingNewTopicMetadataApi.category,
      ]);
      final categoryRequestCount = api.categoryRequests.length;

      await _openNewTopic(tester);
      await tester.pumpAndSettle();

      expect(find.byType(ComposerPanel), findsOneWidget);
      expect(api.categoryRequests, hasLength(categoryRequestCount));
      expect(find.byKey(const ValueKey('composer-tags')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('New Topic is visible before metadata requests finish', (
      tester,
    ) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        canCreateTopic: true,
      );
      final api = _FailingNewTopicMetadataApi(user: user);
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';
      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: user)],
        api: api,
        authenticator: authenticator,
      );
      final metadata = Completer<void>();
      api.capabilityGate = metadata;
      addTearDown(() {
        if (!metadata.isCompleted) metadata.complete();
      });

      await _openNewTopic(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(ComposerPanel), findsOneWidget);
      expect(metadata.isCompleted, isFalse);

      metadata.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('composer-add-tag')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    for (final failedMetadata in ['settings', 'categories']) {
      testWidgets(
        'New Topic opens after a $failedMetadata failure and retries later',
        (tester) async {
          const user = DiscourseUser(
            id: 7,
            username: 'joffreyj',
            canCreateTopic: true,
          );
          final api = _FailingNewTopicMetadataApi(user: user)
            ..failCapabilities = failedMetadata == 'settings'
            ..failCategoryLoad = failedMetadata == 'categories';
          final authenticator = FakeAuthenticator()
            ..keys['https://meta.discourse.org'] = 'meta-key';
          await pumpShell(
            tester,
            desktop,
            instances: [instance('meta.discourse.org').copyWith(user: user)],
            api: api,
            authenticator: authenticator,
          );
          await _openNewTopic(tester);
          await tester.pumpAndSettle();

          expect(find.byType(ComposerPanel), findsOneWidget);
          expect(
            find.byKey(const ValueKey('composer-category-action')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('composer-add-tag')),
            failedMetadata == 'settings' ? findsNothing : findsOneWidget,
          );
          final shell = ShellScope.read(tester.element(primaryMainContent));
          expect(
            shell.topicComposerCategories('https://meta.discourse.org'),
            failedMetadata == 'categories'
                ? isEmpty
                : [_FailingNewTopicMetadataApi.category],
          );

          await tester.tap(find.byKey(const ValueKey('composer-cancel')));
          await tester.pumpAndSettle();
          api.failCapabilities = false;
          api.failCategoryLoad = false;
          await _openNewTopic(tester);
          await tester.pumpAndSettle();

          expect(find.byType(ComposerPanel), findsOneWidget);
          expect(
            find.byKey(const ValueKey('composer-add-tag')),
            findsOneWidget,
          );
          expect(shell.topicComposerCategories('https://meta.discourse.org'), [
            _FailingNewTopicMetadataApi.category,
          ]);
          expect(
            api.topicComposerCapabilityRequests,
            hasLength(failedMetadata == 'settings' ? 2 : 1),
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    testWidgets('C leaves focused forum form controls alone', (tester) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        name: 'Joffrey',
        canCreateTopic: true,
      );
      final api = FakeDiscourseApi(
        user: user,
        feeds: {'/latest.json': latest},
        creatableFeedPaths: const {'/latest.json'},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: user)],
        api: api,
        authenticator: authenticator,
      );
      final shell = ShellScope.read(tester.element(primaryMainContent));
      shell.openPreferences('https://meta.discourse.org');
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('preferences-section-notifications')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DSelect<int>).first);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.tap(
        find.byKey(const ValueKey('preferences-section-profile')),
      );
      await tester.pumpAndSettle();
      final timezone = find.descendant(
        of: find.byKey(const ValueKey('preferences-timezone')),
        matching: find.byType(EditableText),
      );
      await tester.tap(timezone);
      await tester.pump();
      expect(tester.widget<EditableText>(timezone).focusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('New Topic stays unavailable when the account cannot post', (
      tester,
    ) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        canCreateTopic: false,
      );
      final api = FakeDiscourseApi(user: user, feeds: {'/latest.json': latest});
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: user)],
        api: api,
        authenticator: authenticator,
      );

      expect(sidebarDestination('New Topic'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.pumpAndSettle();
      expect(find.byType(ComposerPanel), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('compact New Topic reveals the composer pane', (tester) async {
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        canCreateTopic: true,
      );
      final api = FakeDiscourseApi(
        user: user,
        feeds: {'/latest.json': latest},
        creatableFeedPaths: const {'/latest.json'},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        phone,
        instances: [instance('meta.discourse.org').copyWith(user: user)],
        api: api,
        authenticator: authenticator,
      );

      expect(find.byType(ComposerPanel), findsNothing);

      await tester.tap(find.byKey(const ValueKey('mobile-new-topic')));
      await tester.pumpAndSettle();

      expect(find.byType(InstanceSidebar), findsNothing);
      expect(find.byType(ComposerPanel), findsOneWidget);
      expect(
        ShellScope.read(tester.element(find.byType(ComposerPanel))).mobilePane,
        MobilePane.content,
      );
    });

    testWidgets('picking a destination fetches its own list', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': latest,
          inbox: [const Topic(id: 9, title: 'A private message', slug: 'a-pm')],
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(userMenu);
      await tester.pumpAndSettle();
      await tester.tap(sidebarDestination('Messages'));
      await tester.pumpAndSettle();

      expect(api.feedPaths, contains(inbox));
      expect(topicListTitle('A private message'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('switches between personal and eligible group inboxes', (
      tester,
    ) async {
      const teamInbox = '/topics/private-messages-group/joffreyj/team.json';
      final api = FakeDiscourseApi(
        user: const DiscourseUser(
          id: 7,
          username: 'joffreyj',
          name: 'Joffrey',
          messageGroupNames: ['team', 'tech-advocates'],
        ),
        feeds: {
          '/latest.json': latest,
          inbox: [const Topic(id: 9, title: 'A private message', slug: 'a-pm')],
          teamInbox: [
            const Topic(id: 10, title: 'Team escalation', slug: 'team-pm'),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(userMenu);
      await tester.pumpAndSettle();
      await tester.tap(sidebarDestination('Messages'));
      await tester.pumpAndSettle();

      expect(find.byType(DMessageInboxMenu<String>), findsOneWidget);
      expect(find.text('Personal'), findsOneWidget);
      expect(topicListTitle('A private message'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
      await tester.pumpAndSettle();
      expect(find.text('team'), findsOneWidget);
      expect(find.text('tech-advocates'), findsOneWidget);
      await tester.tap(find.text('team'));
      await tester.pumpAndSettle();

      final controller = ShellScope.read(tester.element(primaryMainContent));
      expect(api.feedPaths, contains(teamInbox));
      expect(find.text('Team escalation'), findsOneWidget);
      expect(topicListTitle('A private message'), findsNothing);
      expect(controller.currentContent?.messageGroupName, 'team');
      expect(controller.currentFeedId, 'messages-group-team');
      expect(controller.canCreateTopicHere, isFalse);

      await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal'));
      await tester.pumpAndSettle();

      expect(topicListTitle('A private message'), findsOneWidget);
      expect(controller.currentContent?.id, 'messages');
      expect(api.feedPaths.where((path) => path == inbox), hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('restores the selected group inbox', (tester) async {
      const groupInbox =
          '/topics/private-messages-group/joffreyj/tech-advocates.json';
      const user = DiscourseUser(
        id: 7,
        username: 'joffreyj',
        messageGroupNames: ['tech-advocates'],
      );
      final forumTabs = FakeForumTabStore([
        ForumWorkspace(
          siteUrl: 'https://meta.discourse.org',
          accountIdentity: 'user:joffreyj',
          activeTabId: 'group-inbox-tab',
          tabs: [
            ForumTab(
              id: 'group-inbox-tab',
              rootDestinationId: 'messages',
              contentStack: [
                ContentRoute.messages(groupName: 'tech-advocates'),
              ],
            ),
          ],
        ),
      ]);
      final api = FakeDiscourseApi(
        user: user,
        feeds: {
          groupInbox: [
            const Topic(
              id: 10,
              title: 'Restored group message',
              slug: 'restored-group-pm',
            ),
          ],
        },
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: user),
        ],
        api: api,
        authenticator: authenticator,
        forumTabs: forumTabs,
      );

      expect(api.feedPaths, [groupInbox, '/latest.json']);
      expect(find.text('tech-advocates'), findsOneWidget);
      expect(find.text('Restored group message'), findsOneWidget);
      expect(
        ShellScope.read(
          tester.element(primaryMainContent),
        ).currentContent?.messageGroupName,
        'tech-advocates',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('messages uses a topic-row skeleton while loading', (
      tester,
    ) async {
      final gate = Completer<void>();
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': latest,
          inbox: [const Topic(id: 9, title: 'A private message', slug: 'a-pm')],
        },
        feedGates: {inbox: gate},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(userMenu);
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      await tester.tap(sidebarDestination('Messages'));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('topic-list-loading-skeleton')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Loading messages'), findsOneWidget);
      expect(activityIndicators, findsNothing);

      gate.complete();
      await tester.pumpAndSettle();

      expect(topicListTitle('A private message'), findsOneWidget);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'messages never offers New Topic even if its feed says it can',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: {
            '/latest.json': latest,
            inbox: [
              const Topic(id: 9, title: 'A private message', slug: 'a-pm'),
            ],
          },
          creatableFeedPaths: const {'/latest.json', inbox},
        );

        await pumpShell(tester, desktop, api: api);
        await tester.tap(userMenu);
        await tester.pumpAndSettle();
        await tester.tap(sidebarDestination('Messages'));
        await tester.pumpAndSettle();

        expect(find.byKey(TopicCreateButton.buttonKey), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('a list is not refetched when revisited', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': latest,
          inbox: [const Topic(id: 9, title: 'A private message', slug: 'a-pm')],
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(userMenu);
      await tester.pumpAndSettle();
      await tester.tap(sidebarDestination('Messages'));
      await tester.pumpAndSettle();
      await tester.tap(sidebarDestination('Topics'));
      await tester.pumpAndSettle();

      expect(
        api.feedPaths.where((p) => p == '/latest.json').length,
        2,
        reason: 'sign-in refreshes the personalized list, revisiting reuses it',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('tapping the destination on screen asks for it again', (
      tester,
    ) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': latest});

      await pumpShell(tester, desktop, api: api);
      expect(api.feedPaths, ['/latest.json']);

      await tester.tap(sidebarDestination('Topics'));
      await tester.pumpAndSettle();

      expect(api.feedPaths, ['/latest.json', '/latest.json']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'refreshing Topics replaces its sidebar icon without shifting the list',
      (tester) async {
        final feedGates = <String, Completer<void>>{};
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': latest},
          feedGates: feedGates,
        );

        await pumpShell(tester, desktop, api: api);
        // The desktop's secondary panel shows its own Latest list.
        final firstTopic = find.descendant(
          of: primaryMainContent,
          matching: contentText('Welcome to the forum'),
        );
        final initialTop = tester.getTopLeft(firstTopic).dy;
        final topicsRow = find.descendant(
          of: find.byType(InstanceSidebar),
          matching: find.byKey(const ValueKey('latest')),
        );
        final gate = Completer<void>();
        feedGates['/latest.json'] = gate;

        await tester.tap(sidebarDestination('Topics'));
        await tester.pump();

        expect(
          find.descendant(
            of: topicsRow,
            matching: find.byKey(
              const ValueKey('sidebar-destination-loading-latest'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: topicsRow, matching: find.byType(DSkeleton)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: topicsRow,
            matching: find.dIcon(DIcons.layerGroup),
          ),
          findsNothing,
        );
        expect(tester.getTopLeft(firstTopic).dy, initialTop);

        gate.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('sidebar-destination-loading-latest')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: topicsRow,
            matching: find.dIcon(DIcons.layerGroup),
          ),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('closed topics carry a lock before their title', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': const [
            Topic(
              id: 9,
              title: 'Closed topic',
              slug: 'closed-topic',
              categoryId: 5,
              closed: true,
            ),
          ],
        },
        categoryList: const [
          TopicCategory(id: 5, name: 'Feature', color: '00C58E'),
        ],
      );

      await pumpShell(tester, desktop, api: api);

      final row = _primaryContent(
        find.byKey(const ValueKey('topic-card-9')),
      ).first;
      final title = find.descendant(of: row, matching: find.byType(TopicTitle));
      final lock = find.descendant(of: row, matching: find.dIcon(DIcons.lock));
      final lockGlyph = find.descendant(
        of: lock,
        matching: find.byType(TintedIconGlyph),
      );

      expect(lock, findsOneWidget);
      expect(lockGlyph, findsOneWidget);
      expect(
        tester.getRect(lock).left,
        closeTo(tester.getRect(title).left, .01),
      );
      expect(tester.getRect(lock).right, lessThan(tester.getRect(title).right));
      expect(
        find.descendant(of: row, matching: find.bySemanticsLabel('Closed')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('mirrored unread fields produce one undoubled count', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 9,
              title: 'Tracked topic',
              slug: 'tracked-topic',
              unreadPosts: 3,
              newPosts: 3,
            ),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);

      expect(contentText('3'), findsOneWidget);
      expect(find.text('6'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('caught-up titles are dimmed independently of badges', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 8,
              title: 'Caught up',
              slug: 'caught-up',
              lastReadPostNumber: 5,
              highestPostNumber: 5,
            ),
            const Topic(
              id: 9,
              title: 'Not caught up',
              slug: 'not-caught-up',
              lastReadPostNumber: 4,
              highestPostNumber: 5,
            ),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);

      final context = tester.element(contentText('Caught up'));
      final theme = Theme.of(context);
      final tokens = DTokens.of(context);
      // The list lane is narrow, so caught-up titles take the compact card's
      // softened foreground rather than the wide row's whisper.
      expect(
        tester.widget<TopicTitle>(contentText('Caught up')).style?.color,
        tokens.titleRead,
      );
      expect(
        tester.widget<TopicTitle>(contentText('Not caught up')).style?.color,
        theme.colorScheme.onSurface,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('an unseen flat topic carries the new-topic dot', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 9,
              title: 'Never opened',
              slug: 'never-opened',
              seen: false,
            ),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);

      expect(
        _primaryContent(
          find.byWidgetPredicate(
            (widget) => widget is TopicStateDot && widget.label == 'New topic',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _primaryContent(find.bySemanticsLabel('New topic')),
        findsOneWidget,
      );
      expect(
        _primaryContent(
          find.byWidgetPredicate(
            (widget) =>
                widget is TopicStateDot &&
                widget.label == 'Topic has new replies',
          ),
        ),
        findsNothing,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('unread dots follow titles of different lengths', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 9,
              title: 'Short title',
              slug: 'short-title',
              seen: false,
            ),
            const Topic(
              id: 10,
              title: 'A longer title for the next unread topic',
              slug: 'longer-title',
              seen: false,
            ),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);

      final dots = _primaryContent(
        find.byWidgetPredicate(
          (widget) => widget is TopicStateDot && widget.label == 'New topic',
        ),
      );
      expect(dots, findsNWidgets(2));
      final firstDot = tester.getRect(dots.first);
      final secondDot = tester.getRect(dots.last);
      expect(
        firstDot.left - _lastTitleLine(tester, 'Short title').right,
        closeTo(6, 0.5),
      );
      expect(
        secondDot.left -
            _lastTitleLine(
              tester,
              'A longer title for the next unread topic',
            ).right,
        closeTo(6, 0.5),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('topic state follows the final line of a wrapped title', (
      tester,
    ) async {
      const title = 'Footnotes can scroll inside the reader?';
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 9,
              title: title,
              slug: 'wrapped-new-topic',
              seen: false,
              posterAvatars: ['', '', ''],
            ),
          ],
        },
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();

      final titleRect = tester.getRect(contentText(title));
      final dot = tester.getRect(
        _primaryContent(
          find.byWidgetPredicate(
            (widget) => widget is TopicStateDot && widget.label == 'New topic',
          ),
        ),
      );
      expect(titleRect.height, greaterThan(36));
      expect(
        dot.left - _lastTitleLine(tester, title).right,
        inInclusiveRange(
          _inlineTitleGap(tester, contentText(title)),
          _inlineTitleGap(tester, contentText(title)) + 2,
        ),
      );
      expect(dot.top, greaterThanOrEqualTo(titleRect.top));
      expect(dot.bottom, lessThanOrEqualTo(titleRect.bottom));
    });

    testWidgets('unread count stays beside a wrapped title', (tester) async {
      const title = 'Footnotes can scroll inside the reader?';
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 9,
              title: title,
              slug: 'wrapped-unread-topic',
              unreadPosts: 3,
              posterAvatars: ['', '', ''],
            ),
          ],
        },
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();

      final titleRect = tester.getRect(contentText(title));
      final count = tester.getRect(contentText('3'));
      expect(titleRect.height, greaterThan(36));
      expect(
        tester.getRect(find.byKey(const ValueKey('inbox-row-unread-9'))).left -
            _lastTitleLine(tester, title).right,
        inInclusiveRange(
          _inlineTitleGap(tester, contentText(title)),
          _inlineTitleGap(tester, contentText(title)) + 2,
        ),
      );
      expect(count.bottom, lessThanOrEqualTo(titleRect.bottom));
    });

    testWidgets('an activity reader only carries its activity dot', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            Topic(
              id: 9,
              title: 'Activity topic',
              slug: 'nested-topic',
              plugins: activityTopicData(),
              seen: false,
              unreadPosts: 5,
            ),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);

      expect(
        _primaryContent(
          find.byWidgetPredicate(
            (widget) =>
                widget is TopicStateDot &&
                widget.label == 'Topic has new replies',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _primaryContent(find.bySemanticsLabel('Topic has new replies')),
        findsOneWidget,
      );
      expect(
        _primaryContent(
          find.byWidgetPredicate(
            (widget) => widget is TopicStateDot && widget.label == 'New topic',
          ),
        ),
        findsNothing,
      );
      expect(contentText('5'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('category badges render once categories arrive', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': latest},
        categoryList: const [
          TopicCategory(id: 5, name: 'Feature', color: '0088CC'),
        ],
      );

      await pumpShell(tester, desktop, api: api);

      expect(
        find.descendant(of: primaryTopicList, matching: find.text('Feature')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('topic rows link each category in an embedded breadcrumb', (
      tester,
    ) async {
      const parent = TopicCategory(
        id: 5,
        name: 'Native',
        color: '0088CC',
        slug: 'discourse-native-application',
      );
      const category = TopicCategory(
        id: 6,
        name: 'Feature requests',
        color: '00AEEF',
        slug: 'feature-requests',
        parentCategoryId: 5,
      );
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 3,
              title: 'Off-page child topic',
              slug: 'off-page-child-topic',
              categoryId: 6,
            ),
          ],
          '/c/discourse-native-application/5.json': const [],
          '/c/discourse-native-application/feature-requests/6.json': const [],
        },
        categoryList: const [parent],
        feedCategoriesByPath: const {
          '/latest.json': [parent, category],
        },
      );

      await pumpShell(tester, const Size(2400, 1100), api: api);
      await tester.drag(
        find.byKey(const ValueKey('main-panel-resize-handle')),
        const Offset(400, 0),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: primaryTopicList, matching: find.text(parent.name)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: primaryTopicList,
          matching: find.text(category.name),
        ),
        findsOneWidget,
      );
      final parentLink = find.descendant(
        of: _primaryContent(find.byKey(const ValueKey('topic-card-3'))),
        matching: find.bySemanticsLabel('Parent category: ${parent.name}'),
      );
      final categoryLink = _primaryContent(
        find.bySemanticsLabel('Category: ${category.name}'),
      );
      expect(parentLink, findsOneWidget);
      expect(categoryLink, findsOneWidget);
      final row = _primaryContent(find.byKey(const ValueKey('topic-card-3')));
      final parentLabel = find.descendant(
        of: row,
        matching: find.text(parent.name),
      );
      final categoryLabel = find.descendant(
        of: row,
        matching: find.text(category.name),
      );
      final parentSwatch = find.descendant(
        of: row,
        matching: find.byKey(
          ValueKey(('topic-row-category-swatch', parent.id)),
        ),
      );
      final categorySwatch = find.descendant(
        of: row,
        matching: find.byKey(
          ValueKey(('topic-row-category-swatch', category.id)),
        ),
      );
      final chevron = find.descendant(
        of: row,
        matching: find.dIcon(DIcons.chevronRight),
      );
      final parentBounds = tester.getRect(parentLabel);
      final childBounds = tester.getRect(categoryLabel);
      expect(childBounds.top, greaterThanOrEqualTo(parentBounds.top));
      if (childBounds.top == parentBounds.top) {
        expect(childBounds.left, greaterThan(parentBounds.right));
      }
      expect(
        tester.getCenter(parentSwatch).dy,
        closeTo(parentBounds.center.dy, .01),
      );
      expect(
        tester.getCenter(categorySwatch).dy,
        closeTo(childBounds.center.dy, .01),
      );
      expect(chevron, findsOneWidget);
      expect(api.categoryIdsRequested, isEmpty);

      final controller = ShellScope.read(tester.element(primaryMainContent));
      await tester.tap(parentLink);
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'category-${parent.id}');
      expect(
        controller.currentContent?.feedPath,
        '/c/discourse-native-application/5.json',
      );

      expect(controller.handleBack(canReturnToSidebar: false), isTrue);
      await tester.pumpAndSettle();
      await tester.tap(categoryLink);
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'category-${category.id}');
      expect(
        controller.currentContent?.feedPath,
        '/c/discourse-native-application/feature-requests/6.json',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('topic tag tokens use the intended inline gap', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 3,
              title: 'A tagged topic',
              slug: 'a-tagged-topic',
              categoryId: 5,
              tags: [
                TopicTag(id: 8, name: 'ai', slug: 'ai'),
                TopicTag(id: 9, name: 'in-progress', slug: 'in-progress'),
              ],
            ),
          ],
          '/c/feature/5.json': const [],
          '/tag/ai/8.json': const [],
        },
        categoryList: const [
          TopicCategory(
            id: 5,
            name: 'Feature',
            color: '0088CC',
            slug: 'feature',
          ),
        ],
      );

      await pumpShell(tester, const Size(2400, 1100), api: api);

      await tester.drag(
        find.byKey(const ValueKey('main-panel-resize-handle')),
        const Offset(500, 0),
      );
      await tester.pumpAndSettle();
      final firstTag = _primaryContent(find.text('#ai'));
      final secondTag = _primaryContent(find.text('#in-progress'));
      final firstTagLink = _primaryContent(find.bySemanticsLabel('Tag: ai'));
      final secondTagLink = _primaryContent(
        find.bySemanticsLabel('Tag: in-progress'),
      );
      await _revealTopicTags(tester);
      expect(firstTag, findsOneWidget);
      expect(secondTag, findsOneWidget);
      expect(firstTagLink, findsOneWidget);
      expect(secondTagLink, findsOneWidget);
      // The list lane is narrow, so tags use the compact card's inline pill
      // geometry and share the metadata row's 5 px gap with the category.
      final categoryLink = _primaryContent(
        find.bySemanticsLabel('Category: Feature'),
      );
      expect(tester.getSize(firstTagLink).height, greaterThan(0));
      expect(
        tester.getCenter(categoryLink).dy,
        closeTo(tester.getCenter(firstTagLink).dy, .5),
      );
      expect(tester.widget<Text>(firstTag).style!.fontSize, 12);
      expect(
        tester.getTopLeft(firstTagLink).dx -
            tester.getTopRight(categoryLink).dx,
        closeTo(5, 0.01),
      );
      expect(
        tester.getTopLeft(secondTagLink).dx -
            tester.getTopRight(firstTagLink).dx,
        closeTo(5, 0.01),
      );
      final category = find.descendant(
        of: primaryTopicList,
        matching: find.text('Feature'),
      );
      expect(
        tester.getTopRight(category).dx,
        lessThan(tester.getTopLeft(firstTag).dx),
      );

      final controller = ShellScope.read(tester.element(primaryMainContent));
      await tester.tap(category);
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'category-5');
      expect(controller.currentContent?.feedPath, '/c/feature/5.json');
      expect(api.topicsOpened, isEmpty);

      expect(controller.handleBack(canReturnToSidebar: false), isTrue);
      await tester.pumpAndSettle();
      await tester.tap(firstTag);
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'tag-8');
      expect(controller.currentContent?.feedPath, '/tag/ai/8.json');
      expect(api.topicsOpened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('public and private tag feeds keep distinct identities', (
      tester,
    ) async {
      const tag = TopicTag(
        id: 8,
        name: 'priority / private',
        slug: 'priority%20%2F%20private',
      );
      const reader = DiscourseUser(id: 1, username: 'reader');
      final api = FakeDiscourseApi(
        user: reader,
        feeds: {
          '/latest.json': const [
            Topic(
              id: 2,
              title: 'A public tagged topic',
              slug: 'a-public-tagged-topic',
              tags: [tag],
            ),
            Topic(
              id: 3,
              title: 'A private tagged topic',
              slug: 'a-private-tagged-topic',
              privateMessage: true,
              tags: [tag],
            ),
          ],
          '/tag/priority%20%2F%20private/8.json': const [],
          '/topics/private-messages-tags/reader/'
                  'priority%20%2F%20private.json':
              const [],
        },
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: reader)],
        api: api,
        authenticator: authenticator,
      );

      final tagLinks = _primaryContent(
        find.bySemanticsLabel('Tag: ${tag.name}'),
      );
      expect(tagLinks, findsNWidgets(2));
      await tester.tap(tagLinks.first);
      await tester.pumpAndSettle();

      final controller = ShellScope.read(tester.element(primaryMainContent));
      expect(controller.currentContent?.id, 'tag-8');
      expect(
        controller.currentContent?.feedPath,
        '/tag/priority%20%2F%20private/8.json',
      );

      expect(controller.handleBack(canReturnToSidebar: false), isTrue);
      await tester.pumpAndSettle();
      await tester.tap(tagLinks.last);
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'pm-tag-8');
      expect(
        controller.currentContent?.feedPath,
        '/topics/private-messages-tags/reader/'
        'priority%20%2F%20private.json',
      );
      expect(
        api.feedPaths,
        containsAll([
          '/tag/priority%20%2F%20private/8.json',
          '/topics/private-messages-tags/reader/'
              'priority%20%2F%20private.json',
        ]),
      );
      expect(api.topicsOpened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('an idless numeric topic tag resolves before navigation', (
      tester,
    ) async {
      const tag = TopicTag(name: '2024');
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': const [
            Topic(
              id: 3,
              title: 'A numeric tagged topic',
              slug: 'a-numeric-tagged-topic',
              tags: [tag],
            ),
          ],
          '/tag/2024/77.json': const [],
        },
        hashtagSearches: const {
          '2024': [
            FoundHashtag(
              type: 'tag',
              ref: '2024::tag',
              slug: '2024',
              text: '2024',
              id: 77,
            ),
          ],
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(
        _primaryContent(find.bySemanticsLabel('Tag: ${tag.name}')),
      );
      await tester.pumpAndSettle();

      final controller = ShellScope.read(tester.element(primaryMainContent));
      expect(api.hashtagSearchesRequested, ['2024']);
      expect(controller.currentContent?.id, 'tag-77');
      expect(controller.currentContent?.feedPath, '/tag/2024/77.json');
      expect(api.topicsOpened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a late numeric tag lookup cannot reopen content after Back', (
      tester,
    ) async {
      const tag = TopicTag(name: '2024');
      const topic = Topic(
        id: 3,
        title: 'A numeric tagged topic',
        slug: 'a-numeric-tagged-topic',
        categoryId: 5,
        tags: [tag],
      );
      final hashtagGate = Completer<void>();
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': const [topic],
          '/c/feature/5.json': const [topic],
          '/tag/2024/77.json': const [],
        },
        categoryList: const [
          TopicCategory(
            id: 5,
            name: 'Feature',
            color: '0088CC',
            slug: 'feature',
          ),
        ],
        hashtagSearchGate: hashtagGate,
        hashtagSearches: const {
          '2024': [
            FoundHashtag(
              type: 'tag',
              ref: '2024::tag',
              slug: '2024',
              text: '2024',
              id: 77,
            ),
          ],
        },
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();
      final controller = ShellScope.read(tester.element(primaryMainContent));
      // The Topics root has nothing to pop on a phone, so Back needs a page
      // above it.
      await tester.tap(find.text('Feature'));
      await tester.pumpAndSettle();
      expect(controller.currentContent?.id, 'category-5');
      await tester.tap(
        _primaryContent(find.bySemanticsLabel('Tag: ${tag.name}')),
      );
      await tester.pump();
      expect(api.hashtagSearchesRequested, ['2024']);

      expect(controller.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.currentContent?.id, 'latest');

      hashtagGate.complete();
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'latest');
      expect(api.feedPaths, isNot(contains('/tag/2024/77.json')));
      expect(api.topicsOpened, isEmpty);
    });

    testWidgets('long topic tags wrap without overflowing a phone row', (
      tester,
    ) async {
      final longName = 'a-very-long-${List.filled(30, 'tag-name-').join()}';
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            Topic(
              id: 3,
              title: 'A tagged topic',
              slug: 'a-tagged-topic',
              tags: [
                const TopicTag(name: 'design'),
                TopicTag(name: longName),
                const TopicTag(name: 'accessibility'),
                const TopicTag(name: 'mobile'),
                const TopicTag(name: 'support'),
              ],
            ),
          ],
        },
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();

      // Phone cards list every tag and wrap them rather than folding the
      // rest into an overflow token.
      await _revealTopicTags(tester);
      final card = tester.getRect(
        _primaryContent(find.byKey(const ValueKey('topic-card-3'))),
      );
      for (final name in [
        'design',
        longName,
        'accessibility',
        'mobile',
        'support',
      ]) {
        final link = _primaryContent(find.bySemanticsLabel('Tag: $name'));
        expect(link, findsOneWidget);
        expect(tester.getRect(link).left, greaterThanOrEqualTo(card.left));
        expect(tester.getRect(link).right, lessThanOrEqualTo(card.right));
      }
      expect(
        find.byKey(const ValueKey('topic-row-tag-overflow')),
        findsNothing,
      );
      expect(_primaryContent(find.text('#support')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long category name ellipsizes instead of overflowing', (
      tester,
    ) async {
      final name = 'Feature ${List.filled(30, 'requests-').join()}';
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': latest},
        categoryList: [TopicCategory(id: 5, name: name, color: '0088CC')],
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();

      final list = primaryTopicList;
      final label = find.descendant(
        of: list,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data?.startsWith('Feat') ?? false) &&
              widget.data!.contains('…'),
        ),
      );
      expect(label, findsOneWidget);
      expect(
        find.descendant(of: list, matching: find.text(name)),
        findsNothing,
      );
      expect(
        tester.getRect(label).right,
        lessThanOrEqualTo(tester.getRect(list).right),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('many topic tags wrap within a phone card', (tester) async {
      const tags = [
        TopicTag(name: 'sea2'),
        TopicTag(name: 'sea1'),
        TopicTag(name: 'dub1'),
        TopicTag(name: 'blz-prod-eu'),
        TopicTag(name: 'blz-prod-us'),
        TopicTag(name: 'dub2'),
        TopicTag(name: 'sjc6'),
        TopicTag(name: 'dev-alert'),
        TopicTag(name: 'cdck-prod-meta'),
        TopicTag(name: 'yyz2'),
        TopicTag(name: 'agc-prod-us'),
        TopicTag(name: 'sea3'),
        TopicTag(name: 'yyz1'),
        TopicTag(name: 'epic-prod-us2'),
      ];
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 3,
              title: 'A heavily tagged topic',
              slug: 'a-heavily-tagged-topic',
              categoryId: 5,
              tags: tags,
            ),
          ],
        },
        categoryList: const [
          TopicCategory(id: 5, name: 'Alerts', color: 'E45735'),
        ],
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();

      // Phone cards list every tag as a compact pill and wrap them onto
      // further lines rather than folding the rest into an overflow token.
      await _revealTopicTags(tester);
      final card = tester.getRect(
        _primaryContent(find.byKey(const ValueKey('topic-card-3'))),
      );
      final firstTag = _primaryContent(find.bySemanticsLabel('Tag: sea2'));
      final secondTag = _primaryContent(find.bySemanticsLabel('Tag: sea1'));
      expect(
        find.byKey(const ValueKey('topic-row-tag-overflow')),
        findsNothing,
      );
      expect(tester.getCenter(secondTag).dy, tester.getCenter(firstTag).dy);
      final rows = <double>{};
      for (final tag in tags) {
        final link = _primaryContent(find.bySemanticsLabel('Tag: ${tag.name}'));
        expect(link, findsOneWidget);
        final rect = tester.getRect(link);
        expect(rect.height, 22);
        expect(rect.left, greaterThanOrEqualTo(card.left));
        expect(rect.right, lessThanOrEqualTo(card.right));
        rows.add(rect.center.dy);
        expect(
          tester
              .widget<Text>(_primaryContent(find.text('#${tag.name}')))
              .style!
              .fontSize,
          12,
        );
      }
      expect(rows.length, greaterThan(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failing list reports it instead of crashing', (
      tester,
    ) async {
      final api = FakeDiscourseApi();

      await pumpShell(tester, desktop, api: api);

      expect(primaryTopicList, findsOneWidget);
      expect(
        _primaryContent(find.textContaining("Couldn't reach")),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('signed-out readers do not see account pages in the sidebar', (
      tester,
    ) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': latest});

      await pumpShell(tester, desktop, api: api);

      expect(sidebarDestination('Messages'), findsNothing);
      expect(sidebarDestination('Drafts'), findsNothing);
      expect(sidebarDestination('New Topic'), findsNothing);
      expect(api.feedPaths, ['/latest.json']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a signed-out Messages route explains the account boundary', (
      tester,
    ) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': latest});

      await pumpShell(tester, desktop, api: api);
      final controller = ShellScope.read(tester.element(primaryMainContent));
      controller.selectDestination(
        const SidebarDestination(
          id: 'messages',
          label: 'Messages',
          icon: DIcons.inbox,
        ),
      );
      await tester.pumpAndSettle();

      expect(api.feedPaths, ['/latest.json']);
      expect(find.text('Sign in to view your messages'), findsOneWidget);
      expect(
        find.text(
          'Private messages are tied to your forum account and aren’t '
          'available while you’re signed out.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('messages-sign-in')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('messages-sign-in')));
      await tester.pumpAndSettle();

      expect(controller.currentContent?.id, 'latest');
      expect(sidebarDestination('Messages'), findsOneWidget);
      expect(find.text('Sign in to view your messages'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('incoming topics', () {
    final onList = [
      const Topic(id: 1, title: 'Welcome to the forum', slug: 'welcome'),
      const Topic(id: 2, title: 'Something else', slug: 'something-else'),
    ];

    /// `/new`, shaped as `TopicTrackingState.publish_new` sends it.
    Map<String, Object?> created(
      int topicId, {
      int? categoryId,
      List<int>? tagIds,
    }) => {
      'topic_id': topicId,
      'message_type': 'new_topic',
      'payload': {
        'highest_post_number': 1,
        'created_in_new_period': true,
        'category_id': ?categoryId,
        if (tagIds != null)
          'tags': [
            for (final id in tagIds) {'id': id},
          ],
      },
    };

    /// `/latest`, published when a post bumps a topic that already exists.
    Map<String, Object?> bumped(int topicId, {int? categoryId}) => {
      'topic_id': topicId,
      'message_type': 'latest',
      'payload': {
        'bumped_at': '2026-08-06T09:00:00.000Z',
        'category_id': ?categoryId,
      },
    };

    FakeSiteTracker tracker() => FakeSiteTracker.built.first;

    Future<void> pumpWithFeeds(
      WidgetTester tester,
      FakeDiscourseApi api,
    ) async {
      await pumpShell(tester, desktop, api: api);
      await tester.pumpAndSettle();
    }

    /// A reader who has muted category 5.
    Future<void> pumpSignedIn(WidgetTester tester) async {
      const reader = DiscourseUser(
        id: 7,
        username: 'reader',
        mutedCategoryIds: [5],
      );
      await pumpShell(
        tester,
        desktop,
        api: FakeDiscourseApi(feeds: {'/latest.json': onList}, user: reader),
        instances: [
          instance('meta.discourse.org', title: 'Meta').copyWith(user: reader),
        ],
        authenticator: FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key',
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a topic created on the site announces itself', (tester) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': onList});
      await pumpWithFeeds(tester, api);

      expect(_primaryContent(find.textContaining('See ')), findsNothing);

      tracker().deliver(created(99));
      await tester.pumpAndSettle();

      expect(
        _primaryContent(find.text('See 1 new or updated topic')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the count is of topics, not of messages', (tester) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': onList});
      await pumpWithFeeds(tester, api);

      tracker()
        ..deliver(created(99))
        ..deliver(created(100))
        ..deliver(bumped(99));
      await tester.pumpAndSettle();

      expect(
        _primaryContent(find.text('See 2 new or updated topics')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a topic in a muted category does not announce itself', (
      tester,
    ) async {
      await pumpSignedIn(tester);

      // The server leaves both out of the list the banner would fetch.
      tracker()
        ..deliver(bumped(2, categoryId: 5))
        ..deliver(created(99, categoryId: 5));
      await tester.pumpAndSettle();

      expect(_primaryContent(find.textContaining('See ')), findsNothing);

      tracker().deliver(bumped(1, categoryId: 6));
      await tester.pumpAndSettle();

      expect(
        _primaryContent(find.text('See 1 new or updated topic')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a topic the reader muted does not announce itself', (
      tester,
    ) async {
      await pumpSignedIn(tester);

      // Core sends the hint just before the bump it qualifies.
      tracker()
        ..deliver(const {'topic_id': 2, 'message_type': 'muted'})
        ..deliver(bumped(2, categoryId: 6));
      await tester.pumpAndSettle();

      expect(_primaryContent(find.textContaining('See ')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a deleted topic withdraws its announcement', (tester) async {
      await pumpSignedIn(tester);

      tracker()
        ..deliver(created(99, categoryId: 6))
        ..deliver(created(100, categoryId: 6));
      await tester.pumpAndSettle();
      expect(
        _primaryContent(find.text('See 2 new or updated topics')),
        findsOneWidget,
      );

      tracker().deliverDelete(const {'topic_id': 99, 'message_type': 'delete'});
      await tester.pumpAndSettle();

      expect(
        _primaryContent(find.text('See 1 new or updated topic')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('tapping it fetches those topics and puts them on top', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': onList,
          '/latest.json?topic_ids=99': [
            const Topic(id: 99, title: 'Just posted', slug: 'just-posted'),
          ],
        },
      );
      await pumpWithFeeds(tester, api);

      tracker().deliver(created(99));
      await tester.pumpAndSettle();
      await tester.tap(
        _primaryContent(find.text('See 1 new or updated topic')),
      );
      await tester.pumpAndSettle();

      expect(api.feedPaths, contains('/latest.json?topic_ids=99'));
      expect(contentText('Just posted'), findsOneWidget);
      expect(contentText('Welcome to the forum'), findsOneWidget);
      expect(_primaryContent(find.textContaining('See ')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a topic that was only bumped is moved, not duplicated', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': onList,
          '/latest.json?topic_ids=2': [onList[1]],
        },
      );
      await pumpWithFeeds(tester, api);

      tracker().deliver(bumped(2));
      await tester.pumpAndSettle();
      await tester.tap(
        _primaryContent(find.text('See 1 new or updated topic')),
      );
      await tester.pumpAndSettle();

      expect(contentText('Something else'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    group('on a category list', () {
      const feature = TopicCategory(
        id: 5,
        name: 'Feature',
        color: '0088CC',
        slug: 'feature',
      );
      const ideas = TopicCategory(
        id: 6,
        name: 'Ideas',
        color: '0088CC',
        slug: 'ideas',
        parentCategoryId: 5,
      );
      const lounge = TopicCategory(
        id: 9,
        name: 'Lounge',
        color: '0088CC',
        slug: 'lounge',
      );
      const categoryPath = '/c/feature/5.json';

      FakeDiscourseApi categoryApi({
        Completer<void>? bootstrapGate,
        String? defaultView,
      }) => FakeDiscourseApi(
        feeds: {
          '/latest.json': onList,
          categoryPath: onList,
          '$categoryPath?topic_ids=99,101': [
            const Topic(id: 99, title: 'Asked in Feature', slug: 'a'),
            const Topic(id: 101, title: 'Asked in Ideas', slug: 'b'),
          ],
        },
        categoryList: const [feature, ideas, lounge],
        feedFiltersByPath: {categoryPath: ?defaultView},
        messageBusBootstrapGate: bootstrapGate,
      );

      Future<ShellController> openFeature(WidgetTester tester) async {
        final controller = ShellScope.read(tester.element(primaryMainContent));
        controller.openCategory(feature);
        await tester.pumpAndSettle();
        expect(controller.currentFeedId, 'category-5');
        return controller;
      }

      testWidgets('topics created in it or beneath it announce themselves', (
        tester,
      ) async {
        final api = categoryApi();
        await pumpWithFeeds(tester, api);
        await openFeature(tester);

        expect(_primaryContent(find.textContaining('See ')), findsNothing);

        tracker()
          ..deliver(created(99, categoryId: 5))
          ..deliver(created(101, categoryId: 6));
        await tester.pumpAndSettle();

        expect(
          _primaryContent(find.text('See 2 new or updated topics')),
          findsOneWidget,
        );

        await tester.tap(
          _primaryContent(find.text('See 2 new or updated topics')),
        );
        await tester.pumpAndSettle();

        expect(api.feedPaths, contains('$categoryPath?topic_ids=99,101'));
        expect(find.text('Asked in Feature'), findsOneWidget);
        expect(find.text('Asked in Ideas'), findsOneWidget);
        expect(contentText('Welcome to the forum'), findsOneWidget);
        expect(_primaryContent(find.textContaining('See ')), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets('a topic in another category does not announce itself', (
        tester,
      ) async {
        await pumpWithFeeds(tester, categoryApi());
        final controller = await openFeature(tester);

        tracker()
          ..deliver(created(100, categoryId: 9))
          ..deliver(bumped(2, categoryId: 9))
          ..deliver(created(102));
        await tester.pumpAndSettle();

        expect(_primaryContent(find.textContaining('See ')), findsNothing);
        expect(controller.incomingCount('category-5'), 0);
        // Latest, which holds every category, still counts them.
        expect(controller.incomingCount('latest'), 3);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets('a category whose default view is Top announces nothing', (
        tester,
      ) async {
        await pumpWithFeeds(tester, categoryApi(defaultView: 'top'));
        final controller = await openFeature(tester);

        tracker()
          ..deliver(created(99, categoryId: 5))
          ..deliver(bumped(1, categoryId: 5));
        await tester.pumpAndSettle();

        expect(_primaryContent(find.textContaining('See ')), findsNothing);
        expect(controller.incomingCount('category-5'), 0);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets('a list loaded before the connection opened announces', (
        tester,
      ) async {
        final gate = Completer<void>();
        const reader = DiscourseUser(id: 7, username: 'reader');
        await pumpShell(
          tester,
          desktop,
          api: categoryApi(bootstrapGate: gate),
          instances: [
            instance(
              'meta.discourse.org',
              title: 'Meta',
            ).copyWith(user: reader),
          ],
          authenticator: FakeAuthenticator()
            ..keys['https://meta.discourse.org'] = 'meta-key',
        );
        await tester.pumpAndSettle();
        await openFeature(tester);
        expect(FakeSiteTracker.built, isEmpty);

        gate.complete();
        await tester.pumpAndSettle();
        tracker().deliver(created(99, categoryId: 5));
        await tester.pumpAndSettle();

        expect(
          _primaryContent(find.text('See 1 new or updated topic')),
          findsOneWidget,
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    });

    testWidgets('a tag list announces only topics carrying its tag', (
      tester,
    ) async {
      // The link names the tag; the list's response says which id it has.
      const tagPath = '/tag/ux.json';
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': onList,
          tagPath: onList,
          '$tagPath?topic_ids=99': [
            const Topic(id: 99, title: 'Tagged ux', slug: 'tagged-ux'),
          ],
        },
        feedTagIdsByPath: const {
          tagPath: [3],
        },
      );
      await pumpWithFeeds(tester, api);
      final controller = ShellScope.read(tester.element(primaryMainContent));
      expect(controller.openListUrl('/tag/ux'), isTrue);
      await tester.pumpAndSettle();

      tracker()
        ..deliver(created(99, tagIds: [4, 3]))
        ..deliver(created(100, tagIds: [4]))
        ..deliver(created(101));
      await tester.pumpAndSettle();

      expect(
        _primaryContent(find.text('See 1 new or updated topic')),
        findsOneWidget,
      );

      await tester.tap(
        _primaryContent(find.text('See 1 new or updated topic')),
      );
      await tester.pumpAndSettle();

      expect(api.feedPaths, contains('$tagPath?topic_ids=99'));
      expect(find.text('Tagged ux'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a fetch that fails leaves the banner to be tried again', (
      tester,
    ) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': onList});
      await pumpWithFeeds(tester, api);

      tracker().deliver(created(99));
      await tester.pumpAndSettle();
      await tester.tap(
        _primaryContent(find.text('See 1 new or updated topic')),
      );
      await tester.pumpAndSettle();

      expect(
        _primaryContent(find.text('See 1 new or updated topic')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('refetching the list clears what it is about to contain', (
      tester,
    ) async {
      final controller = ShellController(
        instanceStore: FakeInstanceStore(twoSites),
        api: FakeDiscourseApi(feeds: {'/latest.json': onList}),
        authenticator: FakeAuthenticator(),
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();
      await tester.pump();

      FakeSiteTracker.built.first.deliver(created(99));
      expect(controller.incomingCount('latest'), 1);

      await controller.loadFeed('latest', force: true);

      expect(controller.incomingCount('latest'), 0);
    });

    testWidgets('only the site being read holds a connection open', (
      tester,
    ) async {
      await pumpWithFeeds(tester, FakeDiscourseApi());

      expect(FakeSiteTracker.built, hasLength(1));

      await tester.tap(find.text('DT'));
      await tester.pumpAndSettle();

      expect(FakeSiteTracker.built, hasLength(2));
      expect(FakeSiteTracker.built.first.polling, isFalse);
      expect(FakeSiteTracker.built.last.polling, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('an app coming back to the front reconnects at once', (
      tester,
    ) async {
      await pumpWithFeeds(tester, FakeDiscourseApi());

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(tracker().pollNowCalls, 0);
      expect(tracker().polling, isFalse);

      // Back in front, it is asked immediately rather than waiting out a
      // backoff that started while the connection was dead.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tracker().pollNowCalls, 1);
      expect(tracker().polling, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('live counters', () {
    const me = DiscourseUser(
      id: 7,
      username: 'joffreyj',
      name: 'Joffrey',
      sidebarShowCountOfNewItems: true,
    );

    final bellBadge = find.byKey(UserMenuButton.unreadDotKey);

    Future<FakeSiteTracker> pumpConnected(
      WidgetTester tester, {
      NotificationTotals totals = const NotificationTotals(),
    }) async {
      await pumpShell(
        tester,
        desktop,
        api: FakeDiscourseApi(totals: totals, user: me),
        instances: [
          instance('meta.discourse.org', title: 'Meta').copyWith(user: me),
        ],
        authenticator: FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key',
      );
      await tester.pumpAndSettle();
      return FakeSiteTracker.built.first;
    }

    testWidgets('the account ID is what names the counter channels', (
      tester,
    ) async {
      final tracker = await pumpConnected(tester);

      expect(tracker.userId, 7);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the account avatar uses the Native transparent button', (
      tester,
    ) async {
      await pumpConnected(tester);
      final avatar = tester.widget<DButton>(
        find.byKey(UserMenuButton.avatarKey),
      );
      expect(avatar.variant, DButtonVariant.ghost);
      expect(avatar.tooltip, 'Profile');
      expect(avatar.hasPopup, isTrue);
      expect(avatar.onPressed, isNotNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the bell carries the unread count inside its Native button', (
      tester,
    ) async {
      await pumpConnected(
        tester,
        totals: const NotificationTotals(unreadNotifications: 3),
      );
      expect(
        tester.widget<DButton>(find.byKey(UserMenuButton.bellKey)).variant,
        DButtonVariant.ghost,
      );
      expect(
        find.descendant(
          of: find.byKey(UserMenuButton.bellKey),
          matching: bellBadge,
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(UserMenuButton.avatarKey),
          matching: bellBadge,
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: bellBadge, matching: find.text('3')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a notification arriving marks the bell', (tester) async {
      final tracker = await pumpConnected(tester);

      expect(bellBadge, findsNothing);

      tracker.deliverNotification(const {
        'all_unread_notifications_count': 1,
        'new_personal_messages_notifications_count': 0,
      });
      await tester.pumpAndSettle();

      expect(bellBadge, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'rail pills keep three digits and expose uncapped live counts',
      (tester) async {
        final tracker = await pumpConnected(
          tester,
          totals: const NotificationTotals(unreadNotifications: 4),
        );
        final badge = find.byKey(
          const ValueKey('instance-rail-badge-https://meta.discourse.org'),
        );
        final initial = tester.getRect(badge);
        // A long count may overhang the site icon it sits on by its ring, and
        // no further, whatever size the rail draws its icons at.
        final icon = tester.getSize(
          find.ancestor(of: badge, matching: find.byType(Stack)).first,
        );
        expect(tester.widget(badge), isA<DBadge>());
        expect(initial.height, 14);
        for (final (count, label) in [(129, '129'), (1284, '999+')]) {
          tracker.deliverNotification({
            'all_unread_notifications_count': count,
            'new_personal_messages_notifications_count': 0,
          });
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: badge, matching: find.text(label)),
            findsOneWidget,
          );
          expect(
            tester.widget<DBadge>(badge).semanticLabel,
            '$count unread notifications',
          );
          final bounds = tester.getRect(badge);
          expect(bounds.right, initial.right);
          expect(bounds.height, lessThanOrEqualTo(initial.height));
          expect(bounds.width, lessThanOrEqualTo(icon.width + 4));
          expect(bounds.width, greaterThan(initial.width));
          expect(tester.takeException(), isNull);
        }
        tracker.deliverNotification(const {
          'all_unread_notifications_count': 0,
          'new_personal_messages_notifications_count': 0,
        });
        await tester.pumpAndSettle();
        expect(badge, findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('chat-only activity stays off the notification bell', (
      tester,
    ) async {
      await pumpConnected(
        tester,
        totals: chatNotificationTotals(chatNotifications: 1),
      );

      final railBadge = find.byKey(
        const ValueKey('instance-rail-badge-https://meta.discourse.org'),
      );
      expect(railBadge, findsOneWidget);
      expect(bellBadge, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('reading them somewhere else takes the mark away', (
      tester,
    ) async {
      final tracker = await pumpConnected(
        tester,
        totals: const NotificationTotals(unreadNotifications: 3),
      );

      expect(bellBadge, findsOneWidget);

      tracker.deliverNotification(const {
        'all_unread_notifications_count': 0,
        'new_personal_messages_notifications_count': 0,
      });
      await tester.pumpAndSettle();

      expect(bellBadge, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the counts move with it, not just the mark', (tester) async {
      final tracker = await pumpConnected(
        tester,
        totals: const NotificationTotals(unreadNotifications: 3),
      );
      final railBadge = find.byKey(
        const ValueKey('instance-rail-badge-https://meta.discourse.org'),
      );

      expect(
        find.descendant(of: railBadge, matching: find.text('3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bellBadge, matching: find.text('3')),
        findsOneWidget,
      );

      tracker.deliverNotification(const {
        'all_unread_notifications_count': 5,
        'new_personal_messages_notifications_count': 2,
      });
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: railBadge, matching: find.text('5')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bellBadge, matching: find.text('5')),
        findsOneWidget,
      );
      expect(find.text('2'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('an inactive connected forum keeps its rail count live', (
      tester,
    ) async {
      const firstUrl = 'https://meta.discourse.org';
      const secondUrl = 'https://team.discourse.org';
      final authenticator = FakeAuthenticator()
        ..keys[firstUrl] = 'meta-key'
        ..keys[secondUrl] = 'team-key';
      await pumpShell(
        tester,
        desktop,
        instances: [
          instance('meta.discourse.org', title: 'Meta').copyWith(user: me),
          instance('team.discourse.org', title: 'Team').copyWith(user: me),
        ],
        authenticator: authenticator,
      );

      final inactive = FakeSiteTracker.built.singleWhere(
        (tracker) => tracker.siteUrl == secondUrl,
      );
      expect(inactive.polling, isTrue);
      expect(bellBadge, findsNothing);

      inactive.deliverNotification(const {
        'all_unread_notifications_count': 2,
        'new_personal_messages_notifications_count': 0,
      });
      await tester.pumpAndSettle();

      final railBadge = find.byKey(
        const ValueKey('instance-rail-badge-$secondUrl'),
      );
      expect(
        find.descendant(of: railBadge, matching: find.text('2')),
        findsOneWidget,
      );
      expect(bellBadge, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a filling review queue marks it too', (tester) async {
      final tracker = await pumpConnected(tester);

      expect(bellBadge, findsNothing);

      // Published on a channel of its own, and only to staff.
      tracker.deliverReviewableCounts(const {
        'reviewable_count': 4,
        'unseen_reviewable_count': 2,
      });
      await tester.pumpAndSettle();

      expect(bellBadge, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a site with nobody signed in has no counters to track', (
      tester,
    ) async {
      await pumpShell(tester, desktop);
      await tester.pumpAndSettle();

      expect(FakeSiteTracker.built.first.userId, isNull);
      expect(bellBadge, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('infinite scroll', () {
    final topicList = find.descendant(
      of: primaryTopicList,
      matching: find.byType(SuperListView),
    );

    List<Topic> page(int from, int count) => [
      for (var i = from; i < from + count; i++)
        Topic(id: i, title: 'Topic $i', slug: 'topic-$i'),
    ];

    testWidgets('reaching the end appends the next page', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': page(1, 30),
          '/latest.json?page=1': page(31, 30),
        },
        nextPages: {'/latest.json': '/latest?page=1'},
      );

      await pumpShell(tester, desktop, api: api);
      expect(contentText('Topic 1'), findsOneWidget);
      expect(api.feedPaths, ['/latest.json']);

      // Advance by viewport-sized steps so header height changes cannot skip
      // the first appended row in the virtualized list.
      await tester.scrollUntilVisible(
        find.text('Topic 31'),
        400,
        scrollable: find.descendant(
          of: primaryTopicList,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      expect(api.feedPaths, contains('/latest.json?page=1'));
      expect(find.text('Topic 31'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the next page can be asked for from inside a layout', (
      tester,
    ) async {
      // The caller this stands in for is the load-more handler. A viewport
      // that has to correct its scroll position starts a scroll from inside
      // its own layout, and the notification that comes out of it reaches the
      // handler there — so the controller is asked for a page mid-frame, where
      // marking the tree dirty is an error rather than a rebuild.
      //
      // Re-creating that correction takes a precise pile of geometry;
      // LayoutBuilder puts the call in the same phase directly, which is the
      // part that has to hold.
      final controller = ShellController(
        instanceStore: FakeInstanceStore(twoSites),
        api: FakeDiscourseApi(
          feeds: {
            '/latest.json': page(1, 3),
            '/latest.json?page=1': page(4, 3),
          },
          nextPages: {'/latest.json': '/latest?page=1'},
        ),
        authenticator: FakeAuthenticator(),
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        ShellScope(
          controller: controller,
          child: MaterialApp(
            home: LayoutBuilder(
              builder: (context, _) {
                unawaited(ShellScope.of(context).loadMoreFeed('latest'));
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(controller.currentFeed?.topicIds, hasLength(6));
    });

    testWidgets('a topic repeated across pages is not duplicated', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': page(1, 30),
          '/latest.json?page=1': [...page(30, 1), ...page(31, 5)],
        },
        nextPages: {'/latest.json': '/latest?page=1'},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.drag(topicList, const Offset(0, -6000));
      await tester.pumpAndSettle();
      await tester.drag(topicList, const Offset(0, -6000));
      await tester.pumpAndSettle();

      expect(find.text('Topic 30'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a last page stops further requests', (tester) async {
      final api = FakeDiscourseApi(feeds: {'/latest.json': page(1, 30)});

      await pumpShell(tester, desktop, api: api);
      await tester.drag(topicList, const Offset(0, -6000));
      await tester.pumpAndSettle();

      expect(api.feedPaths, ['/latest.json']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  testWidgets('a response landing after the shell is gone is ignored', (
    tester,
  ) async {
    tester.view.physicalSize = desktop;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gate = Completer<void>();
    final api = FakeDiscourseApi(feeds: const {'/latest.json': []}, gate: gate);

    await tester.pumpWidget(
      DiscourseApp(
        store: FakeInstanceStore(twoSites),
        api: api,
        authenticator: FakeAuthenticator(),
        forumTabs: FakeForumTabStore(),
        initialRootMode: ShellRootMode.forum,
      ),
    );
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  group('opening a topic', () {
    final listed = [
      const Topic(id: 7, title: 'A real topic', slug: 'a-real-topic'),
    ];

    Post post(int id, int number, String body) => Post(
      id: id,
      postNumber: number,
      username: 'joffreyj',
      cooked: '<p>$body</p>',
    );

    TopicPayload detail({
      List<int> stream = const [1],
      Map<int, List<int>> gapsBefore = const {},
      Map<int, List<int>> gapsAfter = const {},
      TopicRecommendations? recommendations,
      TopicNotificationLevel notificationLevel = TopicNotificationLevel.normal,
      bool pinned = false,
      bool unpinned = false,
      bool pinnedGlobally = false,
      bool closed = false,
      bool archived = false,
      bool visible = true,
      bool canCloseTopic = false,
      bool canArchiveTopic = false,
      bool canToggleTopicVisibility = false,
      bool canDeleteTopic = false,
      bool canRecoverTopic = false,
      bool canFlagTopic = false,
      bool canCreatePost = false,
      List<PostActionSummary> topicActions = const [],
      List<Bookmark> bookmarks = const [],
    }) => topicPayload(
      id: 7,
      title: 'A real topic',
      posts: [post(1, 1, 'First post body')],
      stream: stream,
      gapsBefore: gapsBefore,
      gapsAfter: gapsAfter,
      recommendations: recommendations,
      notificationLevel: notificationLevel,
      pinned: pinned,
      unpinned: unpinned,
      pinnedGlobally: pinnedGlobally,
      closed: closed,
      archived: archived,
      visible: visible,
      canCloseTopic: canCloseTopic,
      canArchiveTopic: canArchiveTopic,
      canToggleTopicVisibility: canToggleTopicVisibility,
      canDeleteTopic: canDeleteTopic,
      canRecoverTopic: canRecoverTopic,
      canFlagTopic: canFlagTopic,
      canCreatePost: canCreatePost,
      topicActions: topicActions,
      bookmarks: bookmarks,
    );

    TopicRecommendations suggestedRecommendations(Topic topic) =>
        TopicRecommendations(
          sources: [
            TopicRecommendationSource(
              definition: coreSuggestedTopicRecommendationSource,
              topics: [topic],
            ),
          ],
        );

    for (final target in [12, 30]) {
      testWidgets('a topic row opens directly at post $target after loading', (
        tester,
      ) async {
        final gate = Completer<void>();
        final row = Topic(
          id: 7,
          title: 'Resume reading',
          slug: 'resume-reading',
          highestPostNumber: 30,
          lastReadPostNumber: target - 1,
        );
        final api = FakeDiscourseApi(
          feeds: {
            '/latest.json': [row],
          },
          topicGate: gate,
          topics: {
            7: topicPayload(
              id: 7,
              title: row.title,
              posts: [
                for (var number = 1; number <= 30; number++)
                  post(number, number, 'Body of post $number'),
              ],
            ),
          },
        );
        await pumpShell(tester, desktop, api: api);
        await tester.tap(topicListTitle(row.title));
        await tester.pump();
        expect(topicPostListFinder(), findsNothing);

        gate.complete();
        await tester.pump();
        // Sidebar preferences can finish loading before the stream mounts.
        for (var frame = 0; topicPostListFinder().evaluate().isEmpty; frame++) {
          expect(frame, lessThan(5));
          await tester.pump();
        }
        final targetPost = find.byKey(ValueKey(target));
        expect(targetPost, findsOneWidget);
        final firstTop = tester.getTopLeft(targetPost).dy;
        final viewport = topicReadingViewportRect(tester);
        expect(firstTop, inInclusiveRange(viewport.top, viewport.bottom));
        if (target == 12) expect(firstTop, closeTo(viewport.top, 1));
        for (var frame = 0; frame < 4; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getTopLeft(targetPost).dy, closeTo(firstTop, 1));
        }
        await tester.pumpAndSettle();
        expect(api.topicPostNumbersOpened, isNotEmpty);
        expect(api.topicPostNumbersOpened, everyElement(target));
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    }

    testWidgets(
      'editable topic header saves title and preserves topic metadata',
      (tester) async {
        const tags = [
          TopicTag(id: 8, name: 'design'),
          TopicTag(id: 9, name: 'mobile'),
        ];
        final base = topicPayload(
          id: 7,
          title: 'A real topic',
          posts: [post(1, 1, 'First post body')],
          categoryId: 5,
          tags: tags,
        );
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          topics: {
            7: (detail: base.detail.copyWith(canEdit: true), posts: base.posts),
          },
        );
        const reader = DiscourseUser(id: 1, username: 'reader');
        final authenticator = FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key';

        await pumpShell(
          tester,
          desktop,
          instances: [instance('meta.discourse.org').copyWith(user: reader)],
          api: api,
          authenticator: authenticator,
        );
        await tester.tap(topicListTitle('A real topic'));
        await tester.pumpAndSettle();

        final editor = find.byType(InlineTopicTitleEditor);
        final field = find.byKey(const ValueKey('topic-header-title-field'));
        expect(editor, findsOneWidget);
        expect(field, findsOneWidget);
        expect(
          tester
              .widget<MouseRegion>(
                find.byKey(const ValueKey('topic-header-title-pointer')),
              )
              .cursor,
          SystemMouseCursors.text,
        );

        final editorRect = tester.getRect(editor);
        await tester.tapAt(Offset(editorRect.left + 1, editorRect.center.dy));
        await tester.pump();
        var textField = tester.widget<DInput>(field);
        expect(textField.focusNode?.hasFocus, isTrue);
        expect(textField.controller?.selection.baseOffset, 0);

        await tester.enterText(field, '  Renamed topic  ');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(api.topicsUpdated, [
          {
            'topicId': 7,
            'title': 'Renamed topic',
            'originalTitle': 'A real topic',
          },
        ]);
        final shell = ShellScope.read(tester.element(find.byType(TopicView)));
        expect(shell.currentTopic?.title, 'Renamed topic');
        expect(shell.currentTopic?.categoryId, 5);
        expect(shell.currentTopic?.tags, tags);
        expect(shell.currentContent?.title, 'Renamed topic');
        expect(find.byType(ComposerPanel), findsNothing);
        textField = tester.widget<DInput>(field);
        expect(textField.focusNode?.hasFocus, isFalse);

        await tester.tap(field);
        await tester.enterText(field, ' Renamed topic ');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(api.topicsUpdated, hasLength(1));
        expect(tester.widget<DInput>(field).controller?.text, 'Renamed topic');

        await tester.tap(field);
        await tester.enterText(field, '');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        textField = tester.widget<DInput>(field);
        expect(api.topicsUpdated, hasLength(1));
        expect(textField.controller?.text, '');
        expect(textField.focusNode?.hasFocus, isTrue);
        expect(find.text('A topic title is required.'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('uses a thin scrollbar for topic posts', (tester) async {
      final previous = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          topics: {7: detail()},
        );

        await pumpShell(tester, desktop, api: api);
        await tester.tap(topicListTitle('A real topic'));
        await tester.pumpAndSettle();

        final scrollbar = find.descendant(
          of: find.byType(TopicView),
          matching: find.byType(DScrollBar),
        );
        expect(scrollbar, findsOneWidget);
        expect(
          tester
              .widget<RawScrollbar>(
                find.descendant(
                  of: scrollbar,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is RawScrollbar,
                  ),
                ),
              )
              .thickness,
          4,
        );
      } finally {
        debugDefaultTargetPlatformOverride = previous;
      }
    });

    testWidgets('groups topic status and extra actions in their menus', (
      tester,
    ) async {
      const reader = DiscourseUser(id: 1, username: 'reader');
      const spam = PostFlagType(
        id: 8,
        nameKey: 'spam',
        name: 'Spam',
        description: 'Promotional content',
        appliesTo: ['Topic'],
      );
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: detail(
            pinned: true,
            canCloseTopic: true,
            canFlagTopic: true,
            canCreatePost: true,
            topicActions: const [PostActionSummary(id: 8, canAct: true)],
          ),
        },
        categoryList: const [
          TopicCategory(id: 5, name: 'General', color: '0088CC'),
        ],
        categoryPostActionCatalog: const SitePostActionCatalog(
          topicFlags: [spam],
        ),
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: reader)],
        api: api,
        authenticator: authenticator,
      );
      await ShellScope.read(
        tester.element(primaryMainContent),
      ).loadCategories('https://meta.discourse.org');
      await tester.pumpAndSettle();
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Share topic'), findsNothing);

      for (final tooltip in ['Bookmark this topic', 'More topic actions']) {
        final trigger = tooltip == 'Bookmark this topic'
            ? find.descendant(
                of: find.byKey(const ValueKey('topic-header-bookmark-button')),
                matching: find.byTooltip(tooltip),
              )
            : find.byTooltip(tooltip);
        expect(trigger, findsOneWidget, reason: tooltip);
        var button = find.ancestor(of: trigger, matching: find.byType(DButton));
        if (button.evaluate().isEmpty) {
          button = find.descendant(of: trigger, matching: find.byType(DButton));
        }
        expect(button, findsOneWidget, reason: tooltip);
      }

      expect(
        find.byKey(const ValueKey('topic-header-notification-button')),
        findsOneWidget,
      );
      // Flag and pin live only inside the topic menus, not the header.
      expect(find.byKey(const ValueKey('topic-flag-button')), findsNothing);
      expect(find.byKey(const ValueKey('topic-pin-button')), findsNothing);

      await tester.tap(find.byTooltip('More topic actions'));
      await tester.pumpAndSettle();

      expect(find.text('Unpin topic'), findsOneWidget);
      expect(find.text('Close topic'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-more-actions')));
      await tester.pumpAndSettle();
      expect(find.text('Share topic'), findsOneWidget);
      expect(find.text('Flag topic'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('tool header bookmark opens the matching topic or post menu', (
      tester,
    ) async {
      const reader = DiscourseUser(id: 1, username: 'reader');
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      Future<void> openBookmark(Bookmark bookmark, String title) async {
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          topics: {
            7: detail(bookmarks: [bookmark]),
          },
        );
        await pumpShell(
          tester,
          desktop,
          instances: [instance('meta.discourse.org').copyWith(user: reader)],
          api: api,
          authenticator: authenticator,
        );
        await tester.tap(topicListTitle('A real topic'));
        await tester.pumpAndSettle();
        final action = find.byKey(
          const ValueKey('topic-header-bookmark-button'),
        );
        expect(tester.widget<DButton>(action).variant, DButtonVariant.tool);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      await openBookmark(
        const Bookmark(id: 1, bookmarkableType: 'Topic'),
        'Topic bookmark',
      );
      await openBookmark(
        const Bookmark(id: 2, bookmarkableType: 'Post'),
        'Topic bookmarks',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('topic header omits sharing for signed-in users', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'Reader');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail()},
        user: reader,
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
          ).copyWith(user: reader, config: const SiteConfig.unknown()),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic-share-button')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('post sharing targets that post and can continue elsewhere', (
      tester,
    ) async {
      const reader = DiscourseUser(id: 7, username: 'Reader');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            canCreatePost: true,
            canReplyAsNewTopic: true,
            posts: [
              post(1, 1, 'First post body'),
              post(2, 2, 'Second post body'),
            ],
          ),
        },
        user: reader,
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
          ).copyWith(user: reader, config: const SiteConfig.unknown()),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('post-more-actions-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Share'));
      await tester.pumpAndSettle();

      expect(find.text('Share post #2'), findsOneWidget);
      expect(
        find.text('https://meta.discourse.org/t/a-real-topic/7/2?u=reader'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('topic-share-reply-as-new-topic')),
      );
      await tester.pumpAndSettle();

      final shell = ShellScope.read(tester.element(primaryMainContent));
      expect(shell.visibleComposer, isNotNull);
      expect(
        shell.visibleComposer?.raw,
        'Continue the discussion from [A real topic]'
        '(https://meta.discourse.org/t/a-real-topic/7/2)',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a permitted reader can flag the whole topic', (tester) async {
      const spam = PostFlagType(
        id: 8,
        nameKey: 'spam',
        name: 'Spam',
        description: '<p>This topic is promotional.</p>',
        appliesTo: ['Topic'],
      );
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: detail(
            canFlagTopic: true,
            topicActions: const [PostActionSummary(id: 8, canAct: true)],
          ),
        },
        categoryPostActionCatalog: const SitePostActionCatalog(
          topicFlags: [spam],
        ),
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
          ).copyWith(user: const DiscourseUser(id: 1, username: 'reader')),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Flag topic'));
      await tester.pumpAndSettle();

      expect(find.text('Spam'), findsOneWidget);
      expect(renderedText('This topic is promotional.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('post-flag-submit')));
      await tester.pumpAndSettle();

      expect(api.topicFlagsCreated, [
        (topicId: 7, postActionTypeId: 8, message: null),
      ]);
      await tester.tap(find.byKey(const ValueKey('topic-more-actions')));
      await tester.pumpAndSettle();
      expect(find.text('Flag topic'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('shows the web topic map beneath the opening post', (
      tester,
    ) async {
      final posts = [
        post(1, 1, 'First post body'),
        post(2, 2, 'Second post body'),
        post(3, 3, 'Third post body'),
        post(4, 4, 'Fourth post body'),
      ];
      const participants = [
        TopicParticipant(username: 'sam', name: 'Sam'),
        TopicParticipant(username: 'lee', name: 'Lee'),
        TopicParticipant(username: 'pat', name: 'Pat'),
      ];
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: posts,
            views: 218,
            likeCount: 9,
            participantCount: 6,
            wordCount: 2500,
            participants: participants,
            links: const [
              TopicMapLink(
                url: 'https://discourse.org',
                title: 'Discourse homepage',
              ),
            ],
          ),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('topic-map')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-map-views')), findsOneWidget);
      expect(find.text('218'), findsOneWidget);
      expect(find.text('views'), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-map-likes')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-map-links')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-map-users')), findsOneWidget);
      expect(find.text('5 min'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('topic-map-links')));
      await tester.pumpAndSettle();
      expect(find.text('Discourse homepage'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      testWidgets('opens topic participants from a single avatar group', (
        tester,
      ) async {
        final mobile = platform != TargetPlatform.linux;
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          cards: const {
            'sam': UserCard(username: 'sam', name: 'Sam Starter'),
            'lee': UserCard(username: 'lee', name: 'Lee Baker'),
          },
          siteConfigs: const {
            'https://meta.discourse.org': SiteConfig(
              prioritizeUsernameInUx: false,
            ),
          },
          topics: {
            7: topicPayload(
              id: 7,
              title: 'A real topic',
              posts: [
                for (var number = 1; number <= 4; number++)
                  post(number, number, 'Post $number'),
              ],
              participantCount: 2,
              participants: const [
                TopicParticipant(username: 'sam', name: 'Sam', postCount: 3),
                TopicParticipant(username: 'lee', name: 'Lee', postCount: 1),
              ],
            ),
          },
        );
        await pumpShell(tester, mobile ? phone : desktop, api: api);
        await tester.tap(topicListTitle('A real topic'));
        await tester.pumpAndSettle();

        final avatarButton = find.byTooltip('View participants');
        expect(avatarButton, findsOneWidget);
        final avatars = find.descendant(
          of: avatarButton,
          matching: find.byType(DAvatar),
        );
        expect(avatars, findsNWidgets(2));
        expect(
          tester.getTopLeft(avatars.at(1)).dx -
              tester.getTopLeft(avatars.first).dx,
          18,
        );

        final userCount = find.byKey(const ValueKey('topic-map-users'));
        expect(
          find.descendant(of: userCount, matching: find.byType(DButton)),
          findsNothing,
        );
        await tester.ensureVisible(avatarButton);
        await tester.pumpAndSettle();
        expect(avatarButton.hitTestable(), findsOneWidget);
        final menu = find.byWidgetPredicate(
          (widget) =>
              widget is DDropdownMenuContent &&
              widget.semanticLabel == 'View participants',
        );
        if (mobile) {
          await tester.tap(avatarButton);
          await tester.pumpAndSettle();
        } else {
          final pointer = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(pointer.removePointer);
          await pointer.addPointer(location: Offset.zero);
          final buttonCenter = tester.getCenter(avatarButton);
          final previousFocus = FocusManager.instance.primaryFocus;
          await pointer.moveTo(buttonCenter);
          await tester.pumpAndSettle();
          expect(menu, findsOneWidget);
          expect(FocusManager.instance.primaryFocus, previousFocus);

          await pointer.moveTo(
            Offset(buttonCenter.dx, tester.getTopLeft(avatarButton).dy - 3),
          );
          await tester.pump(const Duration(milliseconds: 75));
          await pointer.moveTo(tester.getCenter(menu));
          await tester.pump(const Duration(milliseconds: 175));
          expect(menu, findsOneWidget);

          await pointer.moveTo(Offset.zero);
          await tester.pump(const Duration(milliseconds: 175));
          await tester.pumpAndSettle();
          expect(menu, findsNothing);
          expect(FocusManager.instance.primaryFocus, previousFocus);

          await pointer.moveTo(buttonCenter);
          await tester.pumpAndSettle();
          await pointer.down(buttonCenter);
          await pointer.up();
          await tester.pumpAndSettle();
          await pointer.moveTo(Offset.zero);
          await tester.pump(const Duration(milliseconds: 175));
          expect(menu, findsOneWidget);
        }
        final sam = find.descendant(of: menu, matching: find.text('Sam'));
        final lee = find.descendant(of: menu, matching: find.text('Lee'));
        expect(tester.getTopLeft(sam).dy, lessThan(tester.getTopLeft(lee).dy));
        expect(
          find.descendant(of: menu, matching: find.text('3 posts')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: menu, matching: find.text('1 post')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Sam, 3 posts'), findsOneWidget);
        final firstRowAvatar = find
            .descendant(of: menu, matching: find.byType(DAvatar))
            .first;
        expect(tester.getSize(firstRowAvatar).width, mobile ? 31.5 : 24);
        expect(
          find.ancestor(of: menu, matching: find.byType(DSheetContent)),
          mobile ? findsOneWidget : findsNothing,
        );
        final row = find.ancestor(
          of: sam,
          matching: find.byType(DDropdownMenuItem),
        );
        final rowBounds = tester.getRect(row);
        expect(rowBounds.height, mobile ? 44.5 : 34);
        if (!mobile) expect(tester.getSize(menu).width, 220);
        await tester.tap(sam);
        await tester.pumpAndSettle();
        expect(api.cardsRequested, ['sam']);
        final card = find.byKey(const ValueKey('user-card-surface'));
        expect(card, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('Sam Starter')),
          findsOneWidget,
        );
        if (!mobile) {
          final cardTopLeft = tester.getTopLeft(card);
          expect(cardTopLeft.dx, closeTo(rowBounds.left, 0.01));
          expect(cardTopLeft.dy, closeTo(rowBounds.bottom + 6, 0.01));

          final lee = find.descendant(of: menu, matching: find.text('Lee'));
          expect(tester.getRect(card).contains(tester.getCenter(lee)), isTrue);
          expect(lee.hitTestable(), findsOneWidget);
          await tester.tap(lee);
          await tester.pumpAndSettle();
          expect(api.cardsRequested, ['sam', 'lee']);
          expect(
            find.descendant(of: card, matching: find.text('Lee Baker')),
            findsOneWidget,
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(card, findsNothing);
          expect(menu, findsOneWidget);

          await tester.tap(sam);
          await tester.pumpAndSettle();
          final openedCard = tester.element(card);
          final cardBounds = tester.getRect(card);
          final exposedCard = Offset(
            cardBounds.right - 12,
            cardBounds.top + 16,
          );
          expect(tester.getRect(menu).contains(exposedCard), isFalse);
          await tester.tapAt(exposedCard);
          await tester.pumpAndSettle();
          expect(menu, findsNothing);
          expect(tester.element(card), same(openedCard));
          expect(
            find.descendant(of: card, matching: find.text('Sam Starter')),
            findsOneWidget,
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(card, findsNothing);
        }
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('shows a hand cursor and expands reflected post links', (
      tester,
    ) async {
      final links = [
        for (var index = 1; index <= 6; index++)
          PostInboundLink(
            url: '/t/source-$index/$index',
            title: 'Source $index',
          ),
        const PostInboundLink(url: '/t/duplicate/99', title: 'Source 1'),
      ];
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: [
              Post(
                id: 1,
                postNumber: 1,
                username: 'joffreyj',
                cooked: '<p>First post body</p>',
                inboundLinks: links,
              ),
            ],
          ),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.text('Source 1'), findsOneWidget);
      expect(find.text('Source 5'), findsOneWidget);
      expect(find.text('Source 6'), findsNothing);
      expect(find.text('1 more link'), findsOneWidget);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(pointer.removePointer);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(tester.getCenter(find.text('Source 1')));
      await tester.pumpAndSettle();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );

      await tester.tap(find.text('1 more link'));
      await tester.pumpAndSettle();

      expect(find.text('Source 6'), findsOneWidget);
      expect(find.text('Source 1'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('renders site emoji in reflected post link titles', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        emojisBySite: const {
          'https://meta.discourse.org': [
            SiteEmoji(name: 'mega', url: '/images/emoji/mega.png'),
          ],
        },
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: const [
              Post(
                id: 1,
                postNumber: 1,
                username: 'joffreyj',
                cooked: '<p>First post body</p>',
                inboundLinks: [
                  PostInboundLink(
                    url: '/t/weekly-updates/99',
                    title: "Keegan's Weekly Updates (2025) :mega:",
                  ),
                ],
              ),
            ],
          ),
        },
      );

      await pumpShell(tester, desktop, api: api);
      replaceEmojiCache(
        MockClient((_) async => http.Response.bytes(emojiPng, 200)),
      );

      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      final emoji = tester.widget<SiteEmojiImage>(find.byType(SiteEmojiImage));
      expect(emoji.name, 'mega');
      expect(
        find.bySemanticsLabel("Keegan's Weekly Updates (2025) :mega:"),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('summarizes top replies and restores the complete stream', (
      tester,
    ) async {
      final first = post(1, 1, 'First post body');
      final second = post(2, 2, 'Ordinary reply');
      final top = post(3, 3, 'Top reply');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: [first, second, top],
            hasSummary: true,
          ),
        },
        summaryTopics: {
          7: topicPayload(id: 7, title: 'A real topic', posts: [first, top]),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      expect(renderedText('Ordinary reply'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('topic-summary-button')));
      await tester.pumpAndSettle();

      expect(api.topicSummariesOpened, [7]);
      expect(renderedText('Ordinary reply'), findsNothing);
      expect(renderedText('Top reply'), findsOneWidget);
      expect(find.text('Show all'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('topic-summary-button')));
      await tester.pumpAndSettle();

      expect(renderedText('Ordinary reply'), findsOneWidget);
      expect(find.text('Summarize'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('prefers the Discourse AI summary over the core summary', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: [post(1, 1, 'First post body')],
            hasSummary: true,
            plugins: PluginData.none.withValue(
              aiSummaryAvailabilityDataKey,
              const AiSummaryAvailability(
                summarizable: true,
                hasCachedSummary: true,
              ),
            ),
          ),
        },
        pluginResponses: const {
          'GET /discourse-ai/summarization/t/7.json': {
            'ai_topic_summary': {
              'summarized_text': 'A concise AI summary.',
              'algorithm': 'test-model',
            },
          },
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      final action = find.byKey(const ValueKey('ai-topic-summary-button'));
      expect(action, findsOneWidget);
      expect(find.byKey(const ValueKey('topic-summary-button')), findsNothing);
      expect(find.text('Summarize'), findsOneWidget);
      await tester.tap(action);
      await tester.pump();
      // Let the native cooking isolate finish outside the fake timer zone.
      await tester.runAsync(() async {
        for (var attempt = 0; attempt < 100; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find
              .text('A concise AI summary.', findRichText: true)
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
      });
      await tester.pumpAndSettle();

      expect(find.text('Topic summary'), findsOneWidget);
      expect(
        find.text('A concise AI summary.', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Generated with test-model'), findsOneWidget);
      expect(
        api.pluginReadPaths.where((path) => path.startsWith('/discourse-ai/')),
        ['/discourse-ai/summarization/t/7.json'],
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a signed-in topic exposes all web notification levels', (
      tester,
    ) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail(notificationLevel: TopicNotificationLevel.tracking)},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: reader),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      final trigger = find.byKey(
        const ValueKey('topic-header-notification-button'),
      );
      expect(trigger, findsOneWidget);
      DIconData triggerIcon() => tester
          .widget<DIcon>(
            find.descendant(of: trigger, matching: find.byType(DIcon)).first,
          )
          .icon;
      expect(triggerIcon(), DIcons.bell);

      await tester.tap(trigger);
      await tester.pumpAndSettle();

      expect(find.text('Topic notifications'), findsNothing);
      expect(find.text('Watching'), findsOneWidget);
      expect(find.text('Every reply and unread count'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byWidgetPredicate(
            (widget) =>
                widget is DDropdownMenuRadioItem<TopicNotificationLevel> &&
                widget.value == TopicNotificationLevel.tracking,
          ),
          matching: find.text('Tracking'),
        ),
        findsOneWidget,
      );
      expect(find.text('Mentions, replies, and unread count'), findsOneWidget);
      expect(find.text('Normal'), findsOneWidget);
      expect(find.text('Mentions and replies only'), findsOneWidget);
      expect(find.text('Muted'), findsOneWidget);
      expect(find.text('No notifications; hidden from Latest'), findsOneWidget);
      final muted = find.byWidgetPredicate(
        (widget) =>
            widget is DDropdownMenuRadioItem<TopicNotificationLevel> &&
            widget.value == TopicNotificationLevel.muted,
      );
      expect(
        tester
            .widgetList<DIcon>(
              find.descendant(of: muted, matching: find.byType(DIcon)),
            )
            .map((icon) => icon.icon),
        contains(DNativeIcons.bellOff),
      );

      await tester.tap(muted);
      await tester.pumpAndSettle();

      expect(api.topicNotificationLevelsUpdated, const [
        (topicId: 7, notificationLevel: TopicNotificationLevel.muted),
      ]);
      expect(
        ShellScope.read(
          tester.element(primaryMainContent),
        ).currentTopic?.notificationLevel,
        TopicNotificationLevel.muted,
      );
      expect(triggerIcon(), DNativeIcons.bellOff);
      debugDefaultTargetPlatformOverride = previousPlatform;
    });

    testWidgets('a rejected notification change restores the confirmed level', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail(notificationLevel: TopicNotificationLevel.tracking)},
        writeFailure: const WriteException(WriteFailure.forbidden),
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: reader),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('topic-header-notification-button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is DDropdownMenuRadioItem<TopicNotificationLevel> &&
              widget.value == TopicNotificationLevel.muted,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        ShellScope.read(
          tester.element(primaryMainContent),
        ).currentTopic?.notificationLevel,
        TopicNotificationLevel.tracking,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('keeps action hover affordances inside the viewport', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: detail(
            canCloseTopic: true,
            canArchiveTopic: true,
            canToggleTopicVisibility: true,
            canDeleteTopic: true,
          ),
        },
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: reader),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(508, 700);
      await tester.pumpAndSettle();

      final trigger = find.byKey(const ValueKey('topic-status-button'));
      await tester.tap(trigger);
      await tester.pumpAndSettle();

      final item = find.byKey(const ValueKey('topic-status-closed'));
      final mouseRegion = tester.widget<MouseRegion>(
        find.descendant(of: item, matching: find.byType(MouseRegion)).first,
      );
      expect(mouseRegion.cursor, SystemMouseCursors.basic);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(pointer.removePointer);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(tester.getCenter(item));
      await tester.pumpAndSettle();
      final row = tester.widget<DecoratedBox>(
        find.descendant(of: item, matching: find.byType(DecoratedBox)).first,
      );
      final decoration = row.decoration as BoxDecoration;
      expect(
        decoration.color,
        DControlStyle.rowHover(DTokens.of(tester.element(item))),
      );

      final menuSurface = find.byType(DDropdownMenuContent);
      expect(menuSurface, findsOneWidget);
      final menuRect = tester.getRect(menuSurface);
      expect(menuRect.left, greaterThanOrEqualTo(10));
      expect(menuRect.top, greaterThanOrEqualTo(10));
      expect(menuRect.right, lessThanOrEqualTo(498));
      expect(menuRect.bottom, lessThanOrEqualTo(690));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'gates status actions by guardian permissions and updates state',
      (tester) async {
        const reader = DiscourseUser(username: 'reader', name: 'Reader');
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          topics: {
            7: detail(
              canCloseTopic: true,
              canArchiveTopic: true,
              canToggleTopicVisibility: true,
            ),
          },
        );
        final authenticator = FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'meta-key';

        await pumpShell(
          tester,
          desktop,
          instances: [
            instance(
              'meta.discourse.org',
              title: 'Discourse Meta',
            ).copyWith(user: reader),
          ],
          api: api,
          authenticator: authenticator,
        );
        await tester.tap(topicListTitle('A real topic'));
        await tester.pumpAndSettle();

        Future<void> choose(String label) async {
          await tester.tap(find.byTooltip('More topic actions'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        await choose('Close topic');
        expect(
          ShellScope.read(
            tester.element(primaryMainContent),
          ).currentTopic?.closed,
          isTrue,
        );
        await choose('Archive topic');
        expect(
          ShellScope.read(
            tester.element(primaryMainContent),
          ).currentTopic?.archived,
          isTrue,
        );
        await choose('Make topic unlisted');
        expect(
          ShellScope.read(
            tester.element(primaryMainContent),
          ).currentTopic?.visible,
          isFalse,
        );
        expect(api.topicStatusesUpdated, const [
          (topicId: 7, status: TopicStatusProperty.closed, enabled: true),
          (topicId: 7, status: TopicStatusProperty.archived, enabled: true),
          (topicId: 7, status: TopicStatusProperty.visible, enabled: false),
        ]);

        await tester.tap(find.byTooltip('More topic actions'));
        await tester.pumpAndSettle();
        expect(find.text('Open topic'), findsOneWidget);
        expect(find.text('Unarchive topic'), findsOneWidget);
        expect(find.text('Make topic visible'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('staff can delete and recover a topic from its action menu', (
      tester,
    ) async {
      const reader = DiscourseUser(
        username: 'moderator',
        name: 'Moderator',
        staff: true,
      );
      final api = FakeDiscourseApi(
        user: reader,
        feeds: {'/latest.json': listed},
        // Staff can always moderate a topic, and so trash rather than
        // withdraw it.
        topics: {7: detail(canCloseTopic: true, canDeleteTopic: true)},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';
      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: reader),
        ],
        api: api,
        authenticator: authenticator,
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More topic actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete topic'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-delete-confirm')));
      await tester.pumpAndSettle();

      final shell = ShellScope.read(tester.element(primaryMainContent));
      expect(api.topicsDeleted, [7]);
      expect(shell.currentTopic?.deletedAt, isNotNull);
      expect(shell.currentTopic?.canRecoverTopic, isTrue);

      await tester.tap(find.byTooltip('More topic actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recover topic'));
      await tester.pumpAndSettle();

      expect(api.topicsRecovered, [7]);
      expect(shell.currentTopic?.deletedAt, isNull);
      expect(shell.currentTopic?.canDeleteTopic, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a personalized topic pin can be dismissed and restored', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      final api = FakeDiscourseApi(
        feeds: const {
          '/latest.json': [
            Topic(
              id: 7,
              title: 'A real topic',
              slug: 'a-real-topic',
              pinned: true,
            ),
          ],
        },
        topics: {7: detail(pinned: true, pinnedGlobally: true)},
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [
          instance(
            'meta.discourse.org',
            title: 'Discourse Meta',
          ).copyWith(user: reader),
        ],
        api: api,
        authenticator: authenticator,
      );
      // A pinned title carries an inline pin marker, so open its card.
      await tester.tap(
        _primaryContent(find.byKey(const ValueKey('topic-card-7'))),
      );
      await tester.pumpAndSettle();

      final trigger = find.byTooltip('More topic actions');
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpin topic'));
      await tester.pumpAndSettle();

      var shell = ShellScope.read(tester.element(primaryMainContent));
      expect(api.topicPinPreferencesUpdated, const [
        (topicId: 7, pinned: false),
      ]);
      expect(shell.currentTopic?.pinned, isFalse);
      expect(shell.currentTopic?.unpinned, isTrue);
      expect(
        shell.store.read<Topic>('https://meta.discourse.org', 7)?.pinned,
        isFalse,
      );

      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin topic'));
      await tester.pumpAndSettle();

      shell = ShellScope.read(tester.element(primaryMainContent));
      expect(api.topicPinPreferencesUpdated, const [
        (topicId: 7, pinned: false),
        (topicId: 7, pinned: true),
      ]);
      expect(shell.currentTopic?.pinned, isTrue);
      expect(shell.currentTopic?.unpinned, isFalse);
      expect(
        shell.store.read<Topic>('https://meta.discourse.org', 7)?.pinned,
        isTrue,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a rejected topic pin change restores the prior preference', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      final api = FakeDiscourseApi(
        feeds: const {
          '/latest.json': [
            Topic(
              id: 7,
              title: 'A real topic',
              slug: 'a-real-topic',
              pinned: true,
            ),
          ],
        },
        topics: {7: detail(pinned: true)},
        writeFailure: const WriteException(WriteFailure.forbidden),
      );
      final authenticator = FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'meta-key';

      await pumpShell(
        tester,
        desktop,
        instances: [instance('meta.discourse.org').copyWith(user: reader)],
        api: api,
        authenticator: authenticator,
      );
      // A pinned title carries an inline pin marker, so open its card.
      await tester.tap(
        _primaryContent(find.byKey(const ValueKey('topic-card-7'))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More topic actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpin topic'));
      await tester.pumpAndSettle();

      final shell = ShellScope.read(tester.element(primaryMainContent));
      expect(shell.currentTopic?.pinned, isTrue);
      expect(shell.currentTopic?.unpinned, isFalse);
      expect(
        shell.store.read<Topic>('https://meta.discourse.org', 7)?.pinned,
        isTrue,
      );
      expect(find.byType(Dismissible), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('ordinary topics do not show personalized pin controls', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'reader');
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail()},
      );

      final instances = [instance('meta.discourse.org').copyWith(user: reader)];
      await pumpShell(
        tester,
        desktop,
        instances: instances,
        api: api,
        authenticator: FakeAuthenticator.signedIn(instances, site: api),
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More topic actions'));
      await tester.pumpAndSettle();
      expect(find.text('Pin topic'), findsNothing);
      expect(find.text('Unpin topic'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('shows a faithful skeleton while the topic is loading', (
      tester,
    ) async {
      final gate = Completer<void>();
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail()},
        topicGate: gate,
      );

      await pumpShell(tester, phone, api: api);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      try {
        await tester.tap(topicListTitle('A real topic'));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('topic-loading-skeleton')),
          findsOneWidget,
        );
        expect(
          tester
              .getSize(
                find.byKey(const ValueKey('topic-loading-skeleton-content')),
              )
              .height,
          greaterThanOrEqualTo(
            tester
                .getSize(find.byKey(const ValueKey('topic-loading-skeleton')))
                .height,
          ),
        );
        final skeletonPosts = minimumHeightDescendants(
          find.byKey(const ValueKey('topic-loading-skeleton')),
          TopicView.minimumPostHeight,
        );
        expect(skeletonPosts, findsWidgets);
        expect(
          tester.getSize(skeletonPosts.first).height,
          greaterThanOrEqualTo(TopicView.minimumPostHeight),
        );
        expect(find.bySemanticsLabel('Loading topic'), findsOneWidget);
        expect(activityIndicators, findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }

      gate.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('topic-loading-skeleton')),
        findsNothing,
      );
      expect(renderedText('First post body'), findsOneWidget);
      final loadedPosts = minimumHeightDescendants(
        find.byType(TopicView),
        TopicView.minimumPostHeight,
      );
      expect(loadedPosts, findsOneWidget);
      expect(
        tester.getSize(loadedPosts.first).height,
        greaterThanOrEqualTo(TopicView.minimumPostHeight),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unread row opens at its first unread post', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            const Topic(
              id: 7,
              title: 'A real topic',
              slug: 'a-real-topic',
              unreadPosts: 5,
              lastReadPostNumber: 5,
              highestPostNumber: 10,
            ),
          ],
        },
        topics: {7: detail()},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(api.topicPostNumbersOpened, [6]);
      expect(
        ShellScope.of(
          tester.element(find.byType(TopicView)),
        ).currentContent?.postNumber,
        6,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    test(
      'an unpositioned topic resumes at the last post the server says was read',
      () async {
        final fixture = await _serverResumeFixture();
        final controller = fixture.controller;
        final api = fixture.api;
        addTearDown(controller.dispose);
        controller.pushContent(
          ContentRoute.topic(
            topicId: _ServerResumeTopicApi.topicId,
            slug: _ServerResumeTopicApi.slug,
            title: _ServerResumeTopicApi.title,
          ),
        );
        await controller.loadTopic(
          _ServerResumeTopicApi.topicId,
          _ServerResumeTopicApi.slug,
        );

        expect(api.topicPostNumbersOpened, [null, 74]);
        expect(controller.currentContent?.postNumber, 74);
        expect(controller.currentPostIds, [
          for (var id = 55; id <= 74; id++) id,
        ]);

        expect(controller.handleBack(canReturnToSidebar: false), isTrue);
        controller.pushContent(
          ContentRoute.topic(
            topicId: _ServerResumeTopicApi.topicId,
            slug: _ServerResumeTopicApi.slug,
            title: _ServerResumeTopicApi.title,
          ),
        );
        await controller.loadTopic(
          _ServerResumeTopicApi.topicId,
          _ServerResumeTopicApi.slug,
        );

        // The cached detail still supplies the target, without another fetch
        // when its positioned window is already held.
        expect(api.topicPostNumbersOpened, [null, 74]);
        expect(controller.currentContent?.postNumber, 74);
      },
    );

    test(
      'an unpositioned reopen resumes past posts read since it was loaded',
      () async {
        final fixture = await _serverResumeFixture(lastRead: 40);
        final controller = fixture.controller;
        final api = fixture.api;
        addTearDown(controller.dispose);
        void openUnpositioned() => controller.pushContent(
          ContentRoute.topic(
            topicId: _ServerResumeTopicApi.topicId,
            slug: _ServerResumeTopicApi.slug,
            title: _ServerResumeTopicApi.title,
          ),
        );

        openUnpositioned();
        await controller.loadTopic(
          _ServerResumeTopicApi.topicId,
          _ServerResumeTopicApi.slug,
        );
        expect(controller.currentContent?.postNumber, 40);

        await controller.markTopicRead(
          _ServerResumeTopicApi.siteUrl,
          _ServerResumeTopicApi.topicId,
          60,
          caughtUp: false,
          readPostNumbers: [
            for (var number = 41; number < 60; number++) number,
          ],
        );
        expect(controller.handleBack(canReturnToSidebar: false), isTrue);
        openUnpositioned();
        await controller.loadTopic(
          _ServerResumeTopicApi.topicId,
          _ServerResumeTopicApi.slug,
        );

        expect(controller.currentContent?.postNumber, 60);
        expect(api.topicPostNumbersOpened.last, 60);
      },
    );

    test(
      'a persisted local topic position wins over the server fallback',
      () async {
        final fixture = await _serverResumeFixture();
        final controller = fixture.controller;
        final api = fixture.api;
        addTearDown(controller.dispose);
        controller.pushContent(
          ContentRoute.topic(
            topicId: _ServerResumeTopicApi.topicId,
            slug: _ServerResumeTopicApi.slug,
            title: _ServerResumeTopicApi.title,
          ),
        );
        controller.saveTopicScrollPost(_ServerResumeTopicApi.topicId, 42);

        await controller.loadTopic(
          _ServerResumeTopicApi.topicId,
          _ServerResumeTopicApi.slug,
        );

        expect(api.topicPostNumbersOpened, [42]);
        expect(controller.currentContent?.postNumber, isNull);
        expect(
          controller.topicScrollPostNumber(_ServerResumeTopicApi.topicId),
          42,
        );
        expect(controller.currentPostIds, [
          for (var id = 23; id <= 42; id++) id,
        ]);
      },
    );

    testWidgets('reading a topic clears its unread count on every list it is '
        'in', (tester) async {
      final unread = [
        const Topic(
          id: 1,
          title: 'Welcome to the forum',
          slug: 'welcome',
          categoryId: 5,
        ),
        const Topic(
          id: 7,
          title: 'A real topic',
          slug: 'a-real-topic',
          unreadPosts: 3,
        ),
      ];
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': unread},
        topics: {7: detail()},
      );

      await pumpShell(tester, desktop, api: api);
      expect(contentText('3'), findsOneWidget);

      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byKey(ContentNavigationControls.backKey));
      await tester.pumpAndSettle();

      expect(contentText('3'), findsNothing);

      final controller = ShellScope.of(
        tester.element(find.byType(InstanceRail)),
      );
      expect(
        controller.store
            .read<Topic>(controller.currentInstance!.url, 7)!
            .hasUnread,
        isFalse,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('back lands where the list was left, not at the top', (
      tester,
    ) async {
      final many = [
        for (var i = 1; i <= 60; i++)
          Topic(id: i, title: 'Topic $i', slug: 'topic-$i'),
      ];
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': many},
        topics: {for (final topic in many) topic.id: detail()},
      );

      await pumpShell(tester, desktop, api: api);

      final list = find.descendant(
        of: primaryTopicList,
        matching: find.byType(Scrollable),
      );
      final row = find.text('Topic 40');
      await tester.scrollUntilVisible(row, 400, scrollable: list);
      await tester.pumpAndSettle();
      expect(contentText('Topic 1'), findsNothing);

      await tester.tap(
        find.ancestor(of: row, matching: find.byType(DItem)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ContentNavigationControls.backKey));
      await tester.pumpAndSettle();

      expect(find.text('Topic 40'), findsOneWidget);
      expect(contentText('Topic 1'), findsNothing);
      expect(
        tester.state<ScrollableState>(list).position.pixels,
        greaterThan(0),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    // A phone has no refresh control, so the failure itself must offer the
    // way back once the network returns.
    for (final (platform, size) in [
      (TargetPlatform.linux, desktop),
      (TargetPlatform.iOS, phone),
    ]) {
      testWidgets('a topic that fails to load says so and retries', (
        tester,
      ) async {
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          topics: <int, TopicPayload>{},
        );

        await pumpShell(tester, size, api: api);
        await tester.tap(topicListTitle('A real topic'));
        await tester.pumpAndSettle();

        expect(find.textContaining("Couldn't load this topic"), findsOneWidget);
        final opened = api.topicsOpened.length;

        api.topics[7] = detail();
        await tester.tap(find.byKey(const ValueKey('topic-load-retry')));
        await tester.pumpAndSettle();

        expect(api.topicsOpened.skip(opened), [7]);
        expect(find.textContaining("Couldn't load this topic"), findsNothing);
        expect(renderedText('First post body'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('a retry that lands after the reader moved on asks nothing', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {
          '/latest.json': [
            ...listed,
            const Topic(id: 8, title: 'Another topic', slug: 'another-topic'),
          ],
        },
        topics: <int, TopicPayload>{},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      final retry = tester
          .widget<DButton>(find.byKey(const ValueKey('topic-load-retry')))
          .onPressed!;

      final controller = ShellScope.read(tester.element(primaryMainContent));
      api.topics[7] = detail();
      final opened = api.topicsOpened.length;
      controller.openTopicFromList(
        const Topic(id: 8, title: 'Another topic', slug: 'another-topic'),
      );
      // The press was drawn for topic 7, which the tab no longer shows.
      retry();
      await tester.pumpAndSettle();

      expect(api.topicsOpened.skip(opened), [8]);
      expect(controller.currentContent?.topicId, 8);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('remaining posts are fetched by ID, not by page', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: detail(stream: [1, 2, 3]),
        },
        postsById: {
          2: post(2, 2, 'Second post body'),
          3: post(3, 3, 'Third post body'),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(api.postFetches, [
        [2, 3],
      ]);
      expect(renderedText('Second post body'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('shows and expands server-provided hidden replies', (
      tester,
    ) async {
      final postGate = Completer<void>();
      final api = FakeDiscourseApi(
        postGate: postGate,
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: [
              post(1, 1, 'First post body'),
              post(4, 4, 'Fourth post body'),
            ],
            stream: const [1, 4],
            gapsBefore: const {
              4: [2, 3],
            },
            postsCount: 4,
          ),
        },
        postsById: {
          2: post(2, 2, 'Hidden second post'),
          3: post(3, 3, 'Hidden third post'),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.text('VIEW 2 HIDDEN REPLIES'), findsOneWidget);
      expect(renderedText('Hidden second post'), findsNothing);
      expect(api.postFetches, isEmpty);

      await tester.tap(find.text('VIEW 2 HIDDEN REPLIES'));
      await tester.pump();
      expect(find.text('LOADING…'), findsNothing);
      expect(find.bySemanticsLabel('Loading more posts'), findsOneWidget);
      expect(find.byType(DSkeleton), findsWidgets);
      expect(renderedText('First post body'), findsOneWidget);
      expect(renderedText('Fourth post body'), findsOneWidget);
      expect(renderedText('Hidden second post'), findsNothing);
      postGate.complete();
      await tester.pumpAndSettle();

      expect(api.postFetches, [
        [2, 3],
      ]);
      expect(find.text('VIEW 2 HIDDEN REPLIES'), findsNothing);
      expect(renderedText('Hidden second post'), findsOneWidget);
      expect(renderedText('Hidden third post'), findsOneWidget);
      expect(
        tester.getTopLeft(renderedText('Hidden second post')).dy,
        lessThan(tester.getTopLeft(renderedText('Fourth post body')).dy),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('shows ordered recommendation sources below the posts', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      addTearDown(() => SharedPreferences.setMockInitialValues({}));
      final recommendations = TopicRecommendations(
        sources: [
          TopicRecommendationSource(
            definition: coreSuggestedTopicRecommendationSource,
            topics: const [
              Topic(
                id: 8,
                title: 'Locations :earth_africa:',
                slug: 'locations',
              ),
            ],
          ),
          TopicRecommendationSource(
            definition: discourseAiRelatedTopicRecommendationSource,
            topics: const [
              Topic(
                id: 9,
                title: 'An AI topic :sparkles:',
                slug: 'an-ai-topic',
              ),
            ],
          ),
          const TopicRecommendationSource(
            definition: TopicRecommendationSourceDefinition(
              id: TopicRecommendationSourceId('test/nearby'),
              label: 'Nearby',
              icon: DIcons.globe,
            ),
            topics: [Topic(id: 10, title: 'A nearby topic', slug: 'nearby')],
          ),
        ],
      );
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        emojisBySite: const {
          'https://meta.discourse.org': [
            SiteEmoji(
              name: 'earth_africa',
              url: 'https://emoji.discourse-cdn.com/twitter/earth_africa.png',
            ),
            SiteEmoji(
              name: 'sparkles',
              url: 'https://emoji.discourse-cdn.com/twitter/sparkles.png',
            ),
          ],
        },
        topics: {
          7: detail(recommendations: recommendations),
          9: topicPayload(
            id: 9,
            title: 'An AI topic :sparkles:',
            posts: [post(9, 1, 'Related topic body')],
          ),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      final tabs = [
        find.text('Suggested'),
        find.text('Related'),
        find.text('Nearby'),
      ];
      for (var index = 0; index < tabs.length; index++) {
        expect(tabs[index], findsOneWidget);
        if (index > 0) {
          expect(
            tester.getCenter(tabs[index]).dx,
            greaterThan(tester.getCenter(tabs[index - 1]).dx),
          );
        }
      }
      expect(
        tester.getTopLeft(tabs.first).dy,
        greaterThan(tester.getBottomLeft(renderedText('First post body')).dy),
      );
      final earth = find.byWidgetPredicate(
        (widget) => widget is SiteEmojiImage && widget.name == 'earth_africa',
      );
      final sparkles = find.byWidgetPredicate(
        (widget) => widget is SiteEmojiImage && widget.name == 'sparkles',
      );
      expect(earth, findsOneWidget);
      expect(sparkles, findsNothing);

      await tester.tap(
        find.byKey(
          const ValueKey('topic-recommendations-tab-discourse-ai/related'),
        ),
      );
      await tester.pumpAndSettle();

      expect(earth, findsNothing);
      expect(sparkles, findsOneWidget);

      final suggestedTab = find.byKey(
        const ValueKey('topic-recommendations-tab-core/suggested'),
      );
      final relatedTab = find.byKey(
        const ValueKey('topic-recommendations-tab-discourse-ai/related'),
      );
      final nearbyTab = find.byKey(
        const ValueKey('topic-recommendations-tab-test/nearby'),
      );
      final switcher = tester.widget<DToggleGroup<TopicRecommendationSourceId>>(
        find.ancestor(
          of: relatedTab,
          matching: find.byType(DToggleGroup<TopicRecommendationSourceId>),
        ),
      );
      expect(switcher.size, DToggleSize.segment);
      expect(switcher.inset, isTrue);
      bool focused(Finder tab) => tester
          .widget<DToggle>(
            find.ancestor(of: tab, matching: find.byType(DToggle)).first,
          )
          .focusNode!
          .hasPrimaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(focused(nearbyTab), isTrue);
      expect(sparkles, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('A nearby topic'), findsOneWidget);
      expect(sparkles, findsNothing);
      expect(focused(nearbyTab), isTrue);

      tester.view.physicalSize = phone;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      // Drag within the readable area; the full viewport also extends behind
      // the header, which can cover its center at large text sizes.
      for (var attempt = 0; suggestedTab.evaluate().isEmpty; attempt++) {
        expect(attempt, lessThan(50));
        await tester.dragFrom(
          topicReadingViewportRect(tester).center,
          const Offset(0, -200),
        );
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(suggestedTab);
      await tester.pumpAndSettle();
      await tester.tap(suggestedTab);
      await tester.pumpAndSettle();
      expect(earth, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(focused(nearbyTab), isTrue);
      expect(nearbyTab.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(focused(relatedTab), isTrue);
      expect(sparkles, findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = desktop;
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();

      final relatedRow = find.byWidgetPredicate(
        (widget) => widget is TopicListRow && widget.topic.id == 9,
      );
      await tester.ensureVisible(relatedRow);
      await tester.pumpAndSettle();
      await tester.tap(relatedRow);
      await tester.pumpAndSettle();

      expect(api.topicsOpened, [7, 9]);
      expect(renderedText('Related topic body'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'shows a single recommendation source without tabs and uses the topic list card',
      (tester) async {
        final recommendations = TopicRecommendations(
          sources: [
            TopicRecommendationSource(
              definition: coreSuggestedTopicRecommendationSource,
              topics: const [
                Topic(
                  id: 8,
                  title: 'A compact suggested topic',
                  slug: 'a-compact-suggested-topic',
                  closed: true,
                ),
                Topic(
                  id: 9,
                  title: 'Another closed suggestion',
                  slug: 'closed',
                  closed: true,
                ),
                Topic(id: 10, title: 'Open suggestion', slug: 'open'),
              ],
            ),
            TopicRecommendationSource(
              definition: discourseAiRelatedTopicRecommendationSource,
            ),
          ],
        );
        final api = FakeDiscourseApi(
          feeds: {'/latest.json': listed},
          topics: {7: detail(recommendations: recommendations)},
        );

        await pumpShell(tester, desktop, api: api);
        await tester.tap(topicListTitle('A real topic').first);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('topic-end-more-topics-panel')),
          findsOneWidget,
        );
        expect(find.text('Suggested'), findsNothing);
        expect(find.text('Related'), findsNothing);
        expect(
          _primaryContent(find.byKey(const ValueKey('topic-card-8'))),
          findsOneWidget,
        );
        final compactTitle = tester.widget<TopicTitle>(
          find.byWidgetPredicate(
            (widget) =>
                widget is TopicTitle &&
                widget.title == 'A compact suggested topic',
          ),
        );
        expect(compactTitle.style?.fontSize, DiscourseTypography.rowTitle);
        expect(compactTitle.style?.fontSize, lessThan(DiscourseTypography.lg));
        final first = tester.widget<DItem>(
          _primaryContent(find.byKey(const ValueKey('topic-card-8'))),
        );
        final second = tester.widget<DItem>(
          _primaryContent(find.byKey(const ValueKey('topic-card-9'))),
        );
        expect(first.closed, isTrue);
        expect(first.closedRuleAbove, isFalse);
        expect(first.closedRuleBelow, isFalse);
        expect(second.closed, isTrue);
        expect(second.closedRuleAbove, isTrue);
        expect(second.closedRuleBelow, isTrue);
        final shell = ShellScope.read(
          tester.element(
            _primaryContent(find.byKey(const ValueKey('topic-card-8'))),
          ),
        );
        final original = recommendations.sources.first.topics;
        Finder rules() => find.descendant(
          of: find.byKey(const ValueKey('topic-end-more-topics-panel')),
          matching: find.byType(DSeparator),
        );
        expect(rules(), findsNothing);
        shell.store.put(
          'https://meta.discourse.org',
          original[1].copyWith(closed: false),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DItem>(
                _primaryContent(find.byKey(const ValueKey('topic-card-9'))),
              )
              .closed,
          isFalse,
        );
        expect(
          tester
              .widget<DItem>(
                _primaryContent(find.byKey(const ValueKey('topic-card-8'))),
              )
              .closedRuleBelow,
          isTrue,
        );
        expect(rules(), findsOneWidget);
        shell.store.put(
          'https://meta.discourse.org',
          original[0].copyWith(closed: false),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DItem>(
                _primaryContent(find.byKey(const ValueKey('topic-card-8'))),
              )
              .closed,
          isFalse,
        );
        expect(rules(), findsNWidgets(2));
        expect(original[0].closed, isTrue);
        expect(original[1].closed, isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('remembers the more topics tab for the forum', (tester) async {
      SharedPreferences.setMockInitialValues({});
      addTearDown(() => SharedPreferences.setMockInitialValues({}));
      final recommendations = TopicRecommendations(
        sources: [
          TopicRecommendationSource(
            definition: coreSuggestedTopicRecommendationSource,
            topics: const [
              Topic(
                id: 8,
                title: 'A suggested topic',
                slug: 'a-suggested-topic',
              ),
            ],
          ),
          TopicRecommendationSource(
            definition: discourseAiRelatedTopicRecommendationSource,
            topics: const [
              Topic(id: 9, title: 'An AI related topic', slug: 'an-ai-topic'),
            ],
          ),
        ],
      );
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail(recommendations: recommendations)},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      expect(find.text('A suggested topic'), findsOneWidget);

      await tester.tap(
        find.byKey(
          const ValueKey('topic-recommendations-tab-discourse-ai/related'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('An AI related topic'), findsOneWidget);
      // The UI intentionally fires this optional preference write without
      // blocking. Read through the same serialized store boundary so the
      // replacement below cannot overtake that write.
      expect(
        await const TopicRecommendationsTabStore().read(
          siteUrl: 'https://meta.discourse.org',
        ),
        discourseAiRelatedTopicRecommendationSourceId,
      );

      await pumpShell(
        tester,
        desktop,
        api: api,
        key: const ValueKey('restored-topics-tab'),
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.text('An AI related topic'), findsOneWidget);
      expect(find.text('A suggested topic'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('falls back when the remembered tab has no topics', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      addTearDown(() => SharedPreferences.setMockInitialValues({}));
      await const TopicRecommendationsTabStore().write(
        siteUrl: 'https://meta.discourse.org',
        sourceId: discourseAiRelatedTopicRecommendationSourceId,
      );
      final recommendations = suggestedRecommendations(
        const Topic(id: 8, title: 'Only suggestion', slug: 'only-suggestion'),
      );
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail(recommendations: recommendations)},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.text('Only suggestion'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('topic-recommendations-tab-discourse-ai/related'),
        ),
        findsNothing,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('gets more topics with the final page of a long topic', (
      tester,
    ) async {
      final recommendations = suggestedRecommendations(
        const Topic(
          id: 8,
          title: 'Suggested at the end',
          slug: 'suggested-end',
        ),
      );
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: detail(stream: [1, 2]),
        },
        postsById: {2: post(2, 2, 'Last post body')},
        postRecommendations: {7: recommendations},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(api.postFetches, [
        [2],
      ]);
      expect(renderedText('Last post body'), findsOneWidget);
      expect(find.text('Suggested at the end'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a topic already held is not refetched', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail()},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(api.topicsOpened, [7]);
      expect(find.byType(TopicView), findsOneWidget);
      expect(primaryTopicList, findsNothing);
      expect(find.byType(InlineTopicTitleEditor), findsNothing);
      expect(
        find.byKey(const ValueKey('topic-header-title-field')),
        findsNothing,
      );
      expect(renderedText('First post body'), findsOneWidget);
      expect(renderedText('<p>'), findsNothing);
      expect(find.byKey(const ValueKey('topic-share-button')), findsNothing);
      final more = tester.widget<DButton>(
        find.byKey(const ValueKey('topic-status-button')),
      );
      expect(more.onPressed, isNull);
      expect(find.text('Close topic'), findsNothing);
      expect(find.text('Archive topic'), findsNothing);
      expect(find.text('Delete topic'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is DButton &&
              widget.tooltip?.startsWith('Topic notifications:') == true,
        ),
        findsNothing,
      );

      await tester.tap(find.byKey(ContentNavigationControls.backKey));
      await tester.pumpAndSettle();

      expect(primaryTopicList, findsOneWidget);
      expect(api.feedPaths, ['/latest.json']);

      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(api.topicsOpened, [7]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('hovering a post leaves its surface unchanged', (tester) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {7: detail()},
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      final background = _postBackground(tester);

      final gesture = await hoverPost(tester);
      expect(_postBackground(tester), background);

      await gesture.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(_postBackground(tester), background);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('whisper posts say so first as news, in a dashed card', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': listed},
        topics: {
          7: topicPayload(
            id: 7,
            title: 'A real topic',
            posts: [
              post(1, 1, 'First post body'),
              const Post(
                id: 2,
                postNumber: 2,
                username: 'sam',
                cooked: '<p>A private aside</p>',
                postType: Post.whisperPostType,
              ),
            ],
            stream: const [1, 2],
          ),
        },
      );

      await pumpShell(tester, desktop, api: api);
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();

      expect(find.dIcon(DIcons.farEyeSlash), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('post-whisper-2')),
          matching: find.text('Whisper, only staff can see this'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('This post is a private whisper'), findsNothing);

      final whisper = tester.widget<RichText>(renderedText('A private aside'));
      expect(whisper.text.style?.fontStyle, isNot(FontStyle.italic));
      expect(
        tester
            .widget<DCard>(find.byKey(const ValueKey('post-news-card-2')))
            .dashedBorder,
        isTrue,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('mega topics', () {
    const topicId = _MegaTopicApi.topicId;
    const slug = _MegaTopicApi.slug;
    const ids = _MegaTopicApi.ids;

    Future<({ShellController controller, _MegaTopicApi api})> open({
      int? postNumber,
    }) async {
      final api = _MegaTopicApi();
      addTearDown(api.close);
      final controller = await _readerController(api);
      addTearDown(controller.dispose);
      // The site's tracker starts after the load settles.
      await pumpEventQueue();
      controller.pushContent(
        ContentRoute.topic(
          topicId: topicId,
          slug: slug,
          title: _MegaTopicApi.title,
          postNumber: postNumber,
        ),
      );
      await controller.loadTopic(topicId, slug, postNumber: postNumber);
      return (controller: controller, api: api);
    }

    test(
      'shows the posts it opened with and pages newer ones by number',
      () async {
        final (:controller, :api) = await open();

        expect(controller.currentPostIds, ids(1, 20));
        expect(controller.currentTopicHasMore, isTrue);
        expect(controller.currentTopicHasEarlier, isFalse);

        await controller.loadMorePosts();

        final page = api.pageRequests.single;
        expect(page.path, '/t/$topicId/posts.json');
        expect(page.queryParameters, {'post_number': '20', 'asc': 'true'});
        expect(controller.currentPostIds, ids(1, 40));
        expect(controller.currentTopicHasMore, isTrue);
      },
    );

    test('pages earlier posts by number until it holds the first', () async {
      final (:controller, :api) = await open(postNumber: 30);

      expect(controller.currentPostIds, ids(25, 44));
      expect(controller.currentTopicHasEarlier, isTrue);

      await controller.loadEarlierPosts();

      expect(api.pageRequests.single.queryParameters, {
        'post_number': '25',
        'asc': 'false',
      });
      expect(controller.currentPostIds, ids(5, 44));

      await controller.loadEarlierPosts();

      expect(controller.currentPostIds, ids(1, 44));
      expect(controller.currentTopicHasEarlier, isFalse);
    });

    test('a progress jump reads around the post number it names', () async {
      final (:controller, :api) = await open();

      expect(
        await controller.jumpToCurrentTopicIndex(
          _MegaTopicApi.highestPostNumber,
        ),
        isTrue,
      );
      await pumpEventQueue();

      expect(api.topicPostNumbersOpened.last, _MegaTopicApi.highestPostNumber);
      expect(
        controller.currentPostIds,
        ids(
          _MegaTopicApi.highestPostNumber - 5,
          _MegaTopicApi.highestPostNumber,
        ),
      );
      // The run now holds the topic's last post id, so the reader is at its
      // end, and can read back from it.
      expect(controller.currentTopicHasMore, isFalse);
      expect(controller.currentTopicHasEarlier, isTrue);
    });

    test(
      'a reload of the opening page keeps the run the reader is in',
      () async {
        final (:controller, :api) = await open(postNumber: 5000);
        expect(controller.currentPostIds, ids(4995, 5014));

        // What a live `created` message reads: the unpositioned opening page.
        FakeSiteTracker.built.single.deliverTopicMessage('/topic/$topicId', {
          'type': 'created',
          'id': _MegaTopicApi.idOf(_MegaTopicApi.highestPostNumber + 1),
        });
        await pumpEventQueue();

        expect(api.topicPostNumbersOpened, [5000, null]);
        expect(controller.currentPostIds, ids(4995, 5014));
        expect(controller.currentTopicHasMore, isTrue);
      },
    );

    test(
      'a newer page that lands after a jump moved the run joins nothing',
      () async {
        final (:controller, :api) = await open();
        final gate = api.pageGate = Completer<void>();

        final paging = controller.loadMorePosts();
        await pumpEventQueue();
        expect(api.pageRequests, hasLength(1));
        controller.openCurrentTopicPost(5000);
        await pumpEventQueue();
        expect(controller.currentPostIds, ids(4995, 5014));

        gate.complete();
        await paging;

        expect(controller.currentTopic?.stream, ids(4995, 5014));
        expect(controller.currentPostIds, ids(4995, 5014));
      },
    );
  });
}

/// A topic past TopicView::MEGA_TOPIC_POSTS_COUNT, answered as core answers
/// one: a page of posts and its last post's id, with no stream of post ids.
/// Pages past that read go through the real client, so each test reads the
/// request it sent.
final class _MegaTopicApi extends FakeDiscourseApi {
  _MegaTopicApi() : super(feeds: const {'/latest.json': []});

  static const topicId = 4242;
  static const slug = 'a-mega-topic';
  static const title = 'A mega topic';
  static const highestPostNumber = 12000;

  /// Post ids run apart from post numbers, as they do on any busy site.
  static int idOf(int postNumber) => 700000 + postNumber;

  static List<int> ids(int first, int last) => [
    for (var number = first; number <= last; number++) idOf(number),
  ];

  static Map<String, Object?> _wirePost(int number) => {
    'id': idOf(number),
    'post_number': number,
    'username': 'reader',
    'cooked': '<p>Post $number body</p>',
  };

  final pageRequests = <Uri>[];
  Completer<void>? pageGate;

  // TopicView#filter_posts_by_post_number: a chunk past the named post, the
  // nearest first, so an earlier page arrives newest first.
  late final _client = DiscourseApi(
    client: MockClient((request) async {
      pageRequests.add(request.url);
      await pageGate?.future;
      final from = int.parse(request.url.queryParameters['post_number']!);
      final numbers = request.url.queryParameters['asc'] == 'true'
          ? [
              for (
                var n = from + 1;
                n <= highestPostNumber && n <= from + 20;
                n++
              )
                n,
            ]
          : [for (var n = from - 1; n >= 1 && n >= from - 20; n--) n];
      return http.Response(
        jsonEncode({
          'post_stream': {
            'posts': [for (final number in numbers) _wirePost(number)],
          },
        }),
        200,
      );
    }),
  );

  @override
  void close() {
    super.close();
    _client.close();
  }

  @override
  Future<TopicPayload> topic({
    required String siteUrl,
    required String slug,
    required int id,
    int? postNumber,
    bool summary = false,
    String? apiKey,
    String? clientId,
    Future<void>? abortTrigger,
  }) async {
    topicsOpened.add(id);
    topicPostNumbersOpened.add(postNumber);
    // TopicView#filter_posts_near: a quarter of a chunk before the post.
    final first = postNumber == null || postNumber <= 5 ? 1 : postNumber - 5;
    return TopicDetail.parse({
      'id': id,
      'title': title,
      'posts_count': highestPostNumber,
      'highest_post_number': highestPostNumber,
      'post_stream': {
        'isMegaTopic': true,
        'lastId': idOf(highestPostNumber),
        'posts': [
          for (
            var number = first;
            number < first + 20 && number <= highestPostNumber;
            number++
          )
            _wirePost(number),
        ],
      },
    }, siteUrl);
  }

  @override
  Future<List<Post>> postsFromNumber({
    required String siteUrl,
    required int topicId,
    required int postNumber,
    required bool ascending,
    String? apiKey,
    String? clientId,
  }) => _client.postsFromNumber(
    siteUrl: siteUrl,
    topicId: topicId,
    postNumber: postNumber,
    ascending: ascending,
    apiKey: apiKey,
    clientId: clientId,
  );
}

final class _ServerResumeTopicApi extends FakeDiscourseApi {
  _ServerResumeTopicApi({this.lastRead = lastPostNumber})
    : super(
        user: const DiscourseUser(username: 'reader'),
        feeds: const {'/latest.json': []},
      );

  static const siteUrl = 'https://dev.discourse.org';
  static const topicId = 172164;
  static const lastPostNumber = 74;
  static const slug = 'the-doerr-diaries-2026';
  static const title = 'The Doerr Diaries - 2026';

  final int lastRead;

  @override
  Future<TopicPayload> topic({
    required String siteUrl,
    required String slug,
    required int id,
    int? postNumber,
    bool summary = false,
    String? apiKey,
    String? clientId,
    Future<void>? abortTrigger,
  }) async {
    topicsOpened.add(id);
    topicPostNumbersOpened.add(postNumber);
    final first = postNumber == null || postNumber <= 20 ? 1 : postNumber - 19;
    return TopicDetail.parse({
      'id': id,
      'title': title,
      'last_read_post_number': lastRead,
      'highest_post_number': lastPostNumber,
      // The reported topic has one small-action stream row outside its
      // ordinary post count.
      'posts_count': 73,
      'post_stream': {
        'stream': [
          for (var number = 1; number <= lastPostNumber; number++) number,
        ],
        'posts': [
          for (var number = first; number < first + 20; number++)
            {
              'id': number,
              'post_number': number,
              'username': 'reader',
              'cooked': '<p>Post $number body</p>',
            },
        ],
      },
    }, siteUrl);
  }
}

Future<({ShellController controller, _ServerResumeTopicApi api})>
_serverResumeFixture({
  int lastRead = _ServerResumeTopicApi.lastPostNumber,
}) async {
  final api = _ServerResumeTopicApi(lastRead: lastRead);
  return (controller: await _readerController(api), api: api);
}

/// A signed-in reader of [_ServerResumeTopicApi.siteUrl], with no widgets.
Future<ShellController> _readerController(FakeDiscourseApi api) async {
  final authenticator = FakeAuthenticator()
    ..keys[_ServerResumeTopicApi.siteUrl] = 'key';
  final controller = ShellController(
    instanceStore: FakeInstanceStore([
      instance(
        'dev.discourse.org',
      ).copyWith(user: const DiscourseUser(username: 'reader')),
    ]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    trackers: FakeSiteTracker.reset(),
  );
  await controller.load();
  return controller;
}

class _FailingNewTopicMetadataApi extends FakeDiscourseApi {
  _FailingNewTopicMetadataApi({required super.user})
    : super(
        feeds: const {'/latest.json': []},
        categoryList: const [category],
        composerCapabilities: const TopicComposerCapabilities(
          canTagTopics: true,
        ),
      );

  static const category = TopicCategory(
    id: 5,
    name: 'Support',
    color: '0088CC',
    permission: 1,
  );

  bool failCapabilities = false;
  bool failCategoryLoad = false;
  Completer<void>? capabilityGate;

  @override
  Future<CategoryLoadResult> loadCategories({
    required String siteUrl,
    String? apiKey,
    String? clientId,
    int page = 1,
  }) async {
    if (failCategoryLoad) {
      throw SiteLookupException(SiteLookupFailure.unreachable, siteUrl);
    }
    return super.loadCategories(
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
      page: page,
    );
  }

  @override
  Future<List<TopicCategory>> categories({
    required String siteUrl,
    String? apiKey,
    String? clientId,
    int page = 1,
  }) async {
    categoryRequests.add(siteUrl);
    throw SiteLookupException(SiteLookupFailure.unreachable, siteUrl);
  }

  @override
  Future<TopicComposerCapabilities> topicComposerCapabilities({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async {
    final capabilities = await super.topicComposerCapabilities(
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );
    await capabilityGate?.future;
    if (failCapabilities) {
      throw SiteLookupException(SiteLookupFailure.unreachable, siteUrl);
    }
    return capabilities;
  }
}

/// The passive surface supplied by the post's Native card, when present.
Color _postBackground(WidgetTester tester) {
  final cards = find.ancestor(
    of: renderedText('First post body'),
    matching: find.byType(DCard),
  );
  return cards.evaluate().isEmpty
      ? Colors.transparent
      : tester.widget<DCard>(cards.first).backgroundColor ?? Colors.transparent;
}

Future<void> _openNewTopic(WidgetTester tester) async {
  final button = find.byKey(TopicCreateButton.buttonKey).hitTestable();
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  }
}

Future<void> _revealTopicTags(WidgetTester tester) async {
  final overflow = find.byKey(const ValueKey('topic-row-tag-overflow'));
  if (overflow.evaluate().isNotEmpty) {
    await tester.tap(overflow.first);
    await tester.pumpAndSettle();
  }
}

double _inlineTitleGap(WidgetTester tester, Finder title) {
  final padding = find
      .descendant(
        of: title,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Padding &&
              w.padding == const EdgeInsetsDirectional.only(start: 6),
        ),
      )
      .first;
  final box = tester.renderObject<RenderBox>(padding);
  return (box.localToGlobal(const Offset(6, 0)) -
          box.localToGlobal(Offset.zero))
      .dx;
}

Finder _primaryContent(Finder finder) =>
    find.descendant(of: primaryMainContent, matching: finder);
