import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/colors/app_colors.dart';

// Design tokens the Mobo form kit (select field, text field, buttons) reads.
// Named MoboTheme so it does not clash with the app's own AppTheme, which it
// leaves untouched.

class MoboTheme {
  static const Color primaryColor = AppColors.primary;
  static const Color white = Color(0xFFFFFFFF);
  static const Color dark = Color(0xFF101010);
  static const Color textPrimary = Color(0xFF101010);
  static const Color textSecondary = Color(0xFF666666);
  static const Color divider = Color(0xFFE0E0E0);
  static const Color darkSurface = Color(0xFF1E1E1E);
  static const Color fieldFill = Color(0xFFF2F4F6);
  static const Color primaryTint = Color(0xFFFCE7EE);
  static const Color darkPopupSurface = Color(0xFF2C2C2E);
  static final Color inputFillDark = Colors.grey[850]!;

  // ── Filter sheet tokens, as in mobo Event (and Billing) ──────────────────

  /// Light brand wash — primary at 8%.
  static const Color primaryWash = Color(0x14C03355);

  /// [primaryWash] laid over white (≈ #FAEFF2): the light-mode fill of the
  /// filter option chips and the Active Filters chips. Opaque on purpose — a
  /// translucent fill reads as a glowing box on a dark sheet.
  static final Color primaryTintSolid = Color.alphaBlend(primaryWash, white);

  /// Dark mode, option at rest (unselected chip): a neutral grey box.
  static final Color darkOptionFill = Colors.grey[700]!;
  static final Color darkOptionBorder = Colors.grey[600]!;

  /// Dark mode, an Active Filters chip: a deep brand box (≈ #4F242E) with the
  /// brand text lightened to stay readable on it (≈ #D66681).
  static final Color darkActiveFill = Color.alphaBlend(
    primaryColor.withValues(alpha: 0.3),
    darkSurface,
  );
  static final Color darkActiveBorder = primaryColor.withValues(alpha: 0.6);
  static final Color darkActiveText = HSLColor.fromColor(
    primaryColor,
  ).withLightness(0.62).toColor();

  /// Soft shadow of the list search field and its filter button.
  static const BoxShadow searchShadow = BoxShadow(
    color: Color(0x0A000000), // black @ 4%
    offset: Offset(3, 11),
    blurRadius: 8.5,
    spreadRadius: -3,
  );
  static const List<BoxShadow> search = <BoxShadow>[searchShadow];

  /// Outline of a field at rest. Light mode needs none — the grey fill stands
  /// out on the white card — but the dark fill is the dark card's own colour,
  /// so there a field would vanish without one.
  static Color restingBorderColor(bool isDark) =>
      isDark ? Colors.grey[700]! : Colors.transparent;

  static BorderSide restingBorderSide(bool isDark) =>
      isDark ? BorderSide(color: restingBorderColor(isDark)) : BorderSide.none;

  /// An inactive submit button: #BDBDBD (grey[700] in dark mode) with white
  /// text, as every Mobo app draws it.
  static const Color disabledButtonFill = Color(0xFFBDBDBD);
  static const Color disabledButtonText = Color(0xFFFFFFFF);
  static Color disabledButtonFillOn(bool isDark) =>
      isDark ? Colors.grey[700]! : disabledButtonFill;

  /// Headings and descriptions in grey.
  static Color secondaryLabelColor(bool isDark) =>
      isDark ? Colors.grey[400]! : Colors.grey[600]!;
  static Color hintColor(bool isDark) =>
      isDark ? Colors.grey[400]! : Colors.grey[600]!;

  static Color surface(bool isDark) => isDark ? darkSurface : white;
  static Color inputFill(bool isDark) => isDark ? inputFillDark : fieldFill;
  static Color textPrimaryOn(bool isDark) =>
      isDark ? Colors.white : textPrimary;
  static Color textSecondaryOn(bool isDark) =>
      isDark ? Colors.grey[400]! : textSecondary;

