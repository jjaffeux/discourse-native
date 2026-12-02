import 'dart:convert';

import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('forum discovery', () {
    test('lookup strips page extras and preserves each forum base', () async {
      final exchanges = <_Exchange>[];
      final api = _discoveryApi(exchanges);
      for (final (term, base) in [
        ('example.com?utm_source=link', 'https://example.com'),
        ('https://example.com/#latest', 'https://example.com'),
        (
          'https://example.com/forum?utm_source=link',
          'https://example.com/forum',
        ),
        ('https://example.com/forum#latest', 'https://example.com/forum'),
        (
          '  example.com/forum///?utm_source=link#latest  ',
          'https://example.com/forum',
        ),
        (
          'https://example.com/community/discuss/?page=2#latest',
          'https://example.com/community/discuss',
        ),
        (
          'https://example.com:8443/caf%C3%A9/a%2Fb%3Fc%23d%25e/'
              '?utm_source=link#latest',
          'https://example.com:8443/caf%C3%A9/a%2Fb%3Fc%23d%25e',
        ),
        (
          'http://localhost:4200/forum/?utm_source=link#latest',
          'http://localhost:4200/forum',
        ),
      ]) {
        exchanges.addAll([
          ('HEAD', '$base/user-api-key/new', _authResponse()),
          ('GET', '$base/site/basic-info.json', _basicInfoResponse()),
        ]);

        final site = await api.lookup(term);

        expect(site.url, base, reason: term);
        expect(site.title, 'Community');
        expect(site.apiVersion, 4);
        expect(site.iconUrl, '$base/uploads/icon.png');
      }
    });

    test(
      'lookup follows redirects to authentication and uses the clean base',
      () async {
        final exchanges = <_Exchange>[];
        final api = _discoveryApi(exchanges);
        for (final (location, landed, base) in [
          (
            'https://forums.example:8443/forum/user-api-key/new?ref=canonical',
            'https://forums.example:8443/forum/user-api-key/new?ref=canonical',
            'https://forums.example:8443/forum',
          ),
          (
            'https://forums.example/forum/user-api-key/new#latest',
            'https://forums.example/forum/user-api-key/new#latest',
            'https://forums.example/forum',
          ),
          (
            '../../community/discuss/user-api-key/new/?ref=canonical#latest',
            'https://example.com/community/discuss/user-api-key/new/'
                '?ref=canonical#latest',
            'https://example.com/community/discuss',
          ),
          (
            'https://forums.example:8443/user-api-key/new///?ref=canonical#latest',
            'https://forums.example:8443/user-api-key/new///?ref=canonical#latest',
            'https://forums.example:8443',
          ),
          (
            '/caf%C3%A9/a%2Fb%3Fc%23d%25e/user-api-key/new?ref=canonical#latest',
            'https://example.com/caf%C3%A9/a%2Fb%3Fc%23d%25e/'
                'user-api-key/new?ref=canonical#latest',
            'https://example.com/caf%C3%A9/a%2Fb%3Fc%23d%25e',
          ),
        ]) {
          exchanges.addAll([
            (
              'HEAD',
              'https://example.com/forum/user-api-key/new',
              http.Response('', 301, headers: {'location': location}),
            ),
            ('HEAD', landed, _authResponse()),
            ('GET', '$base/site/basic-info.json', _basicInfoResponse()),
          ]);

          final site = await api.lookup('example.com/forum');

          expect(site.url, base, reason: location);
          expect(site.title, 'Community');
          expect(site.apiVersion, 4);
          expect(site.iconUrl, '$base/uploads/icon.png');
        }
      },
    );

    test('lookup refuses redirects to each non-authentication path', () async {
      final exchanges = <_Exchange>[];
      final api = _discoveryApi(exchanges);
      for (final location in [
        '/forum',
        '/forum/login?next=/user-api-key/new',
        '/forum/latest#/user-api-key/new',
        '/forum/user-api-key/new/extra',
        '/forum/user-api-key/newish',
        '/forum/prefix-user-api-key/new',
        '/forum%2Fuser-api-key%2Fnew',
      ]) {
        exchanges.addAll([
          (
            'HEAD',
            'https://example.com/forum/user-api-key/new',
            http.Response('', 302, headers: {'location': location}),
          ),
          ('HEAD', 'https://example.com$location', _authResponse()),
        ]);

        await expectLater(
          api.lookup('example.com/forum'),
          throwsA(
            isA<SiteLookupException>().having(
              (error) => error.failure,
              'failure',
              SiteLookupFailure.notDiscourse,
            ),
          ),
          reason: location,
        );
      }
    });

    test(
      'does not discover a forum by shortening a pasted topic URL',
      () async {
        final api = _discoveryApi([
          (
            'HEAD',
            'https://example.com/forum/t/welcome/42/user-api-key/new',
            http.Response('', 404),
          ),
        ]);

        await expectLater(
          api.lookup(
            'https://example.com/forum/t/welcome/42?source=link#post_2',
          ),
          throwsA(
            isA<SiteLookupException>().having(
              (error) => error.failure,
              'failure',
              SiteLookupFailure.notDiscourse,
            ),
          ),
        );
      },
    );
  });

  group('basic info', () {
    const siteUrl = 'https://example.com/forum';

    test('reads a stored forum the way adding it did', () async {
      final api = _discoveryApi([
        (
          'GET',
          '$siteUrl/site/basic-info.json',
          http.Response(
            jsonEncode({
              'title': 'Community',
              'description': 'Where we talk',
              'apple_touch_icon_url': '/forum/uploads/icon.png',
              'login_required': true,
            }),
            200,
          ),
        ),
      ]);

      final info = await api.basicInfo(siteUrl);

      expect(info.title, 'Community');
      expect(info.description, 'Where we talk');
      expect(info.iconUrl, '$siteUrl/uploads/icon.png');
      expect(info.loginRequired, isTrue);
    });

    test('names an untitled forum after its host', () async {
      final api = _discoveryApi([
        ('GET', '$siteUrl/site/basic-info.json', http.Response('{}', 200)),
      ]);

      final info = await api.basicInfo(siteUrl);

      expect(info.title, 'example.com');
      expect(info.description, isNull);
      expect(info.iconUrl, isNull);
      expect(info.loginRequired, isFalse);
    });

    test('basic info rejects failed and malformed responses', () async {
      final exchanges = <_Exchange>[];
      final api = _discoveryApi(exchanges);
      for (final response in [
        http.Response('', 404),
        http.Response('[]', 200),
        http.Response('<html>', 200),
      ]) {
        exchanges.addAll([('GET', '$siteUrl/site/basic-info.json', response)]);

        await expectLater(
          api.basicInfo(siteUrl),
          throwsA(isA<SiteLookupException>()),
        );
      }
    });
  });
}

http.Response _authResponse() =>
    http.Response('', 200, headers: {'auth-api-version': '4'});

http.Response _basicInfoResponse() => http.Response(
  jsonEncode({
    'title': 'Community',
    'apple_touch_icon_url': 'uploads/icon.png',
  }),
  200,
);

typedef _Exchange = (String, String, http.Response);

DiscourseApi _discoveryApi(List<_Exchange> exchanges) {
  final requested = <(String, Uri)>[];
  final api = DiscourseApi(
    client: MockClient((request) async {
      final index = requested.length;
      requested.add((request.method, request.url));
      expect(index, lessThan(exchanges.length), reason: 'Unexpected request');
      final (method, url, response) = exchanges[index];
      expect((request.method, request.url), (method, Uri.parse(url)));
      return response;
    }),
  );
  addTearDown(api.close);
  addTearDown(
    () => expect(requested, [
      for (final (method, url, _) in exchanges) (method, Uri.parse(url)),
    ]),
  );
  return api;
}
