import 'dart:convert';

/// Serialized vault file. Only envelopes and ciphertext are stored on disk.
class VaultRecord {
  const VaultRecord({
    required this.version,
    required this.generation,
    required this.kdf,
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
    required this.salt,
    this.recoverySalt = '',
    required this.passwordEnvelope,
    required this.dataEnvelope,
    this.recoveryEnvelope,
    this.passkey,
    this.passkeyOnly = false,
    this.updatedAt,
  });

  factory VaultRecord.fromJson(Map<String, dynamic> json) {
    return VaultRecord(
      version: json['version'] as int? ?? 1,
      generation: json['generation'] as int? ?? 1,
      kdf: json['kdf'] as String? ?? 'argon2id',
      memoryKib: json['memoryKib'] as int? ?? 19456,
      iterations: json['iterations'] as int? ?? 2,
      parallelism: json['parallelism'] as int? ?? 1,
      salt: json['salt'] as String? ?? '',
      recoverySalt: json['recoverySalt'] as String? ?? '',
      passwordEnvelope: VaultEnvelope.fromJson(
        json['passwordEnvelope'] as Map<String, dynamic>? ?? const {},
      ),
      dataEnvelope: VaultEnvelope.fromJson(
        json['dataEnvelope'] as Map<String, dynamic>? ?? const {},
      ),
      recoveryEnvelope: json['recoveryEnvelope'] == null
          ? null
          : VaultEnvelope.fromJson(
              json['recoveryEnvelope'] as Map<String, dynamic>,
            ),
      passkey: json['passkey'] == null
          ? null
          : VaultPasskey.fromJson(json['passkey'] as Map<String, dynamic>),
      passkeyOnly: json['passkeyOnly'] as bool? ?? false,
      updatedAt: json['updatedAt'] == null
          ? null
          : DateTime.tryParse(json['updatedAt'] as String),
    );
  }

  final int version;
  final int generation;
  final String kdf;
  final int memoryKib;
  final int iterations;
  final int parallelism;
  final String salt;
  final String recoverySalt;
  final VaultEnvelope passwordEnvelope;
  final VaultEnvelope dataEnvelope;
  final VaultEnvelope? recoveryEnvelope;
  final VaultPasskey? passkey;
  final bool passkeyOnly;
  final DateTime? updatedAt;

  VaultRecord copyWith({
    int? generation,
    String? salt,
    String? recoverySalt,
    VaultEnvelope? passwordEnvelope,
    VaultEnvelope? dataEnvelope,
    VaultEnvelope? recoveryEnvelope,
    VaultPasskey? passkey,
    bool? passkeyOnly,
    bool clearRecovery = false,
    clearPasskey = false,
    DateTime? updatedAt,
  }) => VaultRecord(
    version: version,
    generation: generation ?? this.generation,
    kdf: kdf,
    memoryKib: memoryKib,
    iterations: iterations,
    parallelism: parallelism,
    salt: salt ?? this.salt,
    recoverySalt: clearRecovery ? '' : (recoverySalt ?? this.recoverySalt),
    passwordEnvelope: passwordEnvelope ?? this.passwordEnvelope,
    dataEnvelope: dataEnvelope ?? this.dataEnvelope,
    recoveryEnvelope: clearRecovery
        ? null
        : (recoveryEnvelope ?? this.recoveryEnvelope),
    passkey: clearPasskey ? null : (passkey ?? this.passkey),
    passkeyOnly: passkeyOnly ?? this.passkeyOnly,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'version': version,
    'generation': generation,
    'kdf': kdf,
    'memoryKib': memoryKib,
    'iterations': iterations,
    'parallelism': parallelism,
    'salt': salt,
    if (recoverySalt.isNotEmpty) 'recoverySalt': recoverySalt,
    'passwordEnvelope': passwordEnvelope.toJson(),
    'dataEnvelope': dataEnvelope.toJson(),
    if (recoveryEnvelope != null)
      'recoveryEnvelope': recoveryEnvelope!.toJson(),
    if (passkey != null) 'passkey': passkey!.toJson(),
    if (passkeyOnly) 'passkeyOnly': true,
    if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
  };

  String encode() => jsonEncode(toJson());

  static VaultRecord decode(String raw) =>
      VaultRecord.fromJson(jsonDecode(raw) as Map<String, dynamic>);
}

class VaultPasskey {
  const VaultPasskey({
    required this.credentialId,
    required this.rpId,
    required this.prfSalt,
    required this.envelope,
  });

  factory VaultPasskey.fromJson(Map<String, dynamic> json) => VaultPasskey(
    credentialId: json['credentialId'] as String? ?? '',
    rpId: json['rpId'] as String? ?? '',
    prfSalt: json['prfSalt'] as String? ?? '',
    envelope: VaultEnvelope.fromJson(
      json['envelope'] as Map<String, dynamic>? ?? const {},
    ),
  );

  final String credentialId;
  final String rpId;
  final String prfSalt;
  final VaultEnvelope envelope;

  Map<String, dynamic> toJson() => {
    'credentialId': credentialId,
    'rpId': rpId,
    'prfSalt': prfSalt,
    'envelope': envelope.toJson(),
  };
}

class VaultEnvelope {
  const VaultEnvelope({
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  factory VaultEnvelope.fromJson(Map<String, dynamic> json) => VaultEnvelope(
    nonce: json['nonce'] as String? ?? '',
    cipherText: json['cipherText'] as String? ?? '',
    mac: json['mac'] as String? ?? '',
  );

  final String nonce;
  final String cipherText;
  final String mac;

  Map<String, dynamic> toJson() => {
    'nonce': nonce,
    'cipherText': cipherText,
    'mac': mac,
  };
}

/// Decrypted vault contents. Never write this to disk in plaintext.
class VaultData {
  const VaultData({this.backupKeys = const {}, this.settings = const {}});

  factory VaultData.fromJson(Map<String, dynamic> json) => VaultData(
    backupKeys: (json['backupKeys'] as Map<String, dynamic>? ?? const {}).map(
      (key, value) => MapEntry(key, value.toString()),
    ),
    settings: (json['settings'] as Map<String, dynamic>? ?? const {}),
  );

  final Map<String, String> backupKeys;
  final Map<String, dynamic> settings;

  VaultData copyWith({
    Map<String, String>? backupKeys,
    Map<String, dynamic>? settings,
  }) => VaultData(
    backupKeys: backupKeys ?? this.backupKeys,
    settings: settings ?? this.settings,
  );

  Map<String, dynamic> toJson() => {
    'backupKeys': backupKeys,
    'settings': settings,
  };
}

class VaultKdfParams {
  const VaultKdfParams({
    this.memoryKib = 19456,
    this.iterations = 2,
    this.parallelism = 1,
  });

  /// Fast settings for tests only.
  static const test = VaultKdfParams(
    memoryKib: 64,
    iterations: 1,
    parallelism: 1,
  );

  final int memoryKib;
  final int iterations;
  final int parallelism;
}

class VaultException implements Exception {
  const VaultException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => 'VaultException($code): $message';
}
