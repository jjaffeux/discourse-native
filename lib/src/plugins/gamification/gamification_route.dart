import 'gamification_models.dart';

final class GamificationRoute {
  const GamificationRoute({
    this.boardId,
    this.period,
    this.admin = false,
    this.create = false,
  });
  final int? boardId;
  final GamificationPeriod? period;
  final bool admin, create;
  GamificationQuery get query => GamificationQuery(
    target: boardId == null
        ? const DefaultLeaderboard()
        : LeaderboardById(boardId!),
    period: period,
  );
  String get id {
    final suffix = boardId == null ? '' : '/$boardId';
    if (admin) return 'gamification/admin${create ? '/new' : suffix}';
    final path = 'gamification$suffix';
    return period == null ? path : '$path?period=${period!.wire}';
  }

  static GamificationRoute? parse(String id) {
    final uri = Uri.tryParse(id);
    if (uri == null) return null;
    final admin = RegExp(
      r'^gamification/admin(?:/(new|[1-9][0-9]*))?$',
    ).firstMatch(uri.path);
    if (admin != null) return _fromTarget(admin[1], admin: true);
    final match = RegExp(
      r'^gamification(?:/([1-9][0-9]*))?$',
    ).firstMatch(uri.path);
    if (match == null) return null;
    try {
      return _fromTarget(match[1], period: uri.queryParameters['period']);
    } on FormatException {
      return null;
    }
  }

  static GamificationRoute? web(String path, Map<String, String> params) {
    final admin = RegExp(
      r'^/admin/plugins/discourse-gamification(?:/leaderboards(?:/(new|[1-9][0-9]*)(?:/edit)?)?)?(?:\.json)?/?$',
    ).firstMatch(path);
    if (admin != null) return _fromTarget(admin[1], admin: true);
    if (RegExp(r'^/admin/plugins/gamification(?:\.json)?/?$').hasMatch(path)) {
      return const GamificationRoute(admin: true);
    }
    final match = RegExp(
      r'^/leaderboard(?:/([1-9][0-9]*))?(?:\.json)?/?$',
    ).firstMatch(path);
    if (match == null) return null;
    return _fromTarget(match[1], period: params['period']);
  }

  static GamificationRoute? _fromTarget(
    String? target, {
    bool admin = false,
    String? period,
  }) {
    if (admin && target == 'new') {
      return const GamificationRoute(admin: true, create: true);
    }
    final boardId = target == null ? null : int.tryParse(target);
    if (target != null && boardId == null) return null;
    try {
      return GamificationRoute(
        admin: admin,
        boardId: boardId,
        period: period == null ? null : GamificationPeriod.decode(period),
      );
    } on GamificationUnsupportedResponse {
      return null;
    }
  }
}
