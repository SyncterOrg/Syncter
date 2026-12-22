import '../data/engine_account.dart';
import '../data/passkey_platform_base.dart';

/// Makes a passkey or security key: the engine starts it, the platform prompt
/// answers, and the engine finishes it. Answers null when the person cancels.
Future<AccountPasskeyRegistered?> addPasskeyFlow({
  required EngineAccount engine,
  required PasskeyPlatform platform,
  required PasskeyAbort abort,
  required String kind,
  required String defaultName,
}) async {
  final options = await engine.passkeyRegisterBegin(
    kind: kind,
    name: defaultName,
  );
  final credential = await platform.register(options, abort);
  if (credential == null) {
    await engine.passkeyCancel('AccountPasskeyRegisterFinish');
    return null;
  }
  return engine.passkeyRegisterFinish(credential);
}

/// Opens the account keys with a passkey that has a key copy. Answers whether
/// the keys opened on this device. A cancel answers `false`.
Future<bool> unlockWithPasskeyFlow({
  required EngineAccount engine,
  required PasskeyPlatform platform,
  required PasskeyAbort abort,
}) async {
  final options = await engine.passkeyUnlockBegin();
  final credential = await platform.authenticate(options, abort);
  if (credential == null) {
    await engine.passkeyCancel('AccountPasskeyUnlockFinish');
    return false;
  }
  return engine.passkeyUnlockFinish(credential);
}

/// The sign-in's second step with a passkey. Answers null when the person
/// cancels, so the caller returns to the other choices.
Future<AccountSignInStep?> signInWithPasskeyFlow({
  required EngineAccount engine,
  required PasskeyPlatform platform,
  required PasskeyAbort abort,
}) async {
  final options = await engine.signInPasskeyBegin();
  final credential = await platform.authenticate(options, abort);
  if (credential == null) {
    await engine.passkeyCancel('AccountSignInPasskeyFinish');
    return null;
  }
  return engine.signInPasskeyFinish(credential);
}
