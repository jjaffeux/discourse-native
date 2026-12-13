import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/preference_storage_scope.dart';
import '../data/scalar_preference_repository.dart';
import '../data/site_preference_keys.dart';
import '../foundation/frame_safe_notifier.dart';

@PreferenceStorage.adapter(
  'MobilePlaceOrderController.keys owns the account-scoped place order.',
)
final class MobilePlaceOrderPersistence
    extends SharedPreferencesScalarPreferencePersistence<List<String>> {
  const MobilePlaceOrderPersistence();
  @override
  List<String>? readValue(SharedPreferences preferences, String key) =>
      preferences.getStringList(key);
  @override
  Future<bool> writeValue(
    SharedPreferences preferences,
    String key,
    List<String> value,
  ) => preferences.setStringList(key, value);
}

/// The phone dock's custom order and most recent unpinned destination,
/// stored independently for each forum account.
class MobilePlaceOrderController extends FrameSafeNotifier {
  MobilePlaceOrderController(
    String siteUrl,
    String accountIdentity, {
    ScalarPreferencePersistence<List<String>> persistence =
        const MobilePlaceOrderPersistence(),
  }) : _account = SitePreferenceIdentity.account(siteUrl, accountIdentity) {
    _store = ScalarPreferenceRepository(
      persistence: persistence,
      key: '${keys.of(siteUrl)}.${Uri.encodeComponent(accountIdentity)}',
      isCurrent: () => !isDisposed && !_retired,
    );
    keys.track(this, (controller, sites) => controller.forgetSites(sites));
  }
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
  late final ScalarPreferenceRepository<List<String>> _store;
  bool _retired = false;
  List<String> order = const [];
  bool _edited = false;
  bool _loaded = false;
  bool get loaded => _loaded;
  String? _recentPlace;
  String? get recentPlace => _recentPlace;

  /// [places] as [order] puts them: the ones it names first, in its sequence,
  /// then the rest in the order given. A name with no place among [places]
  /// is dropped, so a place the forum no longer offers leaves no gap and
  /// one it offers anew takes its default position among the unplaced.
  static List<T> apply<T>(
    List<T> places,
    List<String> order,
    String Function(T place) nameOf,
  ) {
    if (order.isEmpty) return places;
    final unplaced = {for (final place in places) nameOf(place): place};
    return [
      for (final name in order) ?unplaced.remove(name),
      ...unplaced.values,
    ];
  }

  /// [stored] with [shown], the places as they stand now, placed in that
  /// order. A stored name not among them, a place hidden for now, keeps its
  /// place after the one before it in [stored], or first, so [apply] brings
  /// it back where it was.
  static List<String> placed(List<String> stored, List<String> shown) {
    final showing = shown.toSet();
    final out = [...shown];
    String? before;
    for (final name in stored) {
      if (!showing.contains(name)) {
        out.insert(before == null ? 0 : out.indexOf(before) + 1, name);
      }
      before = name;
    }
    return out;
  }

  /// The shown places stand in the order [shown] now, written as [placed]
  /// says.
  Future<void> place(List<String> shown) => set(placed(order, shown));

  void forgetSites(ForgottenSites sites) {
    if (!sites.includes(_account.siteUrl, keys)) return;
    _retired = true;
    order = const [];
    _recentPlace = null;
    notifySafely();
  }

  Future<void> load() async {
    final (stored, recent) = await (_store.read(), _recent.read(_account)).wait;
    if (isDisposed || _retired) return;
    if (!_edited && stored != null) order = List.unmodifiable(stored);
    // A visit made while loading takes precedence over the stored one.
    _recentPlace ??= recent;
    _loaded = true;
    notifySafely();
  }

  Future<void> remember(String name) {
    if (isDisposed || _retired || name == _recentPlace) return Future.value();
    _recentPlace = name;
    return _recent.write(_account, name);
  }

  Future<void> set(List<String> value) {
    if (isDisposed || _retired || listEquals(value, order)) {
      return Future.value();
    }
    _edited = true;
    order = List.unmodifiable(value);
    notifySafely();
    return _store.write(order);
  }
}
