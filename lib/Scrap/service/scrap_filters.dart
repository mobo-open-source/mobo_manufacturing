/// The domain leaf for the status chips of the Scrap filter sheet, or null when
/// none is chosen.
///
/// The chips are alternatives, as the filters of one group are in Odoo's search
/// view: a scrap is never draft and done at once, so asking for both lists both
/// kinds rather than none.
List<dynamic>? scrapStateLeaf(List<String>? filter) {
  final states = [
    for (final state in const ['draft', 'done'])
      if (filter?.contains(state) ?? false) state,
  ];
  if (states.isEmpty) return null;
  return states.length == 1
      ? ['state', '=', states.single]
      : ['state', 'in', states];
}
