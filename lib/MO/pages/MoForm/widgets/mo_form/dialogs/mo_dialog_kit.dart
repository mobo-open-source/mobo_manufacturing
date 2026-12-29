import 'package:flutter/material.dart';

import '../../../../../../core/colors/app_colors.dart';
import '../../../../../../shared/widgets/mobo/mobo_loader.dart';
import '../../../../../../shared/widgets/dialog_heading.dart';
import '../../../../../../shared/widgets/mobo/mobo_theme.dart';

export '../../../../../../shared/widgets/mobo/mobo_submit_button.dart';

/// Look shared by the manufacturing dialogs, matching the rest of the app:
/// a white card, a grey label above a softly filled field with no border, and
/// brand-coloured buttons — in dark mode too, as in mobo Event and Field
/// Service: what is Mobo in light mode stays Mobo in dark mode.
class MoDialogStyle {
  const MoDialogStyle._();

  /// The app's dialog surface: white, near-black (#1E1E1E) in dark mode.
  static Color surface(bool isDark) => MoboTheme.surface(isDark);

  /// Fill of a text field, the app's input fill (as [EditDropdownField]).
  static Color fieldFill(bool isDark) => MoboTheme.inputFill(isDark);

  static Color label(bool isDark) =>
      isDark ? Colors.white70 : const Color(0xff7F7F7F);

  static Color text(bool isDark) => isDark ? Colors.white : Colors.black87;

  static Color muted(bool isDark) => isDark ? Colors.white54 : Colors.black45;

  static Color accent(bool isDark) => AppColors.primary;
}

/// The dialog frame: white, softly rounded, with a title (and optional
/// subtitle), scrollable content and a button area.
class MoAlertDialog extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget content;
  final Widget actions;

  /// Shows a close ("x") icon at the end of the title row when set, instead
  /// of relying on a cancel/discard action button to dismiss the dialog.
  final VoidCallback? onClose;

  const MoAlertDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.subtitle,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AlertDialog(
      backgroundColor: MoDialogStyle.surface(isDark),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: EdgeInsets.zero,
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      title: DialogHeading(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 18,
                      color: MoDialogStyle.text(isDark),
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w400,
                        fontSize: 13,
                        color: MoDialogStyle.label(isDark),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (onClose != null)
              SizedBox(
                width: 28,
                height: 28,
                child: Theme(
                  data: Theme.of(context).copyWith(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: IconButton(
                    onPressed: onClose,
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.close,
                      size: 20,
                      color: MoDialogStyle.muted(isDark),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      content: SizedBox(
        // Full width of the dialog, whatever the content is.
        width: double.maxFinite,
        child: content,
      ),
      actions: [actions],
    );
  }
}

/// A grey label above a field, as used everywhere in the app's forms.
class MoFieldLabel extends StatelessWidget {
  final String text;

  const MoFieldLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 13, color: MoDialogStyle.label(isDark)),
      ),
    );
  }
}

/// Field decoration: soft fill, no resting border, primary outline on focus.
/// A dialog's fields carry no leading icon: the label above says what they are.
InputDecoration moFieldDecoration(
  BuildContext context, {
  String? hint,
  Widget? suffixIcon,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  // mobo Event's form field, the same as on the form pages.
  return MoboTheme.fieldDecoration(
    isDark,
    hintText: hint,
    suffixIcon: suffixIcon,
  );
}

/// Text style of a value typed into a [moFieldDecoration] field.
TextStyle moFieldTextStyle(BuildContext context) =>
    MoboTheme.fieldValueStyle(Theme.of(context).brightness == Brightness.dark);

/// A message under the fields: red for something to fix, amber for a heads-up.
class MoInlineMessage extends StatelessWidget {
  final String text;
  final bool isError;

  const MoInlineMessage({super.key, required this.text, this.isError = true});

  @override
  Widget build(BuildContext context) {
    final color = isError ? AppColors.error : Colors.orange.shade800;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 16,
            color: color,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, color: color, height: 1.3),
          ),
        ),
      ],
    );
  }
}

