import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

import 'vault_models.dart';

class PasskeyRegistration {
  const PasskeyRegistration({
    required this.credentialId,
    required this.rpId,
    required this.prfSalt,
    required this.secret,
  });

  final String credentialId;
  final String rpId;
  final String prfSalt;
  final List<int> secret;
}

/// Platform passkey (WebAuthn) + PRF-derived vault key.
///
/// The passkey itself stays in the platform authenticator; the PRF output is
/// used as an independent key-encryption key for the vault. Nothing sensitive
/// is sent to Syncter.
class PasskeyVaultService {
  PasskeyVaultService({PasskeyAuthenticator? authenticator})
    : _authenticator = authenticator ?? PasskeyAuthenticator();

  final PasskeyAuthenticator _authenticator;
  static final Random _secureRandom = Random.secure();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static const _configuredRpId = String.fromEnvironment('PASSKEY_RP_ID');

  String get defaultRpId {
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host.isNotEmpty &&
          host != 'localhost' &&
          host != '127.0.0.1' &&
          host != '::1') {
        return host;
      }
      return 'localhost';
    }
    // Native passkeys require the associated domain configured in the runner.
    if (_configuredRpId.isNotEmpty) return _configuredRpId;
    return 'syncter.app';
  }

  Future<PasskeyRegistration> create({required String rpId}) async {
    final challenge = _random(32);
    final userHandle = base64Url.encode(_bytes(16));
    final salt = _random(32);
    final request = RegisterRequestType(
      challenge: challenge,
      relyingParty: RelyingPartyType(id: rpId, name: 'Syncter'),
      user: UserType(
        id: userHandle,
        name: 'Syncter user',
        displayName: 'Syncter user',
      ),
      excludeCredentials: const [],
      authSelectionType: AuthenticatorSelectionType(
        requireResidentKey: true,
        residentKey: 'required',
        userVerification: 'required',
        authenticatorAttachment: 'platform',
      ),
      pubKeyCredParams: [
        PubKeyCredParamType(type: 'public-key', alg: -7),
        PubKeyCredParamType(type: 'public-key', alg: -257),
      ],
      timeout: 60000,
      attestation: 'none',
      prf: salt,
    );
    debugPrint('[Passkey] registering');
    final response = await _authenticator.register(request);
    debugPrint('[Passkey] registered');
    final prf = response.clientExtensionResults?['prf'];
    if (prf is! Map || prf['enabled'] != true) {
      throw const PasskeyUnsupported(
        'This passkey does not support PRF, which is required to encrypt '
        'the vault. Use an account password instead.',
      );
    }

    // Registration usually only reports PRF availability. An assertion with
    // the same salt returns the stable PRF secret.
    debugPrint('[Passkey] authenticating for PRF');
    final authentication = await _authenticator.authenticate(
      AuthenticateRequestType(
        relyingPartyId: rpId,
        challenge: challenge,
        mediation: MediationType.Required,
        preferImmediatelyAvailableCredentials: true,
        userVerification: 'required',
        timeout: 60000,
        allowCredentials: [
          CredentialType(
            type: 'public-key',
            id: response.rawId,
            transports: response.transports.whereType<String>().toList(),
          ),
        ],
        prf: salt,
      ),
    );
    final secret = _prfSecret(authentication.clientExtensionResults);
    debugPrint('[Passkey] PRF secret length=${secret.length}');
    final derived = await _derive(secret);
    return PasskeyRegistration(
      credentialId: response.rawId,
      rpId: rpId,
      prfSalt: salt,
      secret: derived,
    );
  }

  Future<List<int>> authenticate(VaultPasskey passkey) async {
    final response = await _authenticator.authenticate(
      AuthenticateRequestType(
        relyingPartyId: passkey.rpId,
        challenge: _random(32),
        mediation: MediationType.Required,
        preferImmediatelyAvailableCredentials: true,
        userVerification: 'required',
        timeout: 60000,
        allowCredentials: [
          CredentialType(
            type: 'public-key',
            id: passkey.credentialId,
            transports: const [],
          ),
        ],
        prf: passkey.prfSalt,
      ),
    );
    final secret = _prfSecret(response.clientExtensionResults);
    return _derive(secret);
  }

  List<int> _prfSecret(Map<String?, Object?>? extensions) {
    final prf = extensions?['prf'];
    final results = prf is Map ? prf['results'] : null;
    final first = results is Map ? results['first'] : null;
    if (first is! String || first.isEmpty) {
      throw const PasskeyUnsupported(
        'This passkey did not return a PRF secret. Use your account password '
        'or recovery code.',
      );
    }
    return base64Url.decode(base64Url.normalize(first));
  }

  Future<List<int>> _derive(List<int> secret) async {
    final key = await _hkdf.deriveKey(
      secretKey: SecretKey(secret),
      info: utf8.encode('syncter-passkey-v1'),
    );
    return key.extractBytes();
  }

  String _random(int length) =>
      base64Url.encode(_bytes(length)).replaceAll('=', '');

  List<int> _bytes(int length) =>
      List<int>.generate(length, (_) => _secureRandom.nextInt(256));
}

class PasskeyUnsupported implements Exception {
  const PasskeyUnsupported(this.message);

  final String message;

  @override
  String toString() => message;
}
