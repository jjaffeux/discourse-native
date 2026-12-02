import 'dart:async';

import 'package:discourse_native/src/ui/foundation/input_handwriting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'queries each native model once and applies its handwriting setting',
    () async {
      for (final (model, enabled) in const [
        ('iPhone', false),
        ('iPad', true),
        ('iPod touch', true),
        ('', true),
        ('Unknown', true),
      ]) {
        var requests = 0;
        final handwriting = InputHandwriting(
          loadIosModel: () async {
            requests++;
            return model;
          },
        );
        addTearDown(handwriting.dispose);

        expect(handwriting.value, isTrue);
        await handwriting.ensureLoaded();
        expect(handwriting.value, enabled, reason: model);
        await handwriting.ensureLoaded();
        expect(requests, 1);
      }
    },
  );

  test(
    'a failed native query preserves handwriting and is not repeated',
    () async {
      var requests = 0;
      final handwriting = InputHandwriting(
        loadIosModel: () async {
          requests++;
          throw StateError('Device information unavailable');
        },
      );
      addTearDown(handwriting.dispose);

      await handwriting.ensureLoaded();
      expect(handwriting.value, isTrue);
      await handwriting.ensureLoaded();
      expect(requests, 1);
    },
  );

  test('inputs requested by the native query share its result', () async {
    var requests = 0;
    Future<void>? joined;
    late final InputHandwriting handwriting;
    handwriting = InputHandwriting(
      loadIosModel: () {
        requests++;
        if (requests == 1) joined = handwriting.ensureLoaded();
        return Future.value('iPhone');
      },
    );
    addTearDown(handwriting.dispose);

    final loading = handwriting.ensureLoaded();
    await loading;
    await joined;

    expect(requests, 1);
    expect(joined, same(loading));
    expect(handwriting.value, isFalse);
  });

  test('concurrent inputs share a pending native query', () async {
    final model = Completer<String>();
    var requests = 0;
    final handwriting = InputHandwriting(
      loadIosModel: () {
        requests++;
        return model.future;
      },
    );
    addTearDown(handwriting.dispose);

    final first = handwriting.ensureLoaded();
    final second = handwriting.ensureLoaded();
    expect(requests, 1);
    expect(handwriting.value, isTrue);
    model.complete('iPad');
    await Future.wait([first, second]);
    expect(handwriting.value, isTrue);
  });
}
