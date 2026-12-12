import 'package:discourse_native/l10n/strings.dart';

import 'site_lookup_failure.dart';
import 'write_failure.dart';

/// A lookup marked unreachable can still carry an HTTP response. In that case
/// use the action's [fallback] to avoid blaming connectivity. Treat access
/// refusals on connected forums as account errors and keep raw exceptions private.
String failureText(Object? error, {required String fallback}) =>
    switch (error) {
      WriteException(:final message) => message,
      HttpBasicAuthenticationRequired(:final message) => message,
      SiteLookupException(
        failure: SiteLookupFailure.notDiscourse,
        statusCode: 401 || 403,
      ) =>
        appL10n.thisAccountCanTAccessThat,
      SiteLookupException(
        failure: SiteLookupFailure.unreachable,
        statusCode: _?,
      ) =>
        fallback,
      SiteLookupException(:final message) => message,
      _ => fallback,
    };
