import 'package:discourse_native/src/models/site_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('follows core: settings choose which name leads where', () {
    final expected = {
      (prioritizeUsernameInUx: true, displayNameOnPosts: false): (
        person: 'sam',
        author: 'sam',
      ),
      (prioritizeUsernameInUx: true, displayNameOnPosts: true): (
        person: 'sam',
        author: 'sam',
      ),
      (prioritizeUsernameInUx: false, displayNameOnPosts: false): (
        person: 'Sam Saffron',
        author: 'sam',
      ),
      (prioritizeUsernameInUx: false, displayNameOnPosts: true): (
        person: 'Sam Saffron',
        author: 'Sam Saffron',
      ),
    };

    for (final MapEntry(key: settings, value: labels) in expected.entries) {
      final policy = NamePolicy.of(
        prioritizeUsernameInUx: settings.prioritizeUsernameInUx,
        displayNameOnPosts: settings.displayNameOnPosts,
      );
      expect(
        (
          person: policy.person(username: 'sam', name: ' Sam Saffron '),
          author: policy.author(username: 'sam', name: ' Sam Saffron '),
        ),
        labels,
        reason: '$settings',
      );
    }
  });

  test('falls back to the username without a usable name', () {
    for (final policy in NamePolicy.values) {
      for (final name in [null, '', '   ']) {
        expect(policy.person(username: 'sam', name: name), 'sam');
        expect(policy.author(username: 'sam', name: name), 'sam');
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
      NamePolicy.nameFirstExceptPosts.personSecondary(
        username: 'sam',
        name: 'Sam Saffron',
      ),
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
