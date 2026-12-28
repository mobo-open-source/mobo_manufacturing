import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../core/colors/app_colors.dart';
import 'mobo/mobo_theme.dart';
import 'mobo/mobo_loader.dart';

/// A versatile dropdown field widget that supports both **edit mode** and **view mode**.
///
/// Unlike a popup-based dropdown, the field itself is the search box: tap it
/// and start typing to filter [items] live, with matches dropping down right
/// below the field (built on Flutter's [Autocomplete]).
///
/// This is the single dropdown look used across the app. It supports:
/// * Toggle between editable dropdown and display text
/// * Type-to-filter directly in the field — no separate search popup
/// * Icon support (both `IconData` and `HugeIcon`)
/// * Full dark mode compatibility
class EditDropdownField extends StatefulWidget {
  final dynamic icon;
  final String fieldName;
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic>? value;
  final String? selectionValue;
  final Function(Map<String, dynamic>?)? onChanged;
  final bool isFieldEdit;

  /// Hides the label above the field (when the caller renders its own).
  final bool idNotNameShow;

  final bool hintRemove;
  final bool isRequired;

  /// Looks up what is typed on the server, for a list too long to hold in
  /// [items]. Its matches are added below those found in [items]; if it fails,
  /// only those are shown.
  final Future<List<Map<String, dynamic>>> Function(String query)? onSearch;

  /// Validation message shown under the field.
  final String? errorText;

  /// Optional second line under each option in the results list — used for
  /// extra context such as a lot's on-hand quantity. Null keeps the plain
  /// single-line option.
  final Widget? Function(Map<String, dynamic> item, bool isDark)?
  itemSubtitleBuilder;

  /// Disables the field and shows a spinner while options are being fetched.
  final bool isLoading;

  /// Fired when the results list opens / closes, for callers that need to
  /// react (e.g. hiding a floating action button behind the popup).
  final VoidCallback? onPopupOpened;
  final VoidCallback? onPopupDismissed;

  const EditDropdownField({
    super.key,
    this.icon,
    required this.fieldName,
    required this.items,
    this.value,
    this.selectionValue,
    this.onChanged,
    this.isFieldEdit = false,
    this.idNotNameShow = false,
    this.hintRemove = false,
    this.isRequired = false,
    this.onSearch,
    this.errorText,
    this.itemSubtitleBuilder,
    this.isLoading = false,
    this.onPopupOpened,
    this.onPopupDismissed,
  });

  @override
  State<EditDropdownField> createState() => _EditDropdownFieldState();
}

