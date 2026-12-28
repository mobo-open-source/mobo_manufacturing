import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hugeicons/hugeicons.dart';

/// The icon at the start of a sign-in field.
///
/// The user, password and mail icons are drawn as mobo Event and Billing
/// draw them: they use hugeicons 1.x, which paints each glyph from its SVG
/// paths, while this app's hugeicons 0.0.11 is an older icon font whose
/// glyphs differ (the user one most). Those three are drawn here from the 1.x
/// paths, at the same 20px and grey. Any other icon — the server (`Icons.dns`)
/// and database (`Icons.storage`) ones, as in Event — is drawn as it is.
class LoginFieldIcon extends StatelessWidget {
  final IconData icon;
  final bool enabled;

  const LoginFieldIcon(this.icon, {super.key, this.enabled = true});

  static const double size = 20;

  /// The 1.x stroke-rounded paths, keyed by the 0.0.11 glyph they replace.
  static final Map<IconData, String> _paths = {
    HugeIcons.strokeRoundedUser: _user,
    HugeIcons.strokeRoundedLockPassword: _password,
    HugeIcons.strokeRoundedSquareLockPassword: _password,
    HugeIcons.strokeRoundedMail01: _mail,
  };

  @override
  Widget build(BuildContext context) {
    final color = enabled ? Colors.black54 : Colors.black26;
    final paths = _paths[icon];
    if (paths == null) return Icon(icon, size: size, color: color);

    return SvgPicture.string(
      '<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg" '
      'stroke="#000" stroke-width="1.5" stroke-linecap="round" '
      'stroke-linejoin="round">$paths</svg>',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }

  static const String _user =
      '<path d="M17 8.5C17 5.73858 14.7614 3.5 12 3.5C9.23858 3.5 7 5.73858 7 8.5C7 11.2614 9.23858 13.5 12 13.5C14.7614 13.5 17 11.2614 17 8.5Z"/>'
      '<path d="M19 20.5C19 16.634 15.866 13.5 12 13.5C8.13401 13.5 5 16.634 5 20.5"/>';

  static const String _password =
      '<path d="M4.26781 18.8447C4.49269 20.515 5.87613 21.8235 7.55966 21.9009C8.97627 21.966 10.4153 22 12 22C13.5847 22 15.0237 21.966 16.4403 21.9009C18.1239 21.8235 19.5073 20.515 19.7322 18.8447C19.879 17.7547 20 16.6376 20 15.5C20 14.3624 19.879 13.2453 19.7322 12.1553C19.5073 10.485 18.1239 9.17649 16.4403 9.09909C15.0237 9.03397 13.5847 9 12 9C10.4153 9 8.97627 9.03397 7.55966 9.09909C5.87613 9.17649 4.49269 10.485 4.26781 12.1553C4.12105 13.2453 4 14.3624 4 15.5C4 16.6376 4.12105 17.7547 4.26781 18.8447Z"/>'
      '<path d="M7.5 9V6.5C7.5 4.01472 9.51472 2 12 2C14.4853 2 16.5 4.01472 16.5 6.5V9"/>'
      '<path d="M12.125 15.5H12M12.25 15.5C12.25 15.6381 12.1381 15.75 12 15.75C11.8619 15.75 11.75 15.6381 11.75 15.5C11.75 15.3619 11.8619 15.25 12 15.25C12.1381 15.25 12.25 15.3619 12.25 15.5Z"/>'
      '<path d="M8.125 15.5H8M8.25 15.5C8.25 15.6381 8.13807 15.75 8 15.75C7.86193 15.75 7.75 15.6381 7.75 15.5C7.75 15.3619 7.86193 15.25 8 15.25C8.13807 15.25 8.25 15.3619 8.25 15.5Z"/>'
      '<path d="M16.125 15.5H16M16.25 15.5C16.25 15.6381 16.1381 15.75 16 15.75C15.8619 15.75 15.75 15.6381 15.75 15.5C15.75 15.3619 15.8619 15.25 16 15.25C16.1381 15.25 16.25 15.3619 16.25 15.5Z"/>';

  static const String _mail =
      '<path d="M2 6L8.91302 9.91697C11.4616 11.361 12.5384 11.361 15.087 9.91697L22 6"/>'
      '<path d="M2.01577 13.4756C2.08114 16.5412 2.11383 18.0739 3.24496 19.2094C4.37608 20.3448 5.95033 20.3843 9.09883 20.4634C11.0393 20.5122 12.9607 20.5122 14.9012 20.4634C18.0497 20.3843 19.6239 20.3448 20.7551 19.2094C21.8862 18.0739 21.9189 16.5412 21.9842 13.4756C22.0053 12.4899 22.0053 11.5101 21.9842 10.5244C21.9189 7.45886 21.8862 5.92609 20.7551 4.79066C19.6239 3.65523 18.0497 3.61568 14.9012 3.53657C12.9607 3.48781 11.0393 3.48781 9.09882 3.53656C5.95033 3.61566 4.37608 3.65521 3.24495 4.79065C2.11382 5.92608 2.08114 7.45885 2.01576 10.5244C1.99474 11.5101 1.99475 12.4899 2.01577 13.4756Z"/>';
}
