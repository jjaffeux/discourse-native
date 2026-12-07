import 'dart:convert';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/data/groups_api.dart';
import 'package:discourse_native/src/models/discourse_model_codec.dart';
import 'package:discourse_native/src/models/group.dart';
import 'package:discourse_native/src/models/group_route.dart';
import 'package:discourse_native/src/plugin_api/plugin_registry.dart';
import 'package:discourse_native/src/shell/group_page.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final (staff, admin, capability) in [
    (false, false, false),
    (true, true, false),
    (false, false, true),
    (true, true, true),
  ]) {
    testWidgets('automatic membership domains staff=$staff admin=$admin '
        'capability=$capability saves only permitted changes', (tester) async {
      final server = _GroupServer(
        staff: staff,
        admin: admin,
        automatic: false,
        subsection: GroupRoute.membership,
      );
      const field = 'automatic_membership_email_domains';
      server.group['can_admin_group'] = capability;
      server.group['is_group_owner'] = true;
      server.group[field] = 'old.example';
      addTearDown(server.transport.close);
      await server.pump(tester);
      final input = tester.widget<DInput>(_field(field));
      expect(input.enabled, capability);
      if (capability) {
        await tester.ensureVisible(_field(field));
        await tester.enterText(_field(field), 'new.example');
        await tester.pumpAndSettle();
      } else {
        input.controller!.text = 'new.example';
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DButton>(
                find.byKey(const ValueKey('save-group-membership')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.widgetWithText(DSwitchTile, 'Members can leave'));
        await tester.pumpAndSettle();
      }
      await server.save(tester);
      expect(
        server.writes.single,
        capability
            ? containsPair(field, 'new.example')
            : isNot(contains(field)),
      );
      expect(server.group[field], capability ? 'new.example' : 'old.example');
      await server.pump(tester);
      expect(
        tester.widget<DInput>(_field(field)).controller!.text,
        capability ? 'new.example' : 'old.example',
      );
      if (capability) {
        await tester.ensureVisible(_field(field));
        await tester.enterText(_field(field), '');
        await tester.pumpAndSettle();
        await server.save(tester);
        expect(server.writes.last, containsPair(field, ''));
        await server.pump(tester);
        expect(tester.widget<DInput>(_field(field)).controller!.text, '');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('automatic membership capability rebinds a retained form', (
    tester,
  ) async {
    final server = _GroupServer(
      staff: false,
      admin: false,
      automatic: false,
      subsection: GroupRoute.membership,
    );
    const field = 'automatic_membership_email_domains';
    server.group[field] = 'old.example';
    addTearDown(server.transport.close);
    await server.pump(tester, replacePage: false);
    final previous = tester.widget<DInput>(_field(field));
    expect(previous.enabled, isTrue);
    await tester.ensureVisible(_field(field));
    await tester.enterText(_field(field), 'unsaved.example');
    await tester.pumpAndSettle();
    server.group['can_admin_group'] = false;
    await server.pump(tester, replacePage: false);
    final disabled = tester.widget<DInput>(_field(field));
    expect(disabled.enabled, isFalse);
    expect(disabled.controller, isNot(same(previous.controller)));
    expect(disabled.controller!.text, 'old.example');
    disabled.controller!.text = 'withheld.example';
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DButton>(find.byKey(const ValueKey('save-group-membership')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.widgetWithText(DSwitchTile, 'Members can leave'));
    await tester.pumpAndSettle();
    await server.save(tester);
    expect(server.writes.single, isNot(contains(field)));
    expect(server.group[field], 'old.example');
    server.group['can_admin_group'] = true;
    await server.pump(tester, replacePage: false);
    final enabled = tester.widget<DInput>(_field(field));
    expect(enabled.enabled, isTrue);
    expect(enabled.controller, isNot(same(disabled.controller)));
    expect(enabled.controller!.text, 'old.example');
    await tester.ensureVisible(_field(field));
    await tester.enterText(_field(field), 'restored.example');
    await tester.pumpAndSettle();
    await server.save(tester);
    expect(server.writes.last, containsPair(field, 'restored.example'));
    await server.pump(tester, replacePage: false);
    expect(
      tester.widget<DInput>(_field(field)).controller!.text,
      'restored.example',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'group permission fields reject invalid lists and keep saved IDs',
    (tester) async {
      for (final (subsection, field) in [
        (GroupRoute.membership, 'associated_group_ids'),
        (GroupRoute.categories, 'watching_category_ids'),
        (GroupRoute.categories, 'tracking_category_ids'),
        (GroupRoute.categories, 'watching_first_post_category_ids'),
        (GroupRoute.categories, 'regular_category_ids'),
        (GroupRoute.categories, 'muted_category_ids'),
      ]) {
        final server = _GroupServer(
          staff: true,
          admin: true,
          provider: true,
          automatic: false,
          subsection: subsection,
        );
        addTearDown(server.transport.close);
        final size = Size(
          defaultTargetPlatform == TargetPlatform.iOS ? 390 : 1000,
          1300,
        );

        for (final invalid in ['oops', '12, 35x']) {
          server.group[field] = [12, 34];
          final writesBefore = server.writes.length;
          await server.pump(tester, size: size);
          final input = _field(field);
          await tester.ensureVisible(input);
          await tester.enterText(input, invalid);
          await tester.pumpAndSettle();
          final save = find.byKey(ValueKey('save-group-$subsection'));
          await tester.ensureVisible(save);
          await tester.runAsync(() async {
            await tester.tap(save);
            await pumpEventQueue();
          });
          await tester.pumpAndSettle();
          expect(
            server.writes,
            hasLength(writesBefore),
            reason: '$field: $invalid',
          );
          expect(server.group[field], [12, 34]);
          final rejected = tester.widget<DInput>(input);
          expect(rejected.controller!.text, invalid);
          expect(rejected.errorText, isNotNull);
          await tester.ensureVisible(input);
          await tester.enterText(input, '12, 35');
          await tester.pumpAndSettle();
          expect(tester.widget<DInput>(input).errorText, isNull);
          await server.save(tester);
          expect(
            server.writes,
            hasLength(writesBefore + 1),
            reason: '$field: $invalid',
          );
          expect(server.writes.last[field], [
            12,
            35,
          ], reason: '$field: $invalid');
          await server.pump(tester, size: size);
          expect(tester.widget<DInput>(input).controller!.text, '12,35');
          await tester.ensureVisible(input);
          await tester.enterText(input, '');
          await tester.pumpAndSettle();
          await server.save(tester);
          expect(
            server.writes,
            hasLength(writesBefore + 2),
            reason: '$field: $invalid',
          );
          expect(
            server.writes.last[field],
            isEmpty,
            reason: '$field: $invalid',
          );
          await server.pump(tester, size: size);
          expect(tester.widget<DInput>(input).controller!.text, '');
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
  );
  for (final (admin, provider, automatic) in [
    (false, true, false),
    (true, false, false),
    (true, true, false),
  ]) {
    testWidgets(
      'associated IDs admin=$admin provider=$provider automatic=$automatic respects serialized capability on save/reload',
      (tester) async {
        final server = _GroupServer(
          staff: admin,
          admin: admin,
          provider: provider,
          automatic: automatic,
          subsection: GroupRoute.membership,
        );
        addTearDown(server.transport.close);
        await server.pump(tester);
        final input = tester.widget<DInput>(_field('associated_group_ids'));
        final allowed = admin && provider;
        expect(input.enabled, allowed);
        if (allowed) {
          await tester.ensureVisible(_field('associated_group_ids'));
          await tester.enterText(_field('associated_group_ids'), '22');
          await tester.pumpAndSettle();
        } else {
          // Retained/programmatic edits cannot dirty or submit a withheld field.
          input.controller!.text = '22';
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<DButton>(
                  find.byKey(const ValueKey('save-group-membership')),
                )
                .onPressed,
            isNull,
          );
          await tester.tap(
            find.widgetWithText(DSwitchTile, 'Members can leave'),
          );
          await tester.pumpAndSettle();
        }
        await server.save(tester);
        expect(
          server.writes.single,
          allowed
              ? containsPair('associated_group_ids', [22])
              : isNot(contains('associated_group_ids')),
        );
        expect(server.group['associated_group_ids'], allowed ? [22] : [12]);
        await server.pump(tester);
        expect(
          tester
              .widget<DInput>(_field('associated_group_ids'))
              .controller!
              .text,
          allowed ? '22' : '',
        );
        if (allowed) {
          await tester.ensureVisible(_field('associated_group_ids'));
          await tester.enterText(_field('associated_group_ids'), '');
          await tester.pumpAndSettle();
          await server.save(tester);
          expect(server.writes.last['associated_group_ids'], isEmpty);
          await server.pump(tester);
          expect(
            tester
                .widget<DInput>(_field('associated_group_ids'))
                .controller!
                .text,
            '',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('association provider changes rebind the same membership page', (
    tester,
  ) async {
    final server = _GroupServer(
      staff: true,
      admin: true,
      provider: false,
      automatic: false,
      subsection: GroupRoute.membership,
    );
    addTearDown(server.transport.close);
    await server.pump(tester, replacePage: false);
    final previous = tester.widget<DInput>(_field('associated_group_ids'));
    expect(previous.enabled, isFalse);
    server.provider = true;
    await server.pump(tester, replacePage: false);
    final enabled = tester.widget<DInput>(_field('associated_group_ids'));
    expect(enabled.enabled, isTrue);
    expect(enabled.controller, isNot(same(previous.controller)));
    expect(enabled.controller!.text, '12');
    await tester.ensureVisible(_field('associated_group_ids'));
    await tester.enterText(_field('associated_group_ids'), '22');
    await tester.pumpAndSettle();
    await server.save(tester);
    expect(server.group['associated_group_ids'], [22]);
    server.provider = false;
    await server.pump(tester, replacePage: false);
    expect(
      tester.widget<DInput>(_field('associated_group_ids')).enabled,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  for (final (staff, admin, automatic, smtpEnabled) in [
    (false, false, false, true),
    (true, false, false, true),
    (true, true, true, true),
    (true, true, false, false),
  ]) {
    testWidgets('SMTP settings unavailable staff=$staff admin=$admin '
        'automatic=$automatic siteSMTP=$smtpEnabled', (tester) async {
      final server = _GroupServer(
        staff: staff,
        admin: admin,
        automatic: automatic,
        smtpEnabled: smtpEnabled,
        subsection: GroupRoute.email,
      );
      addTearDown(server.transport.close);
      await server.pump(tester);
      expect(find.text('Email'), findsNothing);
      expect(_field('smtp_server'), findsNothing);
      expect(find.byKey(const ValueKey('save-group-email')), findsNothing);
      await tester.enterText(_field('bio_raw'), 'Still permitted biography');
      await tester.pump();
      await server.save(tester, subsection: GroupRoute.profile);
      expect(server.writes.single, isNot(contains('smtp_server')));
      expect(server.writes.single, isNot(contains('email_password')));
      expect(server.group['smtp_server'], 'smtp.original.example');
      expect(server.group['bio_raw'], 'Still permitted biography');
      await server.pump(tester);
      expect(_field('smtp_server'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'malformed SMTP port stays local and cannot disable the mailbox',
    (tester) async {
      final server = _GroupServer(
        staff: true,
        admin: true,
        automatic: false,
        smtpEnabled: true,
        subsection: GroupRoute.email,
      );
      addTearDown(server.transport.close);
      await server.pump(tester, size: const Size(390, 844));
      expect(server.group['smtp_port'], 587);
      expect(server.group['smtp_enabled'], isTrue);
      final field = _field('smtp_port');
      await tester.ensureVisible(field);
      await tester.enterText(field, '587x');
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('save-group-email'));
      await tester.ensureVisible(save);
      await tester.runAsync(() async {
        await tester.tap(save);
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      expect(server.writes, isEmpty);
      expect(server.group['smtp_port'], 587);
      expect(server.group['smtp_enabled'], isTrue);
      expect(tester.widget<DInput>(field).controller!.text, '587x');
      expect(
        tester.widget<DInput>(field).errorText,
        'Enter a valid whole number.',
      );
      await tester.ensureVisible(field);
      expect(find.text('Enter a valid whole number.'), findsOneWidget);

      await tester.enterText(field, '465');
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid whole number.'), findsNothing);
      await server.save(tester);
      expect(server.writes.single['smtp_port'], 465);
      await server.pump(tester, size: const Size(390, 844));
      expect(tester.widget<DInput>(field).controller!.text, '465');
      expect(server.group['smtp_enabled'], isTrue);

      // Disable is deliberate: core resets its settings before recomputing the
      // enabled state, so invalid discarded fields must not block that action.
      await tester.ensureVisible(field);
      await tester.enterText(field, '587x');
      final enabled = find.widgetWithText(DSwitchTile, 'Enable SMTP');
      await tester.ensureVisible(enabled);
      await tester.pumpAndSettle();
      await tester.tap(enabled);
      await tester.pumpAndSettle();
      await server.save(tester);
      expect(server.writes.last['smtp_enabled'], 'false');
      await server.pump(tester, size: const Size(390, 844));
      expect(tester.widget<DSwitchTile>(enabled).value, isFalse);
      expect(tester.widget<DInput>(field).controller!.text, isEmpty);
      expect(server.group['smtp_port'], isNull);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('admin custom SMTP settings save and reload', (tester) async {
    final server = _GroupServer(
      staff: true,
      admin: true,
      automatic: false,
      smtpEnabled: true,
      subsection: GroupRoute.email,
    );
    addTearDown(server.transport.close);
    await server.pump(tester);
    expect(find.text('Email'), findsNWidgets(2));
    const syntheticPassword = ' synthetic mailbox password ';
    await tester.enterText(_field('smtp_server'), ' smtp.changed.example ');
    await tester.enterText(_field('smtp_port'), '465');
    await tester.enterText(_field('smtp_ssl_mode'), '1');
    await tester.enterText(_field('email_username'), ' changed-user ');
    await tester.enterText(_field('email_password'), syntheticPassword);
    await tester.enterText(_field('email_from_alias'), '');
    final unknown = find.widgetWithText(
      DSwitchTile,
      'Allow replies from unknown senders',
    );
    await tester.ensureVisible(unknown);
    await tester.tap(unknown);
    await tester.pump();
    await server.save(tester);
    expect(
      server.writes.single,
      containsPair('smtp_server', 'smtp.changed.example'),
    );
    expect(server.writes.single, containsPair('smtp_port', 465));
    expect(server.writes.single, containsPair('smtp_ssl_mode', 1));
    expect(
      server.writes.single,
      containsPair('email_username', 'changed-user'),
    );
    expect(
      server.writes.single,
      containsPair('email_password', syntheticPassword),
    );
    expect(server.writes.single, containsPair('email_from_alias', ''));
    expect(
      server.writes.single,
      containsPair('allow_unknown_sender_topic_replies', true),
    );
    await server.pump(tester);
    expect(
      tester.widget<DInput>(_field('smtp_server')).controller!.text,
      'smtp.changed.example',
    );
    expect(tester.widget<DInput>(_field('smtp_port')).controller!.text, '465');
    expect(
      tester.widget<DInput>(_field('email_password')).controller!.text,
      '',
    );
    expect(
      tester.widget<DInput>(_field('email_from_alias')).controller!.text,
      '',
    );
    expect(tester.widget<DSwitchTile>(unknown).value, isTrue);
    final enabled = find.widgetWithText(DSwitchTile, 'Enable SMTP');
    await tester.ensureVisible(enabled);
    await tester.tap(enabled);
    await tester.pump();
    await server.save(tester);
    expect(server.writes.last['smtp_enabled'], 'false');
    expect(server.writes.last, isNot(contains('email_password')));
    await server.pump(tester);
    expect(tester.widget<DSwitchTile>(enabled).value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'restricted profile fields stay unchanged for each group and role',
    (tester) async {
      for (final (staff, automatic, field) in [
        (false, false, 'name'),
        (false, false, 'title'),
        (true, true, 'full_name'),
        (true, true, 'title'),
        (true, true, 'name'),
      ]) {
        final server = _GroupServer(staff: staff, automatic: automatic);
        addTearDown(server.transport.close);
        await server.pump(tester);
        expect(tester.widget<DInput>(_field(field)).enabled, isFalse);
        final original = server.group[field];
        // Even retained/programmatic edits must not become a saveable change
        // or leak an ignored identity field into an otherwise permitted save.
        tester.widget<DInput>(_field(field)).controller!.text = 'Updated value';
        await tester.pump();
        expect(
          tester
              .widget<DButton>(find.byKey(const ValueKey('save-group-profile')))
              .onPressed,
          isNull,
        );
        await tester.enterText(_field('bio_raw'), 'Updated biography');
        await tester.enterText(_field('flair_icon'), 'star');
        await tester.pump();
        await server.save(tester);
        expect(server.writes, hasLength(1));
        expect(server.writes.single, isNot(contains(field)));
        expect(server.group[field], original, reason: field);
        expect(server.group['bio_raw'], 'Updated biography');
        expect(server.group['flair_icon'], 'star');
        await server.pump(tester);
        expect(tester.widget<DInput>(_field(field)).controller!.text, original);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('allowed custom group profile fields persist for their role', (
    tester,
  ) async {
    for (final (staff, field) in [
      (false, 'full_name'),
      (true, 'name'),
      (true, 'full_name'),
      (true, 'title'),
    ]) {
      final server = _GroupServer(staff: staff, automatic: false);
      addTearDown(server.transport.close);
      await server.pump(tester);
      expect(tester.widget<DInput>(_field(field)).enabled, isTrue);
      final value = 'updated-$field';
      await tester.enterText(_field(field), value);
      await tester.pump();
      await server.save(tester);
      expect(server.writes.single[field], value);
      expect(server.group[field], value);
      await server.pump(tester);
      expect(tester.widget<DInput>(_field(field)).controller!.text, value);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a changed staff capability rebinds profile permissions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final staff = ValueNotifier(true);
    addTearDown(staff.dispose);
    Map<String, Object?>? submitted;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: staff,
            builder: (_, isStaff, _) => GroupPage(
              siteUrl: 'https://forum.example',
              route: GroupRoute.detail(
                'support',
                section: GroupRoute.manage,
                subsection: GroupRoute.profile,
              ),
              registry: PluginRegistry.empty,
              data: GroupPageData(
                detail: const GroupDetail(
                  group: Group(id: 9, name: 'support', canAdminGroup: true),
                ),

                currentUserStaff: isStaff,
              ),
              onOpenMember: (_, _) {},
              onSaveManage: (update) async {
                submitted = update.values;
                return const GroupWriteAccepted<void>(null);
              },
            ),
          ),
        ),
      ),
    );
    await tester.enterText(_field('name'), 'staff-draft');
    staff.value = false;
    await tester.pump();
    expect(tester.widget<DInput>(_field('name')).enabled, isFalse);
    expect(tester.widget<DInput>(_field('title')).enabled, isFalse);
    await tester.enterText(_field('bio_raw'), 'Owner biography');
    await tester.pump();
    final save = find.byKey(const ValueKey('save-group-profile'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    expect(submitted, isNot(contains('name')));
    expect(submitted, isNot(contains('title')));
    expect(submitted?['bio_raw'], 'Owner biography');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'restricted group settings stay unchanged while permitted changes save',
    (tester) async {
      for (final (subsection, staff, automatic, field, label, value) in [
        (
          GroupRoute.membership,
          false,
          false,
          'visibility_level',
          'Group visibility',
          1,
        ),
        (
          GroupRoute.membership,
          false,
          false,
          'members_visibility_level',
          'Member-list visibility',
          1,
        ),
        (GroupRoute.membership, false, false, 'grant_trust_level', '', 2),
        (GroupRoute.interaction, false, false, 'publish_read_state', '', true),
        (
          GroupRoute.interaction,
          false,
          false,
          'incoming_email',
          '',
          'new@example.com',
        ),
        (GroupRoute.interaction, true, true, 'publish_read_state', '', true),
        (
          GroupRoute.interaction,
          true,
          true,
          'incoming_email',
          '',
          'new@example.com',
        ),
      ]) {
        final server = _GroupServer(
          staff: staff,
          automatic: automatic,
          subsection: subsection,
        );
        addTearDown(server.transport.close);
        await server.pump(tester);
        final original = server.group[field];
        if (label.isNotEmpty) {
          final select = _level(label);
          expect(tester.widget<DSelect<int>>(select).enabled, isFalse);
          tester.widget<DSelect<int>>(select).onChanged?.call(value as int);
        } else if (value is bool) {
          expect(
            tester.widget<DSwitchTile>(_publishReadState).enabled,
            isFalse,
          );
          expect(
            tester.widget<DSwitchTile>(_publishReadState).onChanged,
            isNull,
          );
        } else {
          final input = tester.widget<DInput>(_field(field));
          expect(input.enabled, isFalse);
          input.controller!.text = value.toString();
        }
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DButton>(find.byKey(ValueKey('save-group-$subsection')))
              .onPressed,
          isNull,
        );
        if (subsection == GroupRoute.membership) {
          await tester.tap(
            find.widgetWithText(DSwitchTile, 'Members can leave'),
          );
        } else {
          await _chooseLevel(tester, 'Default notification level', 'Watching');
        }
        await tester.pumpAndSettle();
        await server.save(tester);
        expect(server.writes, hasLength(1));
        expect(server.writes.single, isNot(contains(field)));
        expect(server.group[field], original, reason: field);
        expect(
          server.group[subsection == GroupRoute.membership
              ? 'public_exit'
              : 'default_notification_level'],
          subsection == GroupRoute.membership ? true : 3,
        );
        await server.pump(tester);
        if (label.isNotEmpty) {
          expect(tester.widget<DSelect<int>>(_level(label)).value, original);
        } else if (value is bool) {
          expect(tester.widget<DSwitchTile>(_publishReadState).value, original);
        } else {
          expect(
            tester.widget<DInput>(_field(field)).controller!.text,
            original.toString(),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('staff can save group settings for custom groups', (
    tester,
  ) async {
    for (final (subsection, field, label, value) in [
      (GroupRoute.membership, 'visibility_level', 'Group visibility', 1),
      (
        GroupRoute.membership,
        'members_visibility_level',
        'Member-list visibility',
        1,
      ),
      (GroupRoute.membership, 'grant_trust_level', '', 2),
      (GroupRoute.interaction, 'publish_read_state', '', true),
      (GroupRoute.interaction, 'incoming_email', '', 'new@example.com'),
    ]) {
      final server = _GroupServer(
        staff: true,
        automatic: false,
        subsection: subsection,
      );
      addTearDown(server.transport.close);
      await server.pump(tester);
      if (label.isNotEmpty) {
        expect(tester.widget<DSelect<int>>(_level(label)).enabled, isTrue);
        await _chooseLevel(tester, label, 'Logged-in users');
      } else if (value is bool) {
        await tester.tap(_publishReadState);
      } else {
        expect(tester.widget<DInput>(_field(field)).enabled, isTrue);
        await tester.enterText(_field(field), value.toString());
      }
      await tester.pumpAndSettle();
      await server.save(tester);
      expect(server.writes.single[field], value, reason: field);
      expect(server.group[field], value);
      await server.pump(tester);
      if (label.isNotEmpty) {
        expect(tester.widget<DSelect<int>>(_level(label)).value, value);
      } else if (value is bool) {
        expect(tester.widget<DSwitchTile>(_publishReadState).value, value);
      } else {
        expect(
          tester.widget<DInput>(_field(field)).controller!.text,
          value.toString(),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });
}

Future<void> _chooseLevel(
  WidgetTester tester,
  String label,
  String option,
) async {
  final select = _level(label);
  await tester.ensureVisible(select);
  await tester.tap(select);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Finder _field(String name) => find.byKey(ValueKey('group-field-$name'));
Finder _level(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is DSelect<int> &&
      widget.label is Text &&
      (widget.label! as Text).data == label,
);
Finder get _publishReadState =>
    find.widgetWithText(DSwitchTile, 'Publish read state');

class _GroupServer {
  _GroupServer({
    required this.staff,
    required this.automatic,
    bool? admin,
    this.smtpEnabled = false,
    this.provider = false,
    this.subsection = GroupRoute.profile,
  }) : admin = admin ?? staff {
    group = {
      'id': 9,
      'name': 'support',
      'full_name': 'Support Team',
      'title': 'Helper',
      'bio_raw': 'Helpful people.',
      'flair_icon': 'shield-halved',
      'flair_bg_color': 'ffffff',
      'flair_color': '000000',
      'visibility_level': 0,
      'members_visibility_level': 0,
      'grant_trust_level': 1,
      'publish_read_state': false,
      'incoming_email': 'old@example.com',
      'smtp_server': 'smtp.original.example',
      'smtp_port': 587,
      'smtp_ssl_mode': 2,
      'smtp_enabled': true,
      'email_username': 'mailbox-user',
      'email_from_alias': 'Support',
      'allow_unknown_sender_topic_replies': false,
      'default_notification_level': 2,
      'associated_group_ids': [12],
      'automatic': automatic,
      'can_admin_group': true,
      'is_group_owner': !staff,
    };
    transport = DiscourseApi(
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          expect(request.url.path, '/groups/9.json');
          expect(request.headers['User-Api-Key'], 'fixture-key');
          final values = Map<String, dynamic>.from(
            (jsonDecode(request.body) as Map<String, dynamic>)['group'] as Map,
          );
          writes.add(values);
          // Core GroupsController#group_params deliberately ignores these
          // identity fields for owners and/or automatic groups.
          final permitted = {
            'bio_raw',
            'flair_icon',
            'flair_bg_color',
            'flair_color',
            'default_notification_level',
            'messageable_level',
            'mentionable_level',
            for (final level in [
              'muted',
              'regular',
              'tracking',
              'watching',
              'watching_first_post',
            ])
              '${level}_category_ids',
            if (!automatic) ...[
              'allow_membership_requests',
              'public_exit',
              'public_admission',
              'membership_request_template',
            ],
            if (!automatic && group['can_admin_group'] == true)
              'automatic_membership_email_domains',
            if (this.admin && provider) 'associated_group_ids',
            if (staff) ...['visibility_level', 'members_visibility_level'],
            if (!automatic) 'full_name',
            if (!automatic && staff) ...[
              'name',
              'title',
              'grant_trust_level',
              'publish_read_state',
              'incoming_email',
            ],
            if (!automatic && this.admin) ...[
              'smtp_server',
              'smtp_port',
              'smtp_ssl_mode',
              'smtp_enabled',
              'email_username',
              'email_password',
              'email_from_alias',
              'allow_unknown_sender_topic_replies',
            ],
          };
          for (final entry in values.entries) {
            if (permitted.contains(entry.key)) {
              group[entry.key] = entry.key == 'smtp_enabled'
                  ? entry.value == 'true'
                  : entry.value;
            }
          }
          if (values['smtp_enabled'] == 'false' && !automatic && this.admin) {
            // GroupsController#reset_group_email_settings_if_disabled! clears
            // these before update; Group#record_email_setting_changes! then
            // recomputes enabled from the retained connection fields.
            for (final key in ['smtp_server', 'smtp_port', 'email_username']) {
              group[key] = null;
            }
            group['smtp_ssl_mode'] = 0;
            _storedPassword = null;
          } else if (values.containsKey('email_password') &&
              !automatic &&
              this.admin) {
            _storedPassword = values['email_password'] as String?;
          }
          group['smtp_enabled'] =
              group['smtp_port'] != null &&
              (group['smtp_server'] as String?)?.isNotEmpty == true &&
              (group['email_username'] as String?)?.isNotEmpty == true &&
              _storedPassword?.isNotEmpty == true;
        } else {
          expect(request.method, 'GET');
          expect(request.url.path, '/groups/${group['name']}.json');
        }
        final wireGroup = Map<String, dynamic>.of(group);
        if (!(this.admin && provider)) {
          wireGroup.remove('associated_group_ids');
        }
        return http.Response(jsonEncode({'group': wireGroup}), 200);
      }),
    );
    api = GroupsApi(transport, const DiscourseModelCodec.core());
  }

  final bool staff;
  final bool admin;
  final bool automatic;
  final bool smtpEnabled;
  bool provider;
  final String subsection;
  late final DiscourseApi transport;
  late final GroupsApi api;
  late final Map<String, dynamic> group;
  final writes = <Map<String, dynamic>>[];
  var generation = 0;
  String? _storedPassword = 'stored-mailbox-password';

  Future<void> pump(
    WidgetTester tester, {
    bool replacePage = true,
    Size size = const Size(1000, 1300),
  }) async {
    final detail = await tester.runAsync(
      () => api.detail(
        siteUrl: 'https://forum.example',
        apiKey: 'fixture-key',
        groupName: group['name'] as String,
      ),
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: defaultTargetPlatform),
        home: Scaffold(
          body: GroupPage(
            key: ValueKey(replacePage ? generation++ : 0),
            siteUrl: 'https://forum.example',
            route: GroupRoute.detail(
              group['name'] as String,
              section: GroupRoute.manage,
              subsection: subsection,
            ),
            registry: PluginRegistry.empty,
            data: GroupPageData(
              detail: detail,

              currentUserStaff: staff,
              isAdmin: admin,
              smtpEnabled: smtpEnabled,
            ),
            onOpenMember: (_, _) {},
            onSaveManage: (update) async {
              await api.updateGroup(
                siteUrl: 'https://forum.example',
                apiKey: 'fixture-key',
                groupId: 9,
                values: update.values,
              );
              return const GroupWriteAccepted<void>(null);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, {String? subsection}) async {
    final save = find.byKey(
      ValueKey('save-group-${subsection ?? this.subsection}'),
    );
    await tester.ensureVisible(save);
    await tester.runAsync(() async {
      await tester.tap(save);
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    expect(tester.widget<DButton>(save).onPressed, isNull);
    expect(tester.takeException(), isNull);
  }
}
