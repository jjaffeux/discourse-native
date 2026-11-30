import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/src/plugins/assign/assignment.dart';
import 'package:discourse_native/src/plugins/assign/assignment_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const siteUrl = 'https://meta.example.com';

  group('assignment payload presence', () {
    test('absent fields mean the optional plugin is absent', () {
      expect(Assignments.fromTopicJson(const {'id': 42}, siteUrl), isNull);
      expect(Assignments.fromPostJson(const {'id': 7}, siteUrl), isNull);
    });

    test('an explicit target permission preserves false', () {
      final assignments = Assignments.fromTopicJson(const {
        'id': 42,
        'can_assign': false,
      }, siteUrl);

      expect(assignments, isNotNull);
      expect(assignments!.canAssign, isFalse);
      expect(assignments.hasAssignments, isFalse);
    });

    test('a public assignment can be visible without a permission field', () {
      final assignments = Assignments.fromTopicJson(const {
        'assigned_to_user': {
          'username': 'sam',
          'name': 'Sam',
          'avatar_template': '/user_avatar/meta/sam/{size}/1.png',
        },
      }, siteUrl);

      expect(assignments?.canAssign, isNull);
      expect(
        assignments?.direct?.assignee,
        const AssignmentUser(
          username: 'sam',
          name: 'Sam',
          avatarUrl: '$siteUrl/user_avatar/meta/sam/90/1.png',
        ),
      );
    });
  });

  test('topic payload reads direct and indirect user/group assignments', () {
    final assignments = Assignments.fromTopicJson(const {
      'id': 42,
      'can_assign': true,
      'assigned_to_group': {
        'name': 'triage',
        'flair_icon': 'users',
        'flair_color': 'FFFFFF',
        'flair_bg_color': '0055AA',
      },
      'assignment_note': 'Own the incident',
      'assignment_status': 'In Progress',
      'indirectly_assigned_to': {
        '71': {
          'assigned_to': {
            'username': 'lee',
            'name': 'Lee',
            'avatar_template': '//cdn.example.com/lee/{size}.png',
          },
          'post_number': 3,
          'assignment_note': 'Check logs',
          'assignment_status': 'New',
        },
        '72': {
          'assigned_to': {'name': 'security'},
          'post_number': 4,
        },
        'bad-key': {
          'assigned_to': {'username': 'ignored'},
        },
        '73': {
          'assigned_to': {'id': 9},
        },
      },
    }, siteUrl)!;

    expect(assignments.canAssign, isTrue);
    expect(
      assignments.direct,
      const Assignment(
        assignee: AssignmentGroup(
          name: 'triage',
          flairIcon: 'users',
          flairColor: 'FFFFFF',
          flairBackgroundColor: '0055AA',
        ),
        note: 'Own the incident',
        status: 'In Progress',
      ),
    );
    expect(assignments.postAssignments.keys, [71, 72]);
    expect(
      assignments.forPost(71),
      const Assignment(
        assignee: AssignmentUser(
          username: 'lee',
          name: 'Lee',
          avatarUrl: 'https://cdn.example.com/lee/90.png',
        ),
        note: 'Check logs',
        status: 'New',
        postId: 71,
        postNumber: 3,
      ),
    );
    expect(
      assignments.forPost(72),
      const Assignment(
        assignee: AssignmentGroup(name: 'security'),
        postId: 72,
        postNumber: 4,
      ),
    );
  });

  test('indirect slots skip non-positive ids and non-object values', () {
    final assignments = Assignments.fromTopicJson(const {
      'indirectly_assigned_to': {
        '0': {
          'assigned_to': {'username': 'zero'},
        },
        '-3': {
          'assigned_to': {'username': 'negative'},
        },
        '70': 'not-an-object',
        '71': 42,
        '72': {
          'assigned_to': {'username': 'lee'},
        },
      },
    }, siteUrl)!;

    expect(assignments.postAssignments.keys, [72]);
    expect(assignments.forPost(72)!.assignee.username, 'lee');
  });

  test('a group without full_name falls back to display_name', () {
    final assignments = Assignments.fromTopicJson(const {
      'assigned_to_group': {'name': 'triage', 'display_name': 'Triage Team'},
    }, siteUrl)!;

    expect(
      assignments.direct!.assignee,
      const AssignmentGroup(name: 'triage', fullName: 'Triage Team'),
    );
    expect(
      assignments.direct!.assignee.labelFor(NamePolicy.usernameFirst),
      'Triage Team',
    );
  });

  test('a post target never equals the topic target with its id', () {
    expect(
      const AssignmentTarget.post(7, topicId: 7),
      isNot(const AssignmentTarget.topic(7)),
    );
    const original = AssignmentTarget.post(7, topicId: 7);
    final equivalent = AssignmentTarget.post(
      original.id,
      topicId: original.topicId,
    );
    expect(equivalent, isNot(same(original)));
    expect(equivalent, original);
  });

  test('notes preserve String source independently of normalized status', () {
    for (final note in ['', '  ', '\tcode\r\n', '\n    code\n\n']) {
      final direct = {
        'assigned_to_user': {'username': 'sam'},
        'assignment_note': note,
        'assignment_status': '  Open  ',
      };
      final topic = Assignments.fromTopicJson({
        ...direct,
        'indirectly_assigned_to': {
          '71': {
            'assigned_to': {'username': 'sam'},
            'assignment_note': note,
          },
        },
      }, siteUrl)!;
      expect(topic.direct!.note, note);
      expect(topic.direct!.status, 'Open');
      expect(topic.forPost(71)!.note, note);
      expect(
        Assignments.fromPostJson({...direct, 'id': 71}, siteUrl)!.direct!.note,
        note,
      );
    }
    for (final note in [null, 42, true, <Object>[]]) {
      final topic = Assignments.fromTopicJson({
        'assigned_to_user': {'username': 'sam'},
        'assignment_note': note,
        'indirectly_assigned_to': {
          '71': {
            'assigned_to': {'username': 'sam'},
            'assignment_note': note,
          },
        },
      }, siteUrl)!;
      expect(topic.direct!.note, isNull);
      expect(topic.forPost(71)!.note, isNull);
    }
  });

  test('a raised per-topic site limit keeps every real assignment', () {
    // max_assignments_per_topic is a raisable discourse-assign setting; the
    // parser bound must not silently drop assignments a real site can serve.
    final assignments = Assignments.fromTopicJson({
      'assigned_to_user': {'username': 'lead'},
      'indirectly_assigned_to': {
        for (var id = 1; id <= 8; id++)
          '$id': {
            'assigned_to': {'username': 'user-$id'},
          },
      },
    }, siteUrl)!;

    expect(assignments.direct, isNotNull);
    expect(assignments.postAssignments.keys, List.generate(8, (i) => i + 1));
    expect(assignments.all, hasLength(9));
  });

  test('bounds direct and indirect assignments to the parser ceiling', () {
    final assignments = Assignments.fromTopicJson({
      'assigned_to_group': {'name': 'triage'},
      'indirectly_assigned_to': {
        for (var id = 1; id <= Assignments.maximumPerTopic + 1; id++)
          '$id': {
            'assigned_to': {'username': 'user-$id'},
          },
      },
    }, siteUrl)!;

    expect(assignments.direct, isNotNull);
    expect(
      assignments.postAssignments.keys,
      List.generate(Assignments.maximumPerTopic - 1, (i) => i + 1),
    );
    expect(assignments.all, hasLength(Assignments.maximumPerTopic));
    expect(() => assignments.postAssignments.clear(), throwsUnsupportedError);
  });

  test('malformed raw indirect slots still spend the parser budget', () {
    final assignments = Assignments.fromTopicJson({
      'indirectly_assigned_to': {
        'bad-key': {
          'assigned_to': {'username': 'ignored'},
        },
        for (var id = 1; id <= Assignments.maximumPerTopic + 1; id++)
          '$id': {
            'assigned_to': {'username': 'user-$id'},
          },
      },
    }, siteUrl)!;

    expect(assignments.direct, isNull);
    expect(
      assignments.postAssignments.keys,
      List.generate(Assignments.maximumPerTopic - 1, (i) => i + 1),
    );
  });

  test('post payload reads its own assignment and target metadata', () {
    final assignments = Assignments.fromPostJson(const {
      'id': 71,
      'post_number': 3,
      'can_assign': false,
      'assigned_to_user': {
        'id': 8,
        'username': 'sam',
        'name': 'Sam',
        'avatar_template': 'avatars/sam/{size}.png',
      },
      'assignment_note': 'Follow up',
      'assignment_status': 'Done',
    }, siteUrl)!;

    expect(assignments.canAssign, isFalse);
    expect(
      assignments.direct,
      const Assignment(
        assignee: AssignmentUser(
          id: 8,
          username: 'sam',
          name: 'Sam',
          avatarUrl: '$siteUrl/avatars/sam/90.png',
        ),
        note: 'Follow up',
        status: 'Done',
        postId: 71,
        postNumber: 3,
      ),
    );
  });

  test('suggestions discard malformed users and de-duplicate group names', () {
    final suggestions = AssignmentSuggestions.fromJson(const {
      'suggestions': [
        {'id': 1, 'username': 'sam', 'avatar_template': '/sam/{size}.png'},
        {'id': 2},
        'not-an-object',
      ],
      'assign_allowed_on_groups': ['staff', 'Staff', '', 2, 'support'],
      'assign_allowed_for_groups': ['triage', 'Triage'],
    }, siteUrl);

    expect(suggestions.users, const [
      AssignmentUser(id: 1, username: 'sam', avatarUrl: '$siteUrl/sam/90.png'),
    ]);
    expect(suggestions.assignAllowedOnGroups, ['staff', 'support']);
    expect(suggestions.assignAllowedForGroups, ['triage']);
    expect(suggestions.initialAssignees, [
      suggestions.users.single,
      const AssignmentGroup(name: 'triage'),
    ]);
  });

  test('suggestions retain only the six raw slots core can return', () {
    final suggestions = AssignmentSuggestions.fromJson({
      'suggestions': [
        const {'id': 1, 'username': 'user-1'},
        false,
        for (var id = 2; id <= 7; id += 1) {'id': id, 'username': 'user-$id'},
      ],
    }, siteUrl);

    expect(suggestions.users.map((user) => user.id), [
      1,
      2,
      3,
      4,
      5,
    ], reason: 'a malformed raw slot still consumes the server page budget');
    expect(
      () => suggestions.users.add(suggestions.users.first),
      throwsUnsupportedError,
    );
  });

  test('a person is labelled as prioritize_full_name_in_ux asks, as core '
      'does, and a group by its name', () {
    const sam = AssignmentAssignee.user(username: 'sam', name: 'Sam Example');
    const team = AssignmentAssignee.group(name: 'team', fullName: 'The Team');

    expect(sam.labelFor(NamePolicy.usernameFirst), 'sam');
    expect(
      sam.labelFor(const NamePolicy(namesPeople: true, namesAuthors: true)),
      'sam',
    );
    expect(sam.labelFor(const NamePolicy(namesActors: true)), 'Sam Example');
    expect(assigneeHandle(sam, const NamePolicy(namesPeople: true)), '@sam');
    expect(team.labelFor(NamePolicy.usernameFirst), 'The Team');
    expect(team.labelFor(NamePolicy.nameFirst), 'The Team');
    expect(assigneeHandle(sam, NamePolicy.usernameFirst), '@sam');
    expect(assigneeHandle(sam, NamePolicy.nameFirst), 'Sam Example');
    expect(assigneeHandle(team, NamePolicy.nameFirst), 'team');
  });
}
