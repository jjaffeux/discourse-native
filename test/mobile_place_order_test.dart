import 'package:discourse_native/src/data/site_preference_keys.dart';
import 'package:discourse_native/src/shell/mobile_place_order_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _site = 'https://places.example';

MobilePlaceOrderController _controller({
  String site = _site,
  String account = 'user:reader',
}) {
  final controller = MobilePlaceOrderController(site, account);
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  test('the recent place round trips within the forum account alone', () async {
    await _controller().remember('panel/chat');
    final restored = _controller();
    final otherUser = _controller(account: 'user:other');
    final otherSite = _controller(site: 'https://b.example');
    await restored.load();
    await otherUser.load();
    await otherSite.load();
    expect(restored.recentPlace, 'panel/chat');
    expect(otherUser.recentPlace, isNull);
    expect(otherSite.recentPlace, isNull);
  });

  test('a visit during load wins over the previous visit', () async {
    await _controller().remember('panel/chat');
    final controller = _controller();
    final loading = controller.load();
    await controller.remember('users');
    await loading;
    expect(controller.recentPlace, 'users');
    final restored = _controller();
    await restored.load();
    expect(restored.recentPlace, 'users');
  });

  test(
    'forgetting the site clears its recent place and legacy order',
    () async {
      final preferences = await SharedPreferences.getInstance();
      final legacy = '${MobilePlaceOrderController.keys.of(_site)}.reader';
      await preferences.setStringList(legacy, ['users', 'topics']);
      final controller = _controller();
      await controller.remember('users');
      await forgetSitePreferences([
        MobilePlaceOrderController.keys,
      ], () => ForgottenSites.removed(_site, keeping: []));
      expect(controller.recentPlace, isNull);
      expect(preferences.containsKey(legacy), isFalse);
      await controller.remember('panel/chat');
      final restored = _controller();
      await restored.load();
      expect(restored.recentPlace, isNull);
    },
  );

  test('a disposed controller cannot publish a read', () async {
    await _controller().remember('users');
    final controller = MobilePlaceOrderController(_site, 'user:reader');
    final loading = controller.load();
    controller.dispose();
    await loading;
    expect(controller.recentPlace, isNull);
  });
}
