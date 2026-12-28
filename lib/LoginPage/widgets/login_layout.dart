import 'dart:math' as math;

import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import 'login_field_icon.dart';

/// The layout of every sign-in screen (server, credentials), as in mobo CRM.
///
/// • the background artwork
/// • the logo and "mobo manufacturing" wordmark pinned at the top
/// • the [title] and [subtitle], then the form, centred below
/// • an optional [backButton] drawn over the page
///
/// A phone on its side is too short for a pinned header, so there the header
/// scrolls with the form as one page.
class LoginLayout extends StatelessWidget {
  /// Heading shown above the form.
  final String title;

  /// Supporting line shown under [title].
  final String subtitle;

  /// The form content, themed so its fields use the login look.
  final Widget child;

  /// Optional widget drawn over the page, normally a [Positioned] back arrow.
  final Widget? backButton;

  const LoginLayout({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.backButton,
  });

  /// Below this height a phone on its side is too short for a header pinned
  /// above the form.
  static const double _shortScreenHeight = 500;

  /// Wraps the form so every field underneath picks up the login look.
  Widget _themedForm(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(
        inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
          errorStyle: const TextStyle(color: Colors.white),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.red[900]!, width: 1.0),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Colors.white, width: 1.5),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final compact =
        MediaQuery.orientationOf(context) == Orientation.landscape &&
        MediaQuery.sizeOf(context).height < _shortScreenHeight;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[950] : Colors.grey[50],
                image: DecorationImage(
                  image: const AssetImage('assets/background.png'),
                  fit: BoxFit.cover,
                  colorFilter: ColorFilter.mode(
                    isDark ? Colors.black : Colors.white,
                    BlendMode.dstATop,
                  ),
                  onError: (exception, stackTrace) {},
                ),
              ),
            ),
          ),
          if (compact)
            Positioned.fill(
              child: _LoginCompactBody(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LoginAppHeader(),
                    const SizedBox(height: 16),
                    _buildSignInHeader(),
                    const SizedBox(height: 24),
                    _themedForm(context),
                  ],
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, viewportConstraints) {
                return Column(
                  children: [
                    const SafeArea(
                      child: Padding(
                        padding: EdgeInsets.only(top: 68),
                        child: LoginAppHeader(),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: ConstrainedBox(
                          // Less the room the header above takes.
                          constraints: BoxConstraints(
                            minHeight: math.max(
                              0,
                              viewportConstraints.maxHeight - 180,
                            ),
                          ),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 400),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24.0,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _buildSignInHeader(),
                                    const SizedBox(height: 40),
                                    _themedForm(context),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          if (backButton != null) backButton!,
        ],
      ),
    );
  }

  /// Builds the [title] and [subtitle] block shown above the form.
  Widget _buildSignInHeader() {
    return Column(
      children: [
        Text(
          title,
          style: GoogleFonts.manrope(
            fontWeight: FontWeight.w600,
            color: Colors.white,
            fontSize: 22,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: GoogleFonts.manrope(
            color: Colors.white70,
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// The logo and the "mobo manufacturing" wordmark at the top of the sign-in
/// screens.
class LoginAppHeader extends StatelessWidget {
  const LoginAppHeader({super.key});

  /// Height of the logo artwork.
  static const double logoHeight = 32;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      // Scales down rather than overflowing on a very narrow phone.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/manufacturing-icon.png',
              height: logoHeight,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const Icon(
                Icons.precision_manufacturing,
                color: Colors.white,
                size: logoHeight,
              ),
            ),
            const SizedBox(width: 12),
            const Text(
              'mobo manufacturing',
              style: TextStyle(
                fontFamily: 'Manrope',
                fontWeight: FontWeight.bold,
                fontSize: 28,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The landscape body of the sign-in screens: one page that scrolls as a
/// whole, header and form stacked in a single column, centred and capped to a
/// readable width inside the safe area.
class _LoginCompactBody extends StatelessWidget {
  final Widget child;

  const _LoginCompactBody({required this.child});

  static const _padding = EdgeInsets.fromLTRB(24, 12, 24, 16);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            padding: _padding,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(
                  0,
                  constraints.maxHeight - _padding.vertical,
                ),
              ),
              child: Align(
                alignment: Alignment.center,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The back arrow of the sign-in screens, top left, as in mobo CRM.
class LoginBackButton extends StatelessWidget {
  /// Called on tap; the arrow is dimmed and inactive when null.
  final VoidCallback? onPressed;

  const LoginBackButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 8,
      left: 16,
      child: IconButton(
        tooltip: 'Back',
        icon: Icon(
          Icons.arrow_back_ios,
          color: onPressed == null ? Colors.white54 : Colors.white,
          size: 20,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// The white text field of the sign-in screens.
///
/// Shows an error icon in place of [suffixIcon] when [hasError] is true.
class LoginTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final IconData prefixIcon;
  final TextInputType? keyboardType;
  final bool obscureText;
  final bool enabled;
  final String? Function(String?)? validator;
  final Widget? suffixIcon;
  final bool hasError;
  final ValueChanged<String>? onChanged;
  final AutovalidateMode? autovalidateMode;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Hints for the platform autofill service, such as `AutofillHints.username`.
  final List<String>? autofillHints;

  const LoginTextField({
    super.key,
    required this.controller,
    required this.hint,
    required this.prefixIcon,
    this.keyboardType,
    this.obscureText = false,
    this.enabled = true,
    this.validator,
    this.suffixIcon,
    this.hasError = false,
    this.onChanged,
    this.autovalidateMode,
    this.focusNode,
    this.autofocus = false,
    this.autofillHints,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      cursorColor: Colors.black,
      style: GoogleFonts.manrope(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: Colors.black,
      ),
      controller: controller,
      autofillHints: autofillHints,
      focusNode: focusNode,
      autofocus: autofocus,
      keyboardType: keyboardType,
      obscureText: obscureText,
      enabled: enabled,
      validator: validator,
      autovalidateMode: autovalidateMode,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.manrope(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          color: Colors.black.withValues(alpha: .4),
        ),
        prefixIcon: SizedBox(
          width: 48,
          height: 48,
          child: Center(child: LoginFieldIcon(prefixIcon, enabled: enabled)),
        ),
        suffixIcon: hasError
            ? const Icon(Icons.error_outline, color: Colors.red, size: 20)
            : suffixIcon,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 16,
        ),
      ),
    );
  }
}

/// The database picker of the sign-in screens.
///
/// Duplicate [items] are dropped; passing null to [onChanged] disables it.
class LoginDropdownField extends StatelessWidget {
  final String hint;
  final String? value;
  final List<String> items;
  final void Function(String?)? onChanged;
  final String? Function(String?)? validator;
  final bool hasError;
  final AutovalidateMode? autovalidateMode;

  const LoginDropdownField({
    super.key,
    required this.hint,
    required this.value,
    required this.items,
    required this.onChanged,
    required this.validator,
    this.hasError = false,
    this.autovalidateMode,
  });

  @override
  Widget build(BuildContext context) {
    final uniqueItems = items.toSet().toList();
    final safeValue = uniqueItems.contains(value) ? value : null;
    final bool isEnabled = onChanged != null;

    return DropdownButtonHideUnderline(
      child: DropdownButtonFormField2<String>(
        value: safeValue,
        isExpanded: true,
        autovalidateMode: autovalidateMode,
        hint: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            hint,
            style: GoogleFonts.manrope(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: Colors.black.withValues(alpha: .4),
            ),
          ),
        ),
        decoration: InputDecoration(
          enabled: isEnabled,
          prefixIcon: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: LoginFieldIcon(Icons.storage, enabled: isEnabled),
            ),
          ),
          // With a prefix icon the start padding is unused: the value sits
          // just after the icon, as in the text fields.
          contentPadding: const EdgeInsets.fromLTRB(0, 14, 14, 14),
          suffixIcon: (hasError && (safeValue == null || safeValue.isEmpty))
              ? Icon(
                  HugeIcons.strokeRoundedAlertCircle,
                  color: Colors.red[900],
                  size: 20,
                )
              : null,
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
        items: uniqueItems
            .map(
              (item) => DropdownMenuItem<String>(
                value: item,
                child: Text(
                  item,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.manrope(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: Colors.black,
                  ),
                ),
              ),
            )
            .toList(),
        onChanged: isEnabled ? onChanged : null,
        validator: validator,
        // A set width drops the 16px inset dropdown_button2 otherwise puts
        // around the value, so it starts just after the icon.
        buttonStyleData: const ButtonStyleData(width: double.infinity),
        dropdownStyleData: DropdownStyleData(
          maxHeight: 200,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: Colors.white,
          ),
          offset: const Offset(0, -4),
        ),
        iconStyleData: IconStyleData(
          icon: Icon(
            HugeIcons.strokeRoundedArrowDown01,
            size: 20,
            color: isEnabled ? Colors.black54 : Colors.black26,
          ),
        ),
      ),
    );
  }
}

/// The scheme picker inside the server field: `https://` and a chevron in a
/// 72px box with a divider on its right, after the server icon.
class LoginProtocolPrefix extends StatelessWidget {
  final String selectedProtocol;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  const LoginProtocolPrefix({
    super.key,
    required this.selectedProtocol,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 12, right: 8),
          child: LoginFieldIcon(Icons.dns, enabled: enabled),
        ),
        Container(
          height: 48,
          width: 72,
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(
                color: Colors.black.withValues(alpha: 0.2),
                width: 1,
              ),
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton2<String>(
              value: selectedProtocol,
              isExpanded: true,
              items: const ['http://', 'https://']
                  .map(
                    (p) => DropdownMenuItem<String>(
                      value: p,
                      child: Text(
                        p,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.manrope(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: enabled ? Colors.black : Colors.black26,
                        ),
                      ),
                    ),
                  )
                  .toList(),
              onChanged: enabled && onChanged != null
                  ? (value) {
                      if (value != null) onChanged!(value);
                    }
                  : null,
              buttonStyleData: const ButtonStyleData(
                height: 48,
                padding: EdgeInsets.symmetric(horizontal: 4),
                overlayColor: WidgetStatePropertyAll(Colors.transparent),
              ),
              // White in both themes, like the field it opens from.
              dropdownStyleData: DropdownStyleData(
                width: 96,
                offset: const Offset(-4, -2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              menuItemStyleData: const MenuItemStyleData(
                height: 40,
                padding: EdgeInsets.symmetric(horizontal: 12),
              ),
              iconStyleData: IconStyleData(
                icon: Icon(
                  Icons.keyboard_arrow_down,
                  size: 14,
                  color: enabled ? Colors.black54 : Colors.black26,
                ),
                iconSize: 14,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

/// The server field's decoration: white, the [LoginProtocolPrefix] in front,
/// and a spinner or an error icon at the end.
InputDecoration loginUrlDecoration({
  required String hint,
  required Widget prefix,
  bool isLoading = false,
  bool hasError = false,
}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: GoogleFonts.manrope(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      color: Colors.black.withValues(alpha: .4),
    ),
    prefixIcon: prefix,
    prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
    suffixIcon: isLoading
        ? const Padding(
            padding: EdgeInsets.only(right: 20),
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.black54),
              ),
            ),
          )
        : hasError
        ? const Padding(
            padding: EdgeInsets.only(right: 8),
            child: Icon(Icons.error_outline, color: Colors.red, size: 20),
          )
        : null,
    suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.only(
      left: 0,
      right: 20,
      top: 16,
      bottom: 16,
    ),
  );
}

/// A server address field with the scheme picker, without history
/// suggestions (the server screen adds its own).
class LoginUrlTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final String? Function(String?)? validator;
  final bool hasError;
  final ValueChanged<String>? onChanged;
  final AutovalidateMode? autovalidateMode;
  final FocusNode? focusNode;
  final bool autofocus;
  final String selectedProtocol;
  final ValueChanged<String>? onProtocolChanged;
  final bool isLoading;

  const LoginUrlTextField({
    super.key,
    required this.controller,
    required this.hint,
    this.enabled = true,
    this.validator,
    this.hasError = false,
    this.onChanged,
    this.autovalidateMode,
    this.focusNode,
    this.autofocus = false,
    this.selectedProtocol = 'https://',
    this.onProtocolChanged,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      cursorColor: Colors.black,
      style: GoogleFonts.manrope(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: Colors.black,
      ),
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: enabled,
      validator: validator,
      autovalidateMode: autovalidateMode,
      onChanged: onChanged,
      decoration: loginUrlDecoration(
        hint: hint,
        isLoading: isLoading,
        hasError: hasError,
        prefix: LoginProtocolPrefix(
          selectedProtocol: selectedProtocol,
          enabled: enabled,
          onChanged: onProtocolChanged,
        ),
      ),
    );
  }
}

/// Warns that the password travels unencrypted when [protocol] is `http://`.
/// Takes no space for `https://`.
class LoginInsecureProtocolNote extends StatelessWidget {
  final String protocol;

  const LoginInsecureProtocolNote({super.key, required this.protocol});

  @override
  Widget build(BuildContext context) {
    if (protocol != 'http://') return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          const Icon(Icons.lock_open, color: Colors.white, size: 18),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'http:// is not encrypted: others on the network can read your '
              'password. Use https:// if the server supports it.',
              style: GoogleFonts.manrope(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated message line under a sign-in form, with an alert icon.
///
/// Always holds at least 40px so a message appearing doesn't push the button
/// down, and grows for a longer one instead of overflowing.
class LoginErrorDisplay extends StatelessWidget {
  final String? error;

  const LoginErrorDisplay({super.key, required this.error});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOut,
        // A new message fades in; a stale one goes at once, so an error
        // never lingers after the input that caused it has changed.
        layoutBuilder: (current, previous) =>
            current ?? const SizedBox.shrink(),
        child: error != null && error!.isNotEmpty
            ? Padding(
                key: ValueKey(error),
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Icon(
                      HugeIcons.strokeRoundedAlertCircle,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        error!,
                        style: GoogleFonts.manrope(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// A notice that sign-in is blocked, and why, such as for a database that has
/// expired — a title and a message of several lines.
class LoginBlockedNotice extends StatelessWidget {
  final String title;
  final String message;

  const LoginBlockedNotice({
    super.key,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              HugeIcons.strokeRoundedAlertCircle,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.manrope(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: GoogleFonts.manrope(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The black action button of the sign-in screens (Next, Sign In).
///
/// Translucent black while it can't be used; while [isLoading] it shows
/// [loadingWidget] if one is given, otherwise keeps its label.
class LoginButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final bool isLoading;
  final Widget? loadingWidget;
  final bool isEnabled;

  const LoginButton({
    super.key,
    required this.text,
    this.onPressed,
    this.isLoading = false,
    this.loadingWidget,
    this.isEnabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final bool isInteractive = isEnabled && !isLoading && onPressed != null;

    return SizedBox(
      height: 48,
      child: ElevatedButton(
        onPressed: isInteractive ? onPressed : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: isInteractive
              ? Colors.black
              : Colors.black.withValues(alpha: 0.3),
          foregroundColor: Colors.white,
          disabledBackgroundColor: Colors.black.withValues(alpha: 0.2),
          disabledForegroundColor: Colors.white,
          overlayColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: isLoading && loadingWidget != null
            ? loadingWidget!
            : Text(
                text,
                style: GoogleFonts.manrope(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
      ),
    );
  }
}