  static TextStyle fieldValueStyle(bool isDark) => TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: isDark ? Colors.white : dark,
  );

  /// Icons inside a form field (dropdown chevron, clear): white in dark mode,
  /// grey[700] in light — as mobo CRM.
  static Color fieldIconColor(bool isDark) =>
      isDark ? Colors.white : Colors.grey[700]!;

  /// The trailing chevron of every dropdown field: CRM's thin, unfilled
  /// `ArrowDown01`, dimmed to the hint colour while the field is disabled.
  static Widget dropdownChevron(
    bool isDark, {
    bool enabled = true,
    double size = 22,
  }) => Icon(
    HugeIcons.strokeRoundedArrowDown01,
    size: size,
    color: enabled ? fieldIconColor(isDark) : fieldHintStyle(isDark).color,
  );

  static TextStyle fieldHintStyle(bool isDark) => TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: isDark ? Colors.white54 : Colors.grey[600],
  );

  static TextStyle fieldLabelStyle(bool isDark) => TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: isDark ? Colors.white70 : const Color(0xFF7F7F7F),
  );

  /// mobo Event's form field: the input fill, 12 corners, no outline at rest
  /// in light mode (a 1px grey one in dark, where the fill is the card's own
  /// colour), a 2px brand ring on focus in both themes, red on error.
  static InputDecoration fieldDecoration(
    bool isDark, {
    String? hintText,
    Widget? prefixIcon,
    Widget? suffixIcon,
    String? errorText,
    EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(
      vertical: 14,
      horizontal: 12,
    ),
  }) {
    OutlineInputBorder border(BorderSide side) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: side,
    );
    final resting = border(restingBorderSide(isDark));
    return InputDecoration(
      hintText: hintText,
      hintStyle: fieldHintStyle(isDark),
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      errorText: errorText,
      isDense: true,
      contentPadding: contentPadding,
      filled: true,
      fillColor: inputFill(isDark),
      border: resting,
      enabledBorder: resting,
      disabledBorder: resting,
      focusedBorder: border(const BorderSide(color: primaryColor, width: 2)),
      errorBorder: border(const BorderSide(color: StatusColors.red)),
      focusedErrorBorder: border(
        const BorderSide(color: StatusColors.red, width: 2),
      ),
      errorStyle: const TextStyle(color: StatusColors.red, fontSize: 12),
    );
  }
}

class AppRadius {
  static const double xs = 4;
  static const double sm = 8;

  /// Segmented view selector, tab indicator.
  static const double control = 10;
  static const double md = 12;
  static const double lg = 16;

  /// Pill buttons and chips, counter pill, filter pill.
  static const double pill = 20;
}

class StatusColors {
  static const Color red = Color(0xFFEF4444);

  /// A yellow notice box (something to do before going on): pale yellow
  /// fill, a yellow hairline and dark amber text; a yellow wash with pale
  /// text in dark mode.
  static Color warningFill(bool isDark) =>
      isDark ? const Color(0x26EAB308) : const Color(0xFFFEF9C3);
  static Color warningBorder(bool isDark) =>
      isDark ? const Color(0x66EAB308) : const Color(0xFFFDE047);
  static Color warningText(bool isDark) =>
      isDark ? const Color(0xFFFDE68A) : const Color(0xFF854D0E);

  /// Draft, and anything due today.
  static const Color orange = Color(0xFFF97316);

  /// Ready / available.
  static const Color green = Color(0xFF00A63E);

  /// In progress.
  static const Color blue = Color(0xFF3B82F6);

  /// Finished, waiting for a last step (e.g. an order to close).
  static const Color teal = Color(0xFF14B8A6);

  /// Unknown / default; also what happens on its own later.
  static const Color grey = Color(0xFF6B7280);

  /// A starred (high-priority) record — the gold of Odoo's priority star.
  static const Color star = Color(0xFFF3CC00);

  /// The status badge of every list and form, as mobo CRM: [color] at 12% as
  /// the fill, the label in [color] at 11/w600, radius 18, no border. The
  /// same in both themes, so a state reads alike in light and dark mode.
  static Widget buildStatusBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}
