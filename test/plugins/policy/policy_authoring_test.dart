import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/composer_upload.dart'
    show ComposerUploadFile;
import 'package:discourse_native/src/plugins/policy/policy_builder.dart';
import 'package:discourse_native/src/plugins/policy/policy_composer.dart';
import 'package:discourse_native/src/plugins/policy/policy_data.dart';
import 'package:discourse_native/src/plugins/policy/policy_definition.dart';
import 'package:discourse_native/src/plugins/policy/policy_groups.dart';
import 'package:discourse_native/src/plugins/policy/policy_preferences.dart';
import 'package:discourse_native/src/shell/composer/controller.dart'
    show ReplyComposerTarget;
import 'package:discourse_native/src/shell/composer/panel.dart'
    show ComposerRichBodyEditor;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('email preference owns its payload and preserves partial updates', () {
    const codec = PolicyEmailCodec();
    final away = codec.decode({
      'user_option': {'policy_email_frequency': 'when_away'},
    }, null);
    expect(away.payload, {'policy_email_frequency': 'when_away'});
    expect(
      codec.decode({
        'user_option': {'timezone': 'UTC'},
      }, away),
      away,
    );
    expect(
      codec.decode({
        'user_option': {'policy_email_frequency': 'new-option'},
      }, null).payload,
      {'policy_email_frequency': 'never'},
    );
  });

  testWidgets('phone policy skeleton keeps the sheet and footer in place', (
    tester,
  ) async {
    final groups = Completer<List<PolicyGroup>>();
    PolicyDefinition? result;
    await _mountPhonePolicyLauncher(
      tester,
      loadGroups: () => groups.future,
      onClose: (value) => result = value,
    );
    await tester.tap(find.text('Open policy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final sheet = find.byType(DSheetContent);
    final insert = find.widgetWithText(DButton, 'Insert');
    expect(find.byType(DSkeletonRegion), findsOneWidget);
    expect(tester.widget<DButton>(insert).onPressed, isNull);
    final sheetBounds = tester.getRect(sheet);
    final insertBounds = tester.getRect(insert);
    expect(sheetBounds.top, 59 + DSpacing.sm);
    expect(sheetBounds.bottom, 932);
    expect(find.byType(DModalHeaderAction), findsNothing);

    groups.complete(const [PolicyGroup(41, 'crew', false)]);
    await tester.pumpAndSettle();
    expect(find.byType(DSkeletonRegion), findsNothing);
    expect(tester.getRect(sheet), sheetBounds);
    expect(tester.getRect(insert), insertBounds);
    final versionBounds = tester.getRect(
      find.widgetWithText(DInput, 'Version'),
    );
    await tester.tap(find.text('Select options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('crew'));
    await tester.tap(find.text('Create Policy'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.widgetWithText(DInput, 'Version')),
      versionBounds,
    );
    await tester.tap(find.text('Insert'));
    await tester.pumpAndSettle();
    expect(result?.audienceGroups, ['crew']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone policy retries in place and ignores a dismissed load', (
    tester,
  ) async {
    final retry = Completer<List<PolicyGroup>>();
    var requests = 0;
    await _mountPhonePolicyLauncher(
      tester,
      loadGroups: () async {
        if (++requests == 1) throw StateError('lookup failed');
        return retry.future;
      },
    );
    await tester.tap(find.text('Open policy'));
    await tester.pumpAndSettle();
    final sheet = find.byType(DSheetContent);
    final sheetBounds = tester.getRect(sheet);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(requests, 2);
    expect(find.byType(DSkeletonRegion), findsOneWidget);
    expect(tester.getRect(sheet), sheetBounds);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    retry.complete(const [PolicyGroup(41, 'crew', false)]);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('builder requires groups and preserves every configured field', (
    tester,
  ) async {
    PolicyDefinition? saved;
    final initial = PolicyDefinition(
      audienceGroups: const ['crew'],
      version: 'v2',
      renewal: const PolicyRenewByCalendar(PolicyCalendarInterval.quarterly),
      reminder: PolicyReminder.weekly,
      renewStartDate: '2026-11-01',
      acceptLabel: 'I agree',
      revokeLabel: 'Withdraw',
      targetGroup: 'qualified',
      privateStatistics: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => Scaffold(body: child),
        home: SizedBox(
          width: 500,
          height: 800,
          child: PolicyBuilder(
            initial: initial,
            groups: const [
              PolicyGroup(41, 'crew', false),
              PolicyGroup(42, 'qualified', false),
            ],
            isCurrent: () => true,
            onClose: (value) => saved = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(saved!.attributes, initial.attributes);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => Scaffold(body: child),
        home: SizedBox(
          height: 800,
          child: PolicyBuilder(
            key: UniqueKey(),
            initial: PolicyDefinition(audienceGroups: const []),
            groups: const [],
            isCurrent: () => true,
            onClose: (_) => fail('invalid policy must not save'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pump();
    expect(find.text('Choose at least one group.'), findsOneWidget);
  });

  testWidgets('retired builder cannot apply its settings', (tester) async {
    var current = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => Scaffold(body: child),
        home: SizedBox(
          height: 800,
          child: PolicyBuilder(
            initial: PolicyDefinition(audienceGroups: const ['crew']),
            groups: const [PolicyGroup(41, 'crew', false)],
            isCurrent: () => current,
            onClose: (_) => fail('retired editor saved'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    current = false;
    await tester.tap(find.text('Save changes'));
    await tester.pump();
    expect(
      find.text(
        'The policy changed while its settings were open. Open the settings again.',
      ),
      findsOneWidget,
    );
  });

  for (final reminder in [false, true]) {
    testWidgets(
      'persisted unsupported disable is explained (reminder: $reminder)',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => Scaffold(body: child),
            home: SizedBox(
              height: 800,
              child: PolicyBuilder(
                persistedDefinition: PolicyDefinition(
                  audienceGroups: const ['crew'],
                  reminder: reminder
                      ? PolicyReminder.daily
                      : PolicyReminder.none,
                  renewal: reminder
                      ? const PolicyNoRenewal()
                      : const PolicyRenewByCalendar(
                          PolicyCalendarInterval.monthly,
                        ),
                ),
                initial: PolicyDefinition(
                  audienceGroups: const ['crew'],
                  reminder: reminder
                      ? PolicyReminder.daily
                      : PolicyReminder.none,
                  renewal: reminder
                      ? const PolicyNoRenewal()
                      : const PolicyRenewByCalendar(
                          PolicyCalendarInterval.monthly,
                        ),
                ),
                groups: const [PolicyGroup(41, 'crew', false)],
                isCurrent: () => true,
                onClose: (_) => fail('unsupported transition saved'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (reminder) {
          tester
              .widget<DSelect<PolicyReminder>>(
                find.byType(DSelect<PolicyReminder>),
              )
              .onChanged!(PolicyReminder.none);
        } else {
          tester
              .widget<DSelect<String>>(find.byType(DSelect<String>).first)
              .onChanged!('none');
        }
        await tester.pump();
        await tester.tap(find.text('Save changes'));
        await tester.pump();
        expect(
          find.text(
            reminder
                ? 'This site does not support turning off an existing policy reminder. Keep a reminder selected.'
                : 'This site does not support turning off existing calendar renewal. Choose a renewal schedule.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Policy rich-body edits preserve the wrapper for all separators and body forms',
    (tester) async {
      for (final variant in [
        (separator: '\n', body: 'hello', tight: false),
        (separator: '\r\n', body: 'hello', tight: false),
        (separator: '\n', body: '', tight: false),
        (separator: '\n', body: '', tight: true),
        (separator: '\r\n', body: '', tight: true),
      ]) {
        late ComposerController composer;
        final state = ComposerPluginState(
          siteSettings: PluginData.none.withValue(
            policySettingsKey,
            const PolicySettings(enabled: true),
          ),
          freshCurrentUser: PluginData.none.withValue(
            policyCurrentUserKey,
            const PolicyCurrentUser(canCreate: true),
          ),
        );
        final policy = PolicyComposerPolicy(
          ComposerSyntaxPolicyContext(
            siteUrl: 'https://example.test',
            isPluginTarget: false,
            isEdit: false,
            initialState: state,
            readState: () => state,
            readEditor: () => composer,
          ),
        );
        composer = ComposerController(
          const ReplyComposerTarget(
            siteUrl: 'https://example.test',
            topicId: 1,
            slug: 'topic',
            topicTitle: 'Topic',
            privateMessageTopic: false,
          ),
          syntaxPolicies: [policy],
          imageUploader:
              (file, {required onProgress, required abortTrigger}) async =>
                  const ComposerUploadResult(
                    id: 1,
                    originalFilename: 'new.png',
                    shortUrl: 'upload://new',
                    url: 'https://example.test/new.png',
                    width: 100,
                    height: 80,
                  ),
        );
        addTearDown(composer.dispose);
        final source = [
          'Before',
          '',
          '[policy groups="crew" version="v2"]',
          if (!variant.tight) variant.body,
          '[/policy]',
          '',
          'After',
        ].join(variant.separator);
        composer.text.text = source;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => Scaffold(body: child),
            home: SizedBox(
              height: 500,
              child: ComposerEditor(
                composer: composer,
                hintText: '',
                textStyle: const TextStyle(fontSize: 16),
                hintStyle: const TextStyle(fontSize: 16),
                autofocus: false,
                enableDropTarget: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Policy'), findsOneWidget);
        final body = tester
            .widget<ComposerRichBodyEditor>(find.byType(ComposerRichBodyEditor))
            .composer;
        expect(body.value.text, variant.body, reason: "$variant");
        if (variant.tight) {
          body.addFiles([
            ComposerUploadFile(
              name: 'new.png',
              length: () async => 3,
              openRead: () => Stream.value([1, 2, 3]),
            ),
          ], 0);
          await tester.pumpAndSettle();
          expect(
            const PolicySourceCodec().find(composer.value.text).single.body,
            contains('upload://new'),
          );
          expect(body.isCurrent, isTrue);
        }
        body.text.text = 'updated body';
        await tester.pump();
        expect(
          composer.value.text,
          contains('[policy groups="crew" version="v2"]'),
        );
        expect(
          composer.value.text,
          [
            'Before',
            '',
            '[policy groups="crew" version="v2"]',
            'updated body',
            '[/policy]',
            '',
            'After',
          ].join(variant.separator),
        );
        expect(
          composer.value.text,
          endsWith('[/policy]${variant.separator}${variant.separator}After'),
        );
        body.text.text = '';
        body.text.text = 'second edit';
        expect(
          composer.value.text,
          contains(
            '${variant.separator}second edit${variant.separator}[/policy]',
          ),
        );
        expect(body.history.undo(), isTrue);
        expect(body.history.redo(), isTrue);
        expect(
          composer.value.text,
          contains(
            '${variant.separator}second edit${variant.separator}[/policy]',
          ),
        );
        expect(body.isCurrent, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}

Future<void> _mountPhonePolicyLauncher(
  WidgetTester tester, {
  required Future<List<PolicyGroup>> Function() loadGroups,
  ValueChanged<PolicyDefinition?>? onClose,
}) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  tester.view.viewPadding = const FakeViewPadding(top: 59);
  tester.view.padding = const FakeViewPadding(top: 59);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark.copyWith(platform: TargetPlatform.iOS),
      home: Scaffold(
        body: Builder(
          builder: (context) => DButton(
            label: const Text('Open policy'),
            onPressed: () async {
              final result = await showPolicyBuilder(
                context,
                initial: PolicyDefinition(audienceGroups: const []),
                loadGroups: loadGroups,
                isCurrent: () => true,
                insert: true,
                persistedDefinition: null,
              );
              onClose?.call(result);
            },
          ),
        ),
      ),
    ),
  );
}
