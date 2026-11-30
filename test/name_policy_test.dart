import 'package:discourse_native/src/models/site_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('follows core: settings choose which name leads where', () {
    for (final prioritizeUsernameInUx in [true, false]) {
      for (final displayNameOnPosts in [true, false]) {
        for (final prioritizeFullNameInUx in [true, false]) {
          final policy = NamePolicy.of(
            prioritizeUsernameInUx: prioritizeUsernameInUx,
            displayNameOnPosts: displayNameOnPosts,
            prioritizeFullNameInUx: prioritizeFullNameInUx,
          );
          String label(bool namesFirst) => namesFirst ? 'Sam Saffron' : 'sam';
          expect(
            (
              person: policy.person(username: 'sam', name: ' Sam Saffron '),
              author: policy.author(username: 'sam', name: ' Sam Saffron '),
              actor: policy.actor(username: 'sam', name: ' Sam Saffron '),
            ),
            (
              person: label(!prioritizeUsernameInUx),
              author: label(!prioritizeUsernameInUx && displayNameOnPosts),
              actor: label(prioritizeFullNameInUx),
            ),
            reason:
                'prioritize_username_in_ux: $prioritizeUsernameInUx, '
                'display_name_on_posts: $displayNameOnPosts, '
                'prioritize_full_name_in_ux: $prioritizeFullNameInUx',
          );
        }
      }
    }
  });

  test('settings that name nobody differently are the same policy', () {
    expect(
      NamePolicy.of(
        prioritizeUsernameInUx: true,
        displayNameOnPosts: true,
        prioritizeFullNameInUx: false,
      ),
      NamePolicy.usernameFirst,
    );
  });

  test('falls back to the username without a usable name', () {
    for (final policy in [NamePolicy.usernameFirst, NamePolicy.nameFirst]) {
      for (final name in [null, '', '   ']) {
        expect(policy.person(username: 'sam', name: name), 'sam');
        expect(policy.author(username: 'sam', name: name), 'sam');
        expect(policy.actor(username: 'sam', name: name), 'sam');
        expect(policy.personSecondary(username: 'sam', name: name), isNull);
      }
    }
  });

  test('a profile shows the other name beneath the leading one', () {
    expect(
      NamePolicy.usernameFirst.personSecondary(
        username: 'sam',
        name: 'Sam Saffron',
      ),
      'Sam Saffron',
    );
    expect(
      const NamePolicy(
        namesPeople: true,
      ).personSecondary(username: 'sam', name: 'Sam Saffron'),
      '@sam',
    );
    expect(
      NamePolicy.nameFirst.personSecondary(username: 'sam', name: 'sam'),
      isNull,
    );
    expect(
      NamePolicy.usernameFirst.personSecondary(username: 'sam', name: 'sam'),
      isNull,
    );
  });
}
