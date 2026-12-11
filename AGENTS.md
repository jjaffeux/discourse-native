# Project agent instructions

## Task workflow

- At the start of each new task, pull the latest changes from `origin/main` into local `main`. Use the updated `main` as the base for any new task branch or worktree.
- When you believe the task is complete and the user has yet to specify the next step, summarize the result and present the choices below using `AskUserQuestion` or the equivalent structured question tool. In Codex, use `request_user_input_async` in Default mode or `request_user_input` in Plan mode.
  1. Commit the changes to `main` and push to `origin/main`.
  2. Deploy to the connected iPhone.
  3. Describe more changes to make.

## Native mockup requirements

- Use only the production look of the Native mockups as the visual reference when implementing or reviewing app UI.
- Before implementing a Native mockup UI, verify that Discourse core already exposes the API and response fields it needs.
- Skip any part of a mockup that depends on a missing endpoint, response field, or server capability. Continue with the parts supported by existing APIs and report the missing dependency.

## UI kit usage

- All application UI components must use the project's Native component library (the UI kit), imported through `package:discourse_native/discourse_ui.dart`. This is mandatory for every screen, plugin, toolbar, dialog, picker, menu, and styleguide example. Follow `docs/component-library/conventions.md` and consult the styleguide and catalogue before choosing or implementing UI.
- Use `DButton`/`DButton.iconOnly` for actions, `DToggle`/`DToggleGroup` for toggle controls, `DSelect`/`DCombobox` for selections, and `DDropdownMenu`/`DContextMenu` for menus. Other controls and visual components must use their corresponding Native components.
- Do not use raw Material or Cupertino controls, introduce another component library, or build bespoke replacements. Existing code and old migration exceptions are not permission to bypass the UI kit. Raw framework controls belong only inside the UI kit's implementation.
- Hit areas match visible component bounds, with one exception the kit owns: on a phone, `DTouchTargets` gives each kit control drawn under 44 points the mockup's invisible 44 by 44 area, and `DTouchFields` draws a page's own fields 48 points tall (see `docs/touch-target-mockup-parity.md`). Do not add any other invisible target padding, minimum tap-target sizes, expanded resize strips, or hit routing through gaps. Keep ordinary visual padding and text scaling inside the component.
- Flutter layout, text, focus, and semantics primitives may compose Native components; they must not recreate a control's appearance or interaction. The kit owns control sizes, states, hover/focus styling, loading indicators, and accessible targets. Use its existing variants and size presets instead of local control geometry.
- Before proposing a new UI kit feature or option, inspect the existing components and their callers. Prefer updating or replacing an existing API or behavior over adding another option. When replacing an API or option, migrate its callers and remove the old API or option in the same change.
- If the UI kit does not contain a component needed for the requested work, or an existing component lacks a required option or behavior, stop and ask the user how they want to proceed. Do not add, extend, substitute, or work around the component without the user's direction.

## Running tests

- Only run the tests added for the task and the tests directly related to the code it changes (typically the `foo_test.dart` beside a changed `foo.dart`, plus any suite that pins the touched behavior). Run them by file path, e.g. `flutter test test/foo_test.dart`.
- Do not run the full test suite (`flutter test` with no paths). CI runs the full suite; locally it is slow and not required to finish a task.

## Git worktree conventions

- When the user says "merge in main from a worktree," merge the worktree's branch into the repository's `main` branch from the repository's main checkout. Do not perform the final merge inside the worktree and do not merge `main` into the worktree.
