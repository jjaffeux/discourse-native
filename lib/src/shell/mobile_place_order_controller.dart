import '../data/site_preference_keys.dart';
import '../foundation/frame_safe_notifier.dart';

/// Remembers the last unpinned phone destination for each forum account.
class MobilePlaceOrderController extends FrameSafeNotifier {
  MobilePlaceOrderController(String siteUrl, String accountIdentity)
    : _account = SitePreferenceIdentity.account(siteUrl, accountIdentity) {
    keys.track(this, (controller, sites) => controller.forgetSites(sites));
  }

  // Keep the former custom order key registered for cleanup on forum removal.
  // The dock now uses a fixed order and only restores the recent destination.
  static const keys = SitePreferenceKey(
    'discourse_native.mobile_place_order',
    tail: SitePreferenceTail.name,
    retirement: SitePreferenceRetirement.tracked,
  );
  static const _recent = OwnedSitePreferences(
    id: 'mobile.recent_place',
    scope: SitePreferenceScope.account,
    value: SitePreferenceValue.string,
  );
  final SitePreferenceIdentity _account;
  bool _retired = false;
  String? _recentPlace;
  String? get recentPlace => _recentPlace;

  void forgetSites(ForgottenSites sites) {
    if (!sites.includes(_account.siteUrl, keys)) return;
    _retired = true;
    _recentPlace = null;
    notifySafely();
  }

  Future<void> load() async {
    final recent = await _recent.read(_account);
    if (isDisposed || _retired) return;
    // A visit made while loading takes precedence over the stored one.
    _recentPlace ??= recent;
    notifySafely();
  }

  Future<void> remember(String name) {
    if (isDisposed || _retired || name == _recentPlace) return Future.value();
    _recentPlace = name;
    return _recent.write(_account, name);
  }
}
