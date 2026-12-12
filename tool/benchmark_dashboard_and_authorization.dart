import 'dart:convert';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart' show CryptoUtils;
import 'package:discourse_native/src/data/authenticator.dart';
import 'package:discourse_native/src/data/push_registration.dart';
import 'package:discourse_native/src/data/secure_store.dart';
import 'package:flutter/widgets.dart';
import 'package:pointycastle/export.dart';

import 'dashboard_benchmark.dart';

const _site = 'https://forum.example';
const _registrationLatency = Duration(milliseconds: 55);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  stdout.writeln(
    jsonEncode({
      'authorize_with_push_registration': await _median(_authorize),
      'refresh_dashboard_period_comparison': await _median(
        () => measureDashboardRefresh(warm: false),
      ),
    }),
  );
  exit(0);
}

Future<int> _median(Future<int> Function() operation) async {
  final times = <int>[];
  for (var sample = 0; sample < 9; sample++) {
    final time = await operation();
    if (sample >= 2) times.add(time);
  }
  times.sort();
  return times[times.length ~/ 2];
}

Future<int> _authorize() async {
  final registration = _PushRegistration();
  final client = _ClientPersistence();
  var launches = 0;
  final authenticator = Authenticator(
    store: SecureStore(pushClientIds: client),
    pushRegistrations: registration,
    applicationName: 'Discourse Native',
    launcher: (url, scheme) async {
      launches++;
      final query = Uri.parse(url).queryParameters;
      if (query['client_id'] != 'platform-push-client' ||
          query['push_url'] != 'https://push.example/') {
        throw StateError('Authorization omitted the registered push identity');
      }
      final publicKey = CryptoUtils.rsaPublicKeyFromPem(query['public_key']!);
      final encrypted = PKCS1Encoding(RSAEngine())
        ..init(true, PublicKeyParameter<RSAPublicKey>(publicKey));
      final payload = base64Encode(
        encrypted.process(
          utf8.encode(
            jsonEncode({
              'key': 'test-api-key',
              'nonce': query['nonce'],
              'api': 4,
              'push': true,
            }),
          ),
        ),
      );
      return Uri(
        scheme: scheme,
        host: 'auth_redirect',
        queryParameters: {'payload': payload},
      ).toString();
    },
  );
  final watch = Stopwatch()..start();
  final credential = await authenticator.authorize(_site);
  watch.stop();
  if (credential.key != 'test-api-key' ||
      !credential.push ||
      client.value != 'platform-push-client' ||
      registration.requests != 1 ||
      launches != 1) {
    throw StateError('Authorization did not complete');
  }
  return watch.elapsedMicroseconds;
}

final class _PushRegistration implements PushRegistrationProvider {
  int requests = 0;

  @override
  Future<PushRegistration?> current() async => null;

  @override
  Future<PushRegistration?> registration() async {
    requests++;
    await Future<void>.delayed(_registrationLatency);
    return const PushRegistration(
      clientId: 'platform-push-client',
      pushUrl: 'https://push.example/',
    );
  }
}

final class _ClientPersistence implements ClientIdPersistence {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}
