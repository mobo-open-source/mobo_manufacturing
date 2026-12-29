/// Helpers that keep a list where the user left it when its rows are refreshed.
///
/// Odoo orders most lists by fields that the very actions on those lists
/// change. A work order, for instance, is ordered by `sequence, leave_id,
/// date_start, id`; *Start* sets `leave_id` and `date_start`, so re-fetching the
/// list after pressing Start puts the started row somewhere else — while the
/// scroll position stays, so it slides out of view. Odoo's own web list avoids
/// this by re-reading the row in place; these helpers do the same for lists the
/// app has to reload.
library;

/// [current] with every item replaced by its fresher version from [fresh]
/// (matched by [idOf]).
///
/// Same length, same positions: nothing is added, removed or moved. An item
/// [fresh] does not mention (deleted, hidden by access rules, or the read
/// failed) keeps its old version rather than vanishing from under the user.
List<T> replaceInPlace<T>(
  List<T> current,
  Iterable<T> fresh,
  int Function(T item) idOf,
) {
  final byId = {for (final item in fresh) idOf(item): item};
  return [for (final item in current) byId[idOf(item)] ?? item];
}

/// [fresh] arranged in the order of [previous].
///
/// Items [previous] already had keep their place; anything new follows, in the
/// order [fresh] gave it. Items only in [previous] are dropped (they no longer
/// exist). With an empty [previous] — the first load — [fresh] is returned as
/// the server ordered it.
List<T> keepOrder<T>(
  List<T> previous,
  List<T> fresh,
  int Function(T item) idOf,
) {
  if (previous.isEmpty) return fresh;

  final position = <int, int>{
    for (var i = 0; i < previous.length; i++) idOf(previous[i]): i,
  };
  final known = <T>[];
  final added = <T>[];
  for (final item in fresh) {
    (position.containsKey(idOf(item)) ? known : added).add(item);
  }
  known.sort((a, b) => position[idOf(a)]!.compareTo(position[idOf(b)]!));
  return [...known, ...added];
}
