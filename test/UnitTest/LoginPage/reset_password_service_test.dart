// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/reset_password_service.dart';

/// `POST /web/reset_password` answers 200 on every version and reports the
/// outcome inside the re-rendered `auth_signup.reset_password` page: a
/// `<p class="alert alert-success">` carrying the message, or a
/// `<p class="alert alert-danger">` carrying the error. The texts differ per
/// version (17/18 "…sent to your email", 19/20 "…sent to your email
/// address.") and per database language, the classes do not.
void main() {
  Future<Map<String, dynamic>> reset(String outcomeHtml) {
    var posted = false;

    Future<http.Response> handle(http.Request request) async {
      final path = request.url.path;
      if (path == '/web/login') {
        return http.Response(
          '<html><form><input type="hidden" name="csrf_token" value="tok"/>'
          '</form></html>',
          200,
          headers: {'set-cookie': 'session_id=anon; Path=/; HttpOnly'},
        );
      }
      if (path == '/web/reset_password' && request.method == 'GET') {
        return http.Response(_resetForm, 200);
      }
      if (path == '/web/reset_password' && request.method == 'POST') {
        posted = request.bodyFields['csrf_token'] == 'tok';
        return http.Response(posted ? outcomeHtml : _resetForm, 200);
      }
      return http.Response('not found', 404);
    }

    return http.runWithClient(
      () => ResetPasswordService.sendResetPasswordEmail(
        serverUrl: 'http://odoo.test',
        database: 'demo',
        login: 'mrp@example.com',
      ),
      () => MockClient(handle),
    );
  }

  group('reset instructions sent', () {
    for (final entry in {
      'Odoo 17 / 18': 'Password reset instructions sent to your email',
      'Odoo 19 / 20': 'Password reset instructions sent to your email address.',
      'a French database':
          'Les instructions de réinitialisation ont été envoyées à votre adresse e-mail.',
    }.entries) {
      test('is recognised on ${entry.key}', () async {
        final result = await reset(_success(entry.value));

        expect(result['success'], isTrue);
      });
    }
  });

  group('an answer that does not confirm the email', () {
    for (final entry in {
      'an unrelated page': '<html><body>Welcome</body></html>',
      'a page that merely mentions it':
          '<html><body>Password reset: check your email</body></html>',
      'the form again': _resetForm,
    }.entries) {
      test('is not reported as sent: ${entry.key}', () async {
        final result = await reset(entry.value);

        expect(result['success'], isFalse);
        expect(result['message'], contains('did not confirm'));
      });
    }
  });

  group('reset refused', () {
    for (final entry in {
      'no account (all versions)': 'No account found for this login',
      'several accounts (all versions)':
          'Multiple accounts found for this login',
      'no account on a French database':
          'Aucun compte trouvé pour cet identifiant',
    }.entries) {
      test('is reported for ${entry.key}', () async {
        final result = await reset(_failure(entry.value));

        expect(result['success'], isFalse);
      });
    }
  });
}

String _success(String message) =>
    '<html><body><div class="oe_login_form clearfix">'
    '<p class="alert alert-success" role="status">$message</p>'
    '<a href="/web/login" class="btn btn-link btn-sm float-start">Back to Login</a>'
    '</div></body></html>';

String _failure(String error) =>
    '<html><body><form class="oe_reset_password_form" role="form" method="post">'
    '<input type="hidden" name="csrf_token" value="tok"/>'
    '<input type="text" name="login" value="mrp@example.com"/>'
    '<p class="alert alert-danger" role="alert">$error</p>'
    '<button type="submit" class="btn btn-primary">Reset Password</button>'
    '</form></body></html>';

const _resetForm =
    '<html><body><form class="oe_reset_password_form" role="form" method="post">'
    '<input type="hidden" name="csrf_token" value="tok"/>'
    '<input type="text" name="login" id="login" class="form-control"/>'
    '<input type="hidden" name="redirect" value="/web/login"/>'
    '<button type="submit" class="btn btn-primary">Reset Password</button>'
    '</form></body></html>';