/// One button of a dialog.
class MoDialogAction {
  final String label;
  final VoidCallback? onPressed;

  const MoDialogAction(this.label, this.onPressed);
}

/// Button area of a dialog.
///
/// • one action → `[ Cancel ] [ Action ]` side by side
/// • several → the main action full width, the others below it, then a quiet
///   cancel — long labels such as "Set Quantities & Validate" never get
///   squeezed into half a row
///
/// While [busy] every button is disabled and the main action shows a spinner.
class MoDialogActions extends StatelessWidget {
  final String cancelLabel;
  final VoidCallback? onCancel;

  /// Main action first, then any alternatives.
  final List<MoDialogAction> actions;
  final bool busy;

  const MoDialogActions({
    super.key,
    required this.actions,
    required this.onCancel,
    this.cancelLabel = 'Cancel',
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = MoDialogStyle.accent(isDark);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    const padding = EdgeInsets.symmetric(vertical: 12);

    // Grey with white text while it cannot be pressed; brand with the wave
    // loader while it runs.
    final disabled = disabledButtonColors(isDark, busy: busy);
    Widget primary(MoDialogAction action) => ElevatedButton(
      onPressed: busy ? null : action.onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: disabled.background,
        disabledForegroundColor: disabled.foreground,
        elevation: 0,
        padding: padding,
        shape: shape,
      ),
      child: busy
          ? ButtonLoading(label: action.label, loaderSize: 22, fontSize: 14)
          : Text(
              action.label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
    );

    Widget outlined(String label, VoidCallback? onPressed) => OutlinedButton(
      onPressed: busy ? null : onPressed,
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: accent),
        padding: padding,
        shape: shape,
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.bold, color: accent),
      ),
    );

    if (actions.length <= 1) {
      return Row(
        children: [
          Expanded(child: outlined(cancelLabel, onCancel)),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 10),
            Expanded(child: primary(actions.first)),
          ],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        primary(actions.first),
        for (final action in actions.skip(1)) ...[
          const SizedBox(height: 10),
          outlined(action.label, action.onPressed),
        ],
        const SizedBox(height: 4),
        TextButton(
          onPressed: busy ? null : onCancel,
          child: Text(
            cancelLabel,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: MoDialogStyle.label(isDark),
            ),
          ),
        ),
      ],
    );
  }
}

/// mobo CRM's form dialog (its "Add Pipeline"): the title in bold with a grey
/// close icon at the end of its row, a grey line under it from edge to edge,
/// the fields scrolling under that, and one full-width [MoboSubmitButton] below
/// them that stays in view. No Cancel button — the close icon is the way out.
///
/// While [busy] the close icon, the barrier and system back do nothing, so a
/// request in flight cannot be walked away from halfway.
class MoFormDialog extends StatelessWidget {
  final String title;
  final Widget child;

  /// The [MoboSubmitButton].
  final Widget submit;
  final bool busy;

  /// Defaults to closing the dialog.
  final VoidCallback? onClose;

  const MoFormDialog({
    super.key,
    required this.title,
    required this.child,
    required this.submit,
    this.busy = false,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      canPop: !busy,
      child: Dialog(
        backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: busy
                          ? null
                          : (onClose ?? () => Navigator.of(context).pop()),
                      icon: const Icon(Icons.close, color: Colors.grey),
                      iconSize: 24,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 40,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: isDark ? Colors.grey[700] : Colors.grey[200],
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: child,
                ),
              ),
              Padding(padding: const EdgeInsets.all(20), child: submit),
            ],
          ),
        ),
      ),
    );
  }
}

/// mobo CRM's field label: grey 14/w500 with a red bold " *" when
/// [isRequired], 10px above its field.
class MoFormLabel extends StatelessWidget {
  final String text;
  final bool isRequired;

  const MoFormLabel(this.text, {super.key, this.isRequired = false});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text.rich(
        TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: MoDialogStyle.label(isDark),
          ),
          children: [
            if (isRequired)
              const TextSpan(
                text: ' *',
                style: TextStyle(
                  color: StatusColors.red,
                  fontWeight: FontWeight.bold,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
