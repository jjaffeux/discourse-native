import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:flutter/widgets.dart';

import 'event_controller.dart';
import 'event_data.dart';

/// Builds with [person]'s label and the line beneath it under the site's
/// current name policy. Outside the plugin's services a person has core's
/// default.
class EventPersonName extends StatelessWidget {
  const EventPersonName({
    super.key,
    required this.siteUrl,
    required this.person,
    required this.builder,
  });

  final String siteUrl;
  final EventPerson person;
  final Widget Function(BuildContext context, String label, String? secondary)
  builder;

  Widget _build(BuildContext context, NamePolicy policy) => builder(
    context,
    policy.person(username: person.username, name: person.name),
    policy.personSecondaryLine(username: person.username, name: person.name),
  );

  @override
  Widget build(BuildContext context) {
    final siteState = PluginUiScope.maybe(
      context,
      eventControllerKey,
    )?.siteState;
    if (siteState == null) {
      return _build(context, NamePolicy.usernameFirst);
    }
    return PluginNamePolicyBuilder(
      siteState: siteState,
      site: siteUrl,
      builder: _build,
    );
  }
}
