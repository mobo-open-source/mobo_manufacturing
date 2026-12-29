// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/app_install_check.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// `ir.module.module` is readable only by `base.group_system` unless
/// `base_install_request` (auto-installed with `mail` on 17-20) adds a read
/// rule, so the module check has to survive an AccessError. `mrp` depends on
/// product/stock/resource only — a database can run it without `account`.
void main() {
  late List<String> models;

  /// Answers `call_kw` per model; a missing entry is "model does not exist".
  Future<bool> check(Map<String, Object> answers) async {
    SharedPreferences.setMockInitialValues({});
    await CompanySessionManager.clearSessionCache();
    models = [];

    Future<http.Response> handle(http.Request request) async {
      final params = jsonDecode(request.body)['params'] as Map;
      final model = params['model'] as String;
      models.add(model);
      final answer = answers[model];
      return http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          if (answer == null)
            'error': {
              'code': 404,
              'message': '404: Not Found',
              'data': {'name': 'werkzeug.exceptions.NotFound'},
            }
          else if (answer is Map)
            'error': answer
          else
            'result': answer,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    return http.runWithClient(() async {
      await CompanySessionManager.loginFromBrowserSession(
        sessionId: 'sid',
        url: 'http://odoo.test',
        database: 'demo',
        sessionInfo: {
          'uid': 2,
          'name': 'MRP User',
          'username': 'mrp@example.com',
          'partner_id': 7,
          'server_version': '20.0',
          'user_context': {'lang': 'en_US', 'tz': 'UTC'},
          'user_companies': {'current_company': 1},
        },
      );
      return AppInstallCheck().isModuleInstalled('mrp');
    }, () => MockClient(handle));
  }

  const accessError = {
    'code': 0,
    'message': 'Odoo Server Error',
    'data': {
      'name': 'odoo.exceptions.AccessError',
      'message': "You are not allowed to access 'Module' (ir.module.module)",
    },
  };

  test('trusts ir.module.module when it can be read', () async {
    expect(await check({'ir.module.module': 1}), isTrue);
    expect(models, ['ir.module.module']);
  });

  test('reports a module that is not installed', () async {
    expect(await check({'ir.module.module': 0}), isFalse);
  });

  test('falls back on mrp.production, not account.move', () async {
    final installed = await check({
      'ir.module.module': accessError,
      'mrp.production': 3,
      // Present only to prove it is not what decides the answer.
      'account.move': accessError,
    });

    expect(installed, isTrue);
    expect(models, ['ir.module.module', 'mrp.production']);
  });

  test(
    'is false when neither the registry nor the model is available',
    () async {
      expect(await check({'ir.module.module': accessError}), isFalse);
      expect(models, ['ir.module.module', 'mrp.production']);
    },
  );
}
