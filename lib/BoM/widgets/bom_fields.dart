import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/widgets/field_label.dart';
import '../../shared/widgets/mobo/mobo_select_field.dart';
import '../model/bom_models.dart';

/// A number typed into a field, or null when it is not one. A comma is read as
/// the decimal point, as a phone keyboard in many locales offers only that.
double? parseDecimal(String text) {
  final cleaned = text.trim().replaceAll(',', '.');
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

/// Keeps a field to what a decimal number is made of.
final List<TextInputFormatter> decimalInputFormatters = [
  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
];

/// Keeps a field to digits.
final List<TextInputFormatter> wholeNumberInputFormatters = [
  FilteringTextInputFormatter.digitsOnly,
];

/// The grey label above a form field, with a red star when it is required.
class BomFieldLabel extends StatelessWidget {
  final String text;
  final bool isRequired;

  const BomFieldLabel(this.text, {super.key, this.isRequired = false});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: FieldLabel(
        text: text,
        isRequired: isRequired,
        style: TextStyle(
          fontSize: 13,
          color: isDark ? Colors.grey[400] : Colors.grey[600],
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// A picker that searches Odoo as the user types (a many2one), for records far
/// too many to load up front — products above all.
///
/// A thin layer over [MoboSingleSelectField] that hands back the whole
/// [BomChoice] the user picked, not just its id.
class BomLookupField extends StatefulWidget {
  final int? selectedId;

  /// What the closed field shows for [selectedId].
  final String selectedLabel;
  final Future<List<BomChoice>> Function(String query) search;
  final ValueChanged<BomChoice?> onChanged;
  final String hint;
  final bool allowClear;
  final bool enabled;
  final String? errorText;

  /// Shown at the leading edge of the closed field.
  final Widget? prefixIcon;

  const BomLookupField({
    super.key,
    required this.selectedId,
    required this.selectedLabel,
    required this.search,
    required this.onChanged,
    this.hint = 'Select',
    this.allowClear = true,
    this.enabled = true,
    this.errorText,
    this.prefixIcon,
  });

  @override
  State<BomLookupField> createState() => _BomLookupFieldState();
}

class _BomLookupFieldState extends State<BomLookupField> {
  /// Everything a search has returned, so a pick can be turned back into the
  /// record it stood for.
  final Map<int, BomChoice> _known = {};

  @override
  Widget build(BuildContext context) {
    return MoboSingleSelectField<int>(
      selected: widget.selectedId,
      selectedLabel: widget.selectedLabel,
      hintText: widget.hint,
      panelTitle: widget.hint,
      allowClear: widget.allowClear,
      enabled: widget.enabled,
      errorText: widget.errorText,
      prefixIcon: widget.prefixIcon,
      search: (query) async {
        final found = await widget.search(query);
        for (final choice in found) {
          _known[choice.id] = choice;
        }
        return [
          for (final choice in found)
            MoboSelectOption<int>(value: choice.id, label: choice.name),
        ];
      },
      onChanged: (id) {
        if (id == null) {
          widget.onChanged(null);
          return;
        }
        widget.onChanged(_known[id] ?? BomChoice(id, widget.selectedLabel));
      },
    );
  }
}

/// A titled card that groups related fields or rows of the form and detail.
class BomSectionCard extends StatelessWidget {
  final String title;

  /// Shown after the title, e.g. a row count.
  final String? badge;

  /// A control at the end of the title row, e.g. an *Add* button.
  final Widget? trailing;
  final Widget child;

  /// The title as the MO form's section headings ("Components"): bold 18
  /// instead of semi-bold 16.
  final bool prominentTitle;

  /// A grey line under the title that runs to the card's edges, splitting
  /// the heading from the rows.
  final bool dividedTitle;

  /// With [dividedTitle], the space between the line and the first row: 16,
  /// the gap between two fields, so a form's first label doesn't sit on the
  /// line. A read-only detail whose rows carry their own padding passes less.
  final double dividedBodyTop;

  const BomSectionCard({
    super.key,
    required this.title,
    required this.child,
    this.badge,
    this.trailing,
    this.prominentTitle = false,
    this.dividedTitle = false,
    this.dividedBodyTop = 16,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final heading = Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              text: title,
              children: [
                if (badge != null)
                  TextSpan(
                    text: '  $badge',
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
              ],
            ),
            style: prominentTitle
                ? TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87,
                  )
                : TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.grey[900],
                  ),
          ),
        ),
        ?trailing,
      ],
    );

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.18)
                : Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // With [dividedTitle] the line has to reach the card's sides, so the
      // padding goes around the heading and the rows rather than the card.
      padding: dividedTitle ? null : const EdgeInsets.all(16),
      child: dividedTitle
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: heading,
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: isDark ? Colors.grey[700] : Colors.grey[200],
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, dividedBodyTop, 16, 16),
                  child: child,
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, const SizedBox(height: 12), child],
            ),
    );
  }
}

/// A label and its value on one line, for the read-only detail.
class BomValueRow extends StatelessWidget {
  final String label;
  final String value;

  const BomValueRow(this.label, this.value, {super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        // Both sides may wrap: a long label ("Manufacturing Readiness") next
        // to a long value, a translation, or a large accessibility text size
        // must not push the row past the edge of the card.
        children: [
          Flexible(
            flex: 5,
            child: Text(
              label,
              style: TextStyle(
                color: isDark ? Colors.grey[400] : Colors.grey[600],
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            flex: 6,
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