class _EditDropdownFieldState extends State<EditDropdownField>
    with WidgetsBindingObserver {
  /// The tallest the results list gets, and the shortest it is squeezed to
  /// before it opens on the other side of the field instead.
  static const double _maxOptionsHeight = 320;
  static const double _minOptionsHeight = 200;

  /// Space kept between the list and the field, and the list and the edge.
  static const double _optionsGap = 4;
  static const double _optionsEdge = 8;

  /// How long typing has to pause before the server is asked.
  static const Duration _searchDelay = Duration(milliseconds: 300);

  /// The latest query, so one typed over is not sent.
  int _searchId = 0;

  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  final GlobalKey _fieldKey = GlobalKey();
  Map<String, dynamic>? _selectedItem;

  @override
  void initState() {
    super.initState();
    _selectedItem = _resolveSelectedItem();
    _controller = TextEditingController(text: _getDropdownLabel(_selectedItem));
    _focusNode = FocusNode()..addListener(_handleFocusChange);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(EditDropdownField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_focusNode.hasFocus) return;

    // Some callers (e.g. a dropdown inside a dialog that only listens to
    // `onChanged`) never pass `value`/`selectionValue` back — they manage
    // the pick purely through the callback. For those, `value` stays null
    // across every rebuild, so re-deriving from props on every rebuild
    // (which happens whenever ANY sibling field in the same dialog
    // changes) would wipe out the user's just-made selection. Only
    // re-sync when the caller actually changed what it's asserting.
    final oldId = oldWidget.value?['id'] ?? oldWidget.selectionValue;
    final newId = widget.value?['id'] ?? widget.selectionValue;
    if (oldId == newId) return;

    final resolved = _resolveSelectedItem();
    setState(() {
      _selectedItem = resolved;
      _controller.text = _getDropdownLabel(resolved);
    });
  }

  /// The keyboard sliding up or away changes the room the results list has,
  /// and a dropdown does not otherwise notice: its own `MediaQuery` can have
  /// the insets removed (inside a dialog), so it is not rebuilt for them.
  @override
  void didChangeMetrics() {
    if (!_focusNode.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focusNode.hasFocus) setState(() {});
    });
  }

  /// Where the results list opens and how tall it may be: on the side of the
  /// field with more room, never under the keyboard or off the screen.
  ///
  /// Measured against the real window rather than the nearest `MediaQuery`,
  /// which a dialog or sheet may have stripped of the keyboard's insets.
  ({OptionsViewOpenDirection direction, double maxHeight}) _optionsRoom() {
    const fallback = (
      direction: OptionsViewOpenDirection.down,
      maxHeight: _maxOptionsHeight,
    );
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return fallback;

    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    final screenHeight = view.physicalSize.height / ratio;
    final keyboard = view.viewInsets.bottom / ratio;
    final navigationBar = view.padding.bottom / ratio;
    final statusBar = view.padding.top / ratio;

    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    final spaceBelow =
        screenHeight -
        (keyboard > navigationBar ? keyboard : navigationBar) -
        bottom -
        _optionsGap -
        _optionsEdge;
    final spaceAbove = top - statusBar - _optionsGap - _optionsEdge;

    final up = spaceBelow < _minOptionsHeight && spaceAbove > spaceBelow;
    final room = up ? spaceAbove : spaceBelow;
    return (
      direction: up
          ? OptionsViewOpenDirection.up
          : OptionsViewOpenDirection.down,
      maxHeight: room.clamp(96.0, _maxOptionsHeight),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus) {
      widget.onPopupOpened?.call();
      // Clearing (rather than just selecting) the text on focus is what
      // actually reopens the options list: RawAutocomplete only re-shows its
      // overlay when the controller's *text* changes, since that's the only
      // thing that clears its internal "already picked" state. Leaving the
      // previous label's text untouched (even with a text selection range
      // set) left the overlay gated shut on re-tap when something was
      // already selected. optionsBuilder treats an empty query as "show
      // everything" and still puts the current pick first via
      // `_withSelectedFirst`, so the full list reopens with the selection
      // pinned to the top.
      _controller.clear();
    } else {
      widget.onPopupDismissed?.call();
      // Discard an unfinished search and snap back to the committed value.
      _controller.text = _getDropdownLabel(_selectedItem);
    }
  }

  /// Resolves the text of an option, preferring `label`, then `display_name`,
  /// then `name`.
  String _getDropdownLabel(Map<String, dynamic>? item) {
    if (item == null) return '';

    final label = item['label'];
    final displayName = item['display_name'];
    final name = item['name'];

    if (label != null && label.toString().isNotEmpty) {
      return label.toString();
    }

    if (displayName != null && displayName.toString().isNotEmpty) {
      return displayName.toString();
    }

    if (name != null && name.toString().isNotEmpty) {
      return name.toString();
    }

    return '';
  }

  /// Looks an option up by `id`.
  ///
  /// Deliberately a plain loop rather than `firstWhere(orElse:)`: callers build
  /// [items] in many places and the literal often reifies narrower than
  /// `Map<String, dynamic>` (e.g. `Map<String, Object>` for an `{id, name}`
  /// literal), which makes an `orElse` closure fail its runtime type check.
  Map<String, dynamic>? _findById(Object? id) {
    for (final item in widget.items) {
      if (item['id'] == id) return item;
    }
    return null;
  }

  /// [local] followed by what the server finds for [query].
  ///
  /// [Autocomplete] ignores an answer that arrives after a newer query.
  Future<Iterable<Map<String, dynamic>>> _withServerMatches(
    String query,
    List<Map<String, dynamic>> local,
  ) async {
    final id = ++_searchId;
    await Future<void>.delayed(_searchDelay);
    final search = widget.onSearch;
    if (!mounted || id != _searchId || search == null) return local;
    try {
      final found = await search(query);
      final known = {for (final item in local) item['id']};
      return [
        ...local,
        for (final item in found)
          if (known.add(item['id'])) item,
      ];
    } catch (_) {
      return local;
    }
  }

  /// Moves the currently-selected item to the front of [items] so it's the
  /// first thing shown when the results list opens.
  List<Map<String, dynamic>> _withSelectedFirst(
    List<Map<String, dynamic>> items,
  ) {
    final selectedId = _selectedItem?['id'];
    if (selectedId == null) return items;

    final selectedIndex = items.indexWhere((item) => item['id'] == selectedId);
    if (selectedIndex <= 0) return items;

    final reordered = List<Map<String, dynamic>>.from(items);
    final selected = reordered.removeAt(selectedIndex);
    reordered.insert(0, selected);
    return reordered;
  }

  Map<String, dynamic>? _resolveSelectedItem() {
    if (widget.value != null) {
      // Prefer the entry from `items` so the label stays in sync with the list.
      return _findById(widget.value!['id']) ?? widget.value;
    }
    if (widget.selectionValue != null) {
      return _findById(widget.selectionValue) ?? const {};
    }
    return null;
  }

  void _selectItem(Map<String, dynamic> item) {
    // RawAutocomplete already writes the selected option's label into the
    // shared controller before this callback runs — don't overwrite it here.
    setState(() => _selectedItem = item);
    widget.onChanged?.call(item);
    // Deferred so it can't race with RawAutocomplete's own bookkeeping for
    // this same tap (unfocusing synchronously here was clobbering the
    // just-set text on some dropdowns).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.unfocus();
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedItem = null;
      _controller.clear();
    });
    widget.onChanged?.call(null);
    // Keep the field active so the full list stays open and a replacement can
    // be picked straight away, instead of having to tap back into the field.
    if (!_focusNode.hasFocus) _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.isFieldEdit && !widget.isLoading;
    final room = _optionsRoom();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.idNotNameShow)
          widget.isRequired
              ? Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: widget.fieldName,
                        style: MoboTheme.fieldLabelStyle(isDark),
                      ),
                      // Red bold, as every Mobo form marks a required field.
                      const TextSpan(
                        text: ' *',
                        style: TextStyle(
                          color: StatusColors.red,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                )
              : Text(
                  widget.fieldName,
                  style: MoboTheme.fieldLabelStyle(isDark),
                ),
        if (!widget.idNotNameShow) const SizedBox(height: 10),
        Container(
          key: _fieldKey,
          // mobo Event's field: the app's input fill, 12 corners; the
          // outline (none in light mode) is the TextField's own below.
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            color: MoboTheme.inputFill(isDark),
          ),
          child: Autocomplete<Map<String, dynamic>>(
            focusNode: _focusNode,
            textEditingController: _controller,
            optionsMaxHeight: room.maxHeight,
            optionsViewOpenDirection: room.direction,
            displayStringForOption: _getDropdownLabel,
            optionsBuilder: (textEditingValue) {
              if (!enabled) return const Iterable<Map<String, dynamic>>.empty();
              final text = textEditingValue.text.trim();

              // Opening a dropdown that already has a pick leaves that pick's
              // label sitting in the field. Treat that as "not searching yet"
              // so the whole list opens (with the pick first and highlighted)
              // rather than the single row the label happens to match.
              final isUntouchedSelection =
                  _selectedItem != null &&
                  text == _getDropdownLabel(_selectedItem).trim();

              final query = isUntouchedSelection ? '' : text.toLowerCase();
              final filtered = query.isEmpty
                  ? widget.items
                  : widget.items
                        .where(
                          (item) => _getDropdownLabel(
                            item,
                          ).toLowerCase().contains(query),
                        )
                        .toList();
              final local = _withSelectedFirst(filtered);
              // Any answer still on its way is for an older query.
              if (query.isEmpty || widget.onSearch == null) {
                _searchId++;
                return local;
              }
              return _withServerMatches(query, local);
            },
            onSelected: _selectItem,
            fieldViewBuilder:
                (context, controller, focusNode, onFieldSubmitted) {
                  return TextField(
                    controller: controller,
                    focusNode: focusNode,
                    enabled: enabled,
                    cursorColor: MoboTheme.primaryColor,
                    style: MoboTheme.fieldValueStyle(isDark),
                    decoration: InputDecoration(
                      // Outline in the error colour rather than dropping the
                      // border, so an invalid required field reads as invalid
                      // instead of merely unstyled.
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: const BorderSide(
                          color: AppColors.error,
                          width: 1.5,
                        ),
                      ),
                      focusedErrorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: const BorderSide(
                          color: AppColors.error,
                          width: 2,
                        ),
                      ),
                      errorText: widget.errorText,
                      hintText: widget.isLoading
                          ? 'Loading…'
                          : widget.hintRemove
                          ? widget.fieldName
                          : 'Select ${widget.fieldName}',
                      hintStyle: MoboTheme.fieldHintStyle(isDark),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 14,
                      ),
                      prefixIcon: widget.icon != null
                          ? widget.icon is IconData
                                ? Icon(
                                    widget.icon,
                                    size: 20,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black54,
                                  )
                                : Padding(
                                    padding: const EdgeInsets.all(10.0),
                                    child: HugeIcon(
                                      icon: widget.icon,
                                      size: 20,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black54,
                                    ),
                                  )
                          : null,
                      suffixIcon: widget.isLoading
                          ? Padding(
                              padding: const EdgeInsets.all(14.0),
                              child: SizedBox(
                                height: 14,
                                width: 14,
                                child: MoboLoader(color: AppColors.primary),
                              ),
                            )
                          : (enabled && _selectedItem != null)
                          ? IconButton(
                              icon: Icon(
                                Icons.clear_rounded,
                                size: 18,
                                color: MoboTheme.fieldIconColor(isDark),
                              ),
                              tooltip: 'Clear',
                              onPressed: _clearSelection,
                            )
                          : Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: MoboTheme.dropdownChevron(
                                isDark,
                                enabled: enabled,
                              ),
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: MoboTheme.restingBorderSide(isDark),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: MoboTheme.restingBorderSide(isDark),
                      ),
                      disabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: MoboTheme.restingBorderSide(isDark),
                      ),
                      // Mobo in both themes.
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: const BorderSide(
                          color: MoboTheme.primaryColor,
                          width: 2,
                        ),
                      ),
                    ),
                  );
                },
            optionsViewBuilder: (context, onSelected, options) {
              return Align(
                alignment: room.direction == OptionsViewOpenDirection.up
                    ? Alignment.bottomLeft
                    : Alignment.topLeft,
                // mobo CRM's dropdown menu: the surface colour, elevation 4,
                // 16 corners.
                child: Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  clipBehavior: Clip.antiAlias,
                  color: isDark ? MoboTheme.darkPopupSurface : Colors.white,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: room.maxHeight),
                    child: options.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              'No ${widget.fieldName.toLowerCase()} found',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            shrinkWrap: true,
                            itemCount: options.length,
                            itemBuilder: (context, index) {
                              final item = options.elementAt(index);
                              final isSelected =
                                  item['id'] == _selectedItem?['id'];
                              final subtitle = widget.itemSubtitleBuilder?.call(
                                item,
                                isDark,
                              );

                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                child: Material(
                                  color: Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    onTap: () => onSelected(item),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? AppColors.primary.withValues(
                                                alpha: isDark ? 0.2 : 0.1,
                                              )
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  _getDropdownLabel(item),
                                                  style: TextStyle(
                                                    color: isSelected
                                                        ? AppColors.primary
                                                        : (isDark
                                                              ? Colors.white
                                                              : Colors.black87),
                                                    fontWeight: isSelected
                                                        ? FontWeight.w600
                                                        : FontWeight.w400,
                                                  ),
                                                ),
                                                if (subtitle != null) ...[
                                                  const SizedBox(height: 2),
                                                  subtitle,
                                                ],
                                              ],
                                            ),
                                          ),
                                          if (isSelected) ...[
                                            const SizedBox(width: 8),
                                            Icon(
                                              Icons.check_circle_rounded,
                                              size: 18,
                                              color: AppColors.primary,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
