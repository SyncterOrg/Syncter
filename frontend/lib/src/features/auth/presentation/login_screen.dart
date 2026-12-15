import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/oauth/oauth_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../account/presentation/gate_ui.dart';
import '../application/auth_controller.dart';
import '../data/auth_repository.dart';
import '../data/sync_client_service.dart';
import 'mfa_login_screen.dart';
import 'password_reset_screen.dart';

abstract final class SocialLoginKeys {
  static const google = ValueKey('auth.social.google');
  static const apple = ValueKey('auth.social.apple');
  static const microsoft = ValueKey('auth.social.microsoft');
  static const github = ValueKey('auth.social.github');
  static const cancel = ValueKey('auth.social.cancel');
  static const forgotPassword = ValueKey('auth.forgot-password');
}

/// Sign-in, account creation, MFA hand-off and social sign-in.
///
/// Social sign-in has two halves: the server returns a provider URL, and the
/// provider eventually returns to the server callback. Native builds receive
/// the server's redirect through `syncter://oauth/callback`; web builds rely on
/// the operator's redirect allowlist and browser session, so the UI never
/// claims success until a real token arrives.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.launchSocialUrl, this.socialCallbackUris});

  /// Injectable for tests. Defaults to [launchUrl] in the external browser.
  final Future<bool> Function(Uri url)? launchSocialUrl;

  /// Injectable for tests. Defaults to the app_links deep-link stream.
  final Stream<Uri>? socialCallbackUris;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _isSignUp = false;
  bool _obscurePassword = true;
  bool _mfaOpen = false;
  bool _resetOpen = false;
  bool _navigated = false;
  String? _error;

  bool _socialStarting = false;
  String? _socialProvider;
  String? _socialMessage;
  String? _socialError;
  StreamSubscription<Uri>? _linkSubscription;

  @override
  void dispose() {
    _linkSubscription?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (_isSignUp) {
      await ref
          .read(authControllerProvider.notifier)
          .signUp(
            _emailController.text,
            _passwordController.text,
            _nameController.text,
          );
      return;
    }

    try {
      final outcome = await ref
          .read(authControllerProvider.notifier)
          .startLogin(_emailController.text, _passwordController.text);
      if (!mounted) return;
      if (outcome is AuthLoginMfaRequired) {
        await _openMfa(outcome.challenge);
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback:
              'You could not be signed in. Check your details and try again.',
        );
      });
    }
  }

  Future<void> _openMfa(MfaChallenge challenge) async {
    if (_mfaOpen) return;
    _mfaOpen = true;
    final navigator = Navigator.of(context);
    bool? verified;
    try {
      verified = await navigator.push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => MfaLoginScreen(challenge: challenge),
        ),
      );
    } finally {
      _mfaOpen = false;
    }
    if (!mounted) return;
    if (verified == true) {
      _openDashboard();
    }
  }

  void _openDashboard() {
    if (_navigated || !mounted) return;
    _navigated = true;
    returnToThreeTabShell(Navigator.of(context));
  }

  Future<void> _openPasswordReset() async {
    _resetOpen = true;
    String? email;
    try {
      email = await Navigator.of(context).push<String>(
        MaterialPageRoute<String>(
          builder: (_) =>
              PasswordResetScreen(initialEmail: _emailController.text.trim()),
        ),
      );
    } finally {
      _resetOpen = false;
    }
    if (!mounted || email == null) return;
    setState(() {
      _emailController.text = email!;
      _passwordController.clear();
      _error = null;
    });
  }

  Future<void> _startSocial(String provider) async {
    if (_socialStarting) return;
    setState(() {
      _socialStarting = true;
      _socialProvider = provider;
      _socialMessage = null;
      _socialError = null;
    });

    try {
      final service = ref.read(syncClientServiceProvider);
      final start = await service.startSocialLogin(
        provider: provider,
        redirectUri: _socialRedirectUri(),
      );
      if (start.url.isEmpty) {
        throw const AuthApiException(
          statusCode: 500,
          message: 'The server did not return a sign-in page.',
        );
      }

      final launcher = widget.launchSocialUrl ?? _launchExternal;
      final launched = await launcher(Uri.parse(start.url));
      if (!launched) {
        throw const AuthApiException(
          statusCode: 500,
          message: 'The browser could not be opened.',
        );
      }

      _listenForSocialCallbacks();
      unawaited(_checkInitialSocialLink());
      if (!mounted) return;
      setState(() {
        _socialStarting = false;
        _socialMessage = kIsWeb
            ? 'Finish signing in in your browser. You will return to Syncter '
                  'signed in; otherwise use email and password.'
            : 'Finish signing in in your browser. If the browser returns to '
                  'Syncter, sign-in completes automatically; otherwise use '
                  'email and password.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _socialStarting = false;
        _socialProvider = null;
        _socialError = authUserMessage(
          error,
          fallback: 'Social sign-in could not be started. Please try again.',
        );
      });
    }
  }

  Future<bool> _launchExternal(Uri url) {
    return launchUrl(url, mode: LaunchMode.externalApplication);
  }

  String _socialRedirectUri() {
    if (!kIsWeb) return OAuthConstants.nativeRedirectUri;
    final base = Uri.base;
    if (base.scheme.isEmpty || base.host.isEmpty) {
      return OAuthConstants.productionWebOrigin;
    }
    final path = base.path.isEmpty ? '/' : base.path;
    final port = base.hasPort ? ':${base.port}' : '';
    return '${base.scheme}://${base.host}$port$path';
  }

  void _listenForSocialCallbacks() {
    _linkSubscription?.cancel();
    final injected = widget.socialCallbackUris;
    if (injected != null) {
      _linkSubscription = injected.listen(
        _handleSocialCallback,
        onError: _handleSocialStreamError,
      );
      return;
    }
    if (kIsWeb) return;
    try {
      _linkSubscription = AppLinks().uriLinkStream.listen(
        _handleSocialCallback,
        onError: _handleSocialStreamError,
      );
    } on Object {
      // The browser flow still works; the callback simply cannot be captured
      // on this platform/build.
    }
  }

  Future<void> _checkInitialSocialLink() async {
    if (widget.socialCallbackUris != null || kIsWeb) return;
    try {
      final initial = await AppLinks().getInitialLink();
      if (initial != null) {
        await _handleSocialCallback(initial);
      }
    } on Object {
      // No initial link, or the platform does not support it.
    }
  }

  void _handleSocialStreamError(Object error, StackTrace stackTrace) {
    if (!mounted) return;
    setState(() {
      _socialError =
          'Syncter could not read the browser callback. Sign in with email and '
          'password, or try again.';
      _socialStarting = false;
      _socialProvider = null;
    });
  }

  Future<void> _handleSocialCallback(Uri uri) async {
    if (_socialProvider == null) return;
    if (!OAuthConstants.isNativeCallback(uri)) return;

    final callbackError = uri.queryParameters['error'];
    if (callbackError != null && callbackError.trim().isNotEmpty) {
      _finishSocial();
      if (!mounted) return;
      setState(() {
        _socialError =
            'The provider did not complete sign-in. Try again or use email and '
            'password.';
      });
      return;
    }

    try {
      final user = await ref
          .read(authControllerProvider.notifier)
          .completeSocialSignIn(uri);
      if (!mounted) return;
      if (user == null) return;
      _finishSocial();
      // The auth state listener navigates once the session is saved.
    } on Object catch (error) {
      _finishSocial();
      if (!mounted) return;
      setState(() {
        _socialError = authUserMessage(
          error,
          fallback: 'Social sign-in could not be completed. Please try again.',
        );
      });
    }
  }

  void _finishSocial() {
    _linkSubscription?.cancel();
    _linkSubscription = null;
    if (!mounted) return;
    setState(() {
      _socialProvider = null;
      _socialStarting = false;
    });
  }

  void _cancelSocial() {
    _finishSocial();
    setState(() {
      _socialMessage = null;
      _socialError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final mono = context.mono;

    // Navigate on a restored or completed session. MFA completion is handled by
    // the pushed screen so the wrong route is never replaced.
    ref.listen(authControllerProvider, (previous, next) {
      if (next.hasError && !_mfaOpen) {
        setState(() {
          _error = uiErrorMessage(
            next.error!,
            fallback: _isSignUp
                ? 'Your account could not be created. Please try again.'
                : 'You could not be signed in. Check your details and try again.',
          );
        });
      }
      if (next is AsyncData && next.value != null && !_mfaOpen && !_resetOpen) {
        _openDashboard();
      }
    });

    final canPop = Navigator.of(context).canPop();
    final socialBusy =
        _socialStarting || authState.isLoading || _socialProvider != null;

    return ToneGateScaffold(
      title: _isSignUp ? 'Create account' : 'Sign in',
      subtitle: 'Sync your settings and backup locations across devices.',
      onBack: canPop ? () => Navigator.of(context).maybePop() : null,
      wordmark: true,
      art: ToneIllustrationSubject.signin,
      headerArt: ToneIllustrationSubject.signin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_isSignUp) ...[
                  ToneField(
                    fieldKey: AppTestKeys.loginName,
                    controller: _nameController,
                    label: 'Name',
                    height: 48,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Please enter your name';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                ToneField(
                  fieldKey: AppTestKeys.loginEmail,
                  controller: _emailController,
                  label: 'Email',
                  height: 48,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter your email';
                    }
                    if (!value.contains('@')) {
                      return 'Please enter a valid email';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 8),
                ToneField(
                  fieldKey: AppTestKeys.loginPassword,
                  controller: _passwordController,
                  label: 'Password',
                  height: 48,
                  obscureText: _obscurePassword,
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  trailing: ToneEyeButton(
                    obscured: _obscurePassword,
                    onPressed: () {
                      setState(() => _obscurePassword = !_obscurePassword);
                    },
                  ),
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Please enter your password';
                    }
                    if (_isSignUp && value.length < 6) {
                      return 'Password must be at least 6 characters';
                    }
                    return null;
                  },
                ),
                if (!_isSignUp) ...[
                  const SizedBox(height: 2),
                  ToneLink(
                    fontWeight: FontWeight.w500,
                    key: SocialLoginKeys.forgotPassword,
                    label: 'Forgot password?',
                    alignEnd: true,
                    onTap: _openPasswordReset,
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 6),
                  Semantics(
                    liveRegion: true,
                    container: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: ToneErrorNote(_error!),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ToneLink(
                          fontWeight: FontWeight.w500,
                          label: 'Try again',
                          onTap: _submit,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ] else
                  const SizedBox(height: 10),
                QuietPrimaryButton(
                  key: AppTestKeys.loginSubmit,
                  label: _isSignUp ? 'Create account' : 'Sign in',
                  busy: authState.isLoading,
                  onPressed: _submit,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ToneLink(
            fontWeight: FontWeight.w500,
            key: AppTestKeys.loginToggleMode,
            label: _isSignUp
                ? 'Already have an account? Sign in'
                : 'New to Syncter? Create account',
            onTap: () {
              setState(() {
                _isSignUp = !_isSignUp;
                _error = null;
                _socialError = null;
                _socialMessage = null;
              });
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(child: ToneDottedDivider()),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  'or',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11.5,
                    height: 16 / 11.5,
                    fontWeight: FontWeight.w400,
                    color: mono.subtle,
                  ),
                ),
              ),
              const Expanded(child: ToneDottedDivider()),
            ],
          ),
          const SizedBox(height: 18),
          _SocialButton(
            key: SocialLoginKeys.google,
            label: 'Continue with Google',
            onPressed: socialBusy ? null : () => _startSocial('google'),
          ),
          const SizedBox(height: 8),
          _SocialButton(
            key: SocialLoginKeys.apple,
            label: 'Continue with Apple',
            onPressed: socialBusy ? null : () => _startSocial('apple'),
          ),
          const SizedBox(height: 8),
          _SocialButton(
            key: SocialLoginKeys.microsoft,
            label: 'Continue with Microsoft',
            onPressed: socialBusy ? null : () => _startSocial('microsoft'),
          ),
          const SizedBox(height: 8),
          _SocialButton(
            key: SocialLoginKeys.github,
            label: 'Continue with GitHub',
            onPressed: socialBusy ? null : () => _startSocial('github'),
          ),
          if (_socialMessage != null) ...[
            const SizedBox(height: 14),
            Semantics(liveRegion: true, child: ToneBody(_socialMessage!)),
            if (_socialProvider != null)
              ToneLink(
                fontWeight: FontWeight.w500,
                key: SocialLoginKeys.cancel,
                label: 'Cancel',
                onTap: _cancelSocial,
              ),
          ],
          if (_socialError != null) ...[
            const SizedBox(height: 14),
            ToneErrorNote(_socialError!),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

class _SocialButton extends StatelessWidget {
  const _SocialButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return ToneButton(
      label: label,
      kind: ToneButtonKind.secondary,
      compact: true,
      expand: true,
      onPressed: onPressed,
    );
  }
}
