import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/widgets.dart';

import '../foundation/icons/d_icons.dart';
import 'platform.dart';

/// Search inside a picker, where the trigger already lives outside the menu.
class PickerComboboxSearch<T> extends StatelessWidget {
  const PickerComboboxSearch({
    super.key,
    required this.placeholder,
    this.inputKey,
    this.autofocus = false,
    this.semanticLabel,
    this.onSubmitted,
    this.trailing,
  });

  final Key? inputKey;
  final String placeholder;
  final bool autofocus;
  final String? semanticLabel;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => _PickerField(
    child: DComboboxInput<T>(
      key: inputKey,
      size: DControlSize.filter,
      variant: DInputGroupVariant.quiet,
      placeholder: placeholder,
      semanticLabel: semanticLabel ?? placeholder,
      registerAsAnchor: false,
      autofocus: autofocus,
      showTrigger: false,
      onSubmitted: onSubmitted,
      addons: [
        _magnifier,
        if (trailing != null)
          DInputGroupAddon(
            alignment: DInputGroupAddonAlignment.inlineEnd,
            child: trailing,
          ),
      ],
    ),
  );
}

/// The topic header's tag editor owns its text controller and selection.
class PickerInputSearch extends StatelessWidget {
  const PickerInputSearch({super.key, required this.input});

  final DInput input;

  @override
  Widget build(BuildContext context) => _PickerField(
    child: DInputGroup(
      size: DControlSize.filter,
      variant: DInputGroupVariant.quiet,
      children: [input, _magnifier],
    ),
  );
}

const _magnifier = DInputGroupAddon(child: DIcon(DIcons.magnifyingGlass));

class _PickerField extends StatelessWidget {
  const _PickerField({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: context.isTouch
        ? const EdgeInsets.fromLTRB(15, 4, 15, 10)
        : DInsets.menu,
    child: DPhoneSheet.page(child: DReferenceTextScale(child: child)),
  );
}
