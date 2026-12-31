import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/features/account/application/passkey_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';

/// A fake engine for the passkey exports. Each export named in [failures]
/// answers with that error code instead of its answer.
class PasskeyEngine {
  PasskeyEngine({
    List<Map<String, dynamic>>? passkeys,
    this.failures = const {},
    this.prfSupported = true,
  }) : passkeys = passkeys ?? [];

  final List<Map<String, dynamic>> passkeys;
  final Map<String, String> failures;
  final bool prfSupported;
  final List<(String, Map<String, dynamic>)> calls = [];
  String _kind = 'passkey';

  List<String> exports() => [for (final call in calls) call.$1];

  int count(String export) => exports().where((name) => name == export).length;

  Map<String, dynamic>? input(String export) {
    for (final call in calls.reversed) {
      if (call.$1 == export) return call.$2;
    }
    return null;
  }

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    final failure = failures[export];
    if (failure != null) {
      return {'success': false, 'code': failure, 'error': 'engine refused'};
    }
    // As the server does: another key needs a code from a second step.
    if (export == 'AccountPasskeyRegisterBegin' &&
        passkeys.isNotEmpty &&
        input['code'] == null) {
      return {
        'success': false,
        'code': 'second_step_required',
        'error': 'engine refused',
      };
    }
    final data = switch (export) {
      'AccountStatus' => {
        'vaultOpen': true,
        'signedIn': true,
        'email': 'alex@example.test',
        'emailVerified': true,
        'bundleOpen': true,
        'hasPassword': true,
      },
      'AccountPasskeyList' => {'passkeys': passkeys},
      'AccountPasskeyRegisterBegin' => _begin(input),
      'AccountPasskeyRegisterFinish' => _registered(input),
      'AccountPasskeyRename' => {
        'passkey': _find(input['id'] as String?)..['name'] = input['name'],
      },
      'AccountPasskeyRemove' => {'success': true, 'id': input['id']},
      'AccountPasskeyUnlockBegin' ||
      'AccountSignInPasskeyBegin' => {'options': _options()},
      'AccountPasskeyUnlockFinish' => {'bundleOpen': true},
      'AccountSignInPasskeyFinish' => {
        'status': 'signed_in',
        'bundleOpen': true,
      },
      'AccountRequestApproval' => {
        'approvalId': 'approval-1',
        'number': '4821',
        'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
      },
      _ => <String, dynamic>{},
    };
    return {'success': true, 'data': data};
  }

  Map<String, dynamic> _begin(Map<String, dynamic> input) {
    _kind = input['kind'] as String? ?? 'passkey';
    return {'options': _options()};
  }

  Map<String, dynamic> _options() => {
    'publicKey': {
      'challenge': 'Y2hhbGxlbmdl',
      'user': {'id': 'dXNlcg', 'name': 'alex', 'displayName': 'alex'},
      'rp': {'id': 'syncter.test', 'name': 'Syncter'},
      'pubKeyCredParams': [],
    },
  };

  Map<String, dynamic> _registered(Map<String, dynamic> input) {
    if (input['cancelled'] == true) return <String, dynamic>{};
    final kind = _kind;
    final key = {
      'id': 'new-${passkeys.length + 1}',
      'kind': kind,
      'name': kind == 'security_key' ? 'Security key' : 'Passkey',
      'provider': '',
      'prfCopy': prfSupported,
      'createdAt': '2026-12-12T10:00:00Z',
    };
    passkeys.add(key);
    return {'passkey': key, 'prfSupported': prfSupported};
  }

  Map<String, dynamic> _find(String? id) =>
      passkeys.firstWhere((key) => key['id'] == id);
}

/// A fake platform prompt. [onPrompt] decides each answer: a credential, or
/// null for a cancel. The abort is recorded.
class FakePasskeyPlatform implements PasskeyPlatform {
  FakePasskeyPlatform({this.browser, this.onPrompt});

  @override
  final PasskeyPlatform? browser;

  final Future<Map<String, dynamic>?> Function(PasskeyAbort abort)? onPrompt;
  int prompts = 0;
  int aborts = 0;

  Future<Map<String, dynamic>?> _answer(PasskeyAbort abort) {
    prompts++;
    abort.onAbort(() => aborts++);
    final prompt = onPrompt;
    if (prompt != null) return prompt(abort);
    return Future.value({'id': 'credential', 'type': 'public-key'});
  }

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _answer(abort);

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _answer(abort);
}

Map<String, dynamic> passkeyJson({
  required String id,
  required String name,
  String kind = 'passkey',
  String provider = '',
  bool prfCopy = true,
  String createdAt = '2026-12-12T10:00:00Z',
}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'provider': provider,
  'prfCopy': prfCopy,
  'createdAt': createdAt,
};

const passkeySizes = [Size(360, 800), Size(1280, 800)];

/// Pumps [home] with the fake engine and platform. Toasts show as in the app.
Future<ProviderContainer> pumpPasskeys(
  WidgetTester tester,
  PasskeyEngine engine,
  FakePasskeyPlatform platform,
  Widget home, {
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'web',
          call: engine.call,
        ),
      ),
      passkeyPlatformProvider.overrideWithValue(platform),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: ToneToastScope(tabBar: false, pillVisible: false, child: home),
      ),
    ),
  );
  await settle(tester);
  return container;
}

/// Lets futures and short animations finish.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
