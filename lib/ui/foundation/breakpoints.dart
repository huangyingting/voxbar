import 'package:material_ui/material_ui.dart';

/// Window size classes driving the responsive shell.
enum WindowSize {
  /// Phones and narrow windows: bottom navigation, one pane at a time.
  compact,

  /// Tablets and half-screen desktop windows: navigation rail, one or two panes.
  medium,

  /// Full desktop windows: navigation rail with list and detail side by side.
  expanded,
}

class Breakpoints {
  const Breakpoints._();

  static const double medium = 640;
  static const double expanded = 1100;

  /// Minimum content width (after the rail) for list + detail side by side.
  static const double twoPane = 760;

  static WindowSize of(double width) => width >= expanded
      ? WindowSize.expanded
      : width >= medium
      ? WindowSize.medium
      : WindowSize.compact;
}

extension WindowSizeContext on BuildContext {
  WindowSize get windowSize => Breakpoints.of(MediaQuery.sizeOf(this).width);
}
