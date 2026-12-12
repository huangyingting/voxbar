import 'package:material_ui/material_ui.dart';

/// Rebuilds [builder] only when [selector]'s result changes.
///
/// Listens to a broad [listenable] (e.g. `AppState`) but compares the selected
/// slice after every notification, so a widget showing the note list does not
/// rebuild when, say, a model download or the AI drawer changes. Lists, sets,
/// and maps are compared element-wise; everything else with `==`. Return a
/// `List` to select several values at once.
class StateSelector<T> extends StatefulWidget {
  const StateSelector({
    super.key,
    required this.listenable,
    required this.selector,
    required this.builder,
    this.child,
  });

  final Listenable listenable;
  final T Function() selector;
  final Widget Function(BuildContext context, T value, Widget? child) builder;
  final Widget? child;

  @override
  State<StateSelector<T>> createState() => _StateSelectorState<T>();
}

class _StateSelectorState<T> extends State<StateSelector<T>> {
  late T _value;

  @override
  void initState() {
    super.initState();
    _value = widget.selector();
    widget.listenable.addListener(_handleChange);
  }

  @override
  void didUpdateWidget(covariant StateSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.listenable, widget.listenable)) {
      oldWidget.listenable.removeListener(_handleChange);
      widget.listenable.addListener(_handleChange);
    }
    // The selector closure may capture new inputs from the parent.
    _value = widget.selector();
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_handleChange);
    super.dispose();
  }

  void _handleChange() {
    final next = widget.selector();
    if (selectionEquals(_value, next)) return;
    setState(() => _value = next);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _value, widget.child);
}

/// Shallow structural equality used by [StateSelector].
bool selectionEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!selectionEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Set && b is Set) {
    return a.length == b.length && a.containsAll(b);
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !selectionEquals(a[key], b[key])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}
