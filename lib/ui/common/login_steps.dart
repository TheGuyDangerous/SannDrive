import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/controllers/auth_controller.dart';
import '../../shared/core/clock.dart';
import '../../shared/services/telegram/tg_client.dart';
import 'app_credentials_dialog.dart';

/// What Telegram did with the login code, in words.
String describeCodeDelivery(AuthCodeInfo info) {
  final phone = info.phoneNumber.isEmpty ? 'your phone' : info.phoneNumber;
  final t = info.type;
  final starts = t.hint.isEmpty ? '' : ' It starts with “${t.hint}”.';
  return switch (t.kind) {
    AuthCodeKind.telegramMessage =>
      'We sent the code to Telegram on your other devices. Look for a '
          'message from “Telegram”.',
    AuthCodeKind.sms ||
    AuthCodeKind.firebase =>
      'We sent the code by SMS to $phone.',
    AuthCodeKind.smsWord =>
      'We sent an SMS to $phone. Enter the word from it.$starts',
    AuthCodeKind.smsPhrase =>
      'We sent an SMS to $phone. Enter the phrase from it.$starts',
    AuthCodeKind.call => 'Telegram is calling $phone to tell you the code.',
    AuthCodeKind.flashCall =>
      'Telegram will call $phone. The code is the number calling you.',
    AuthCodeKind.missedCall =>
      'Telegram will call $phone from a number starting with ${t.hint}. '
          'Enter the last ${t.length} digits of that number.',
    AuthCodeKind.fragment =>
      'Open ${t.hint.isEmpty ? 'fragment.com' : t.hint} to get the code for '
          'this anonymous number.',
    AuthCodeKind.unknown => 'Enter the code Telegram sent to $phone.',
  };
}

/// The label of the "send a new code" action for the next delivery method.
String resendCodeLabel(AuthCodeType next) => switch (next.kind) {
      AuthCodeKind.sms || AuthCodeKind.firebase => 'Send the code by SMS',
      AuthCodeKind.smsWord || AuthCodeKind.smsPhrase => 'Send an SMS instead',
      AuthCodeKind.call => 'Call me with the code',
      AuthCodeKind.flashCall ||
      AuthCodeKind.missedCall =>
        'Get the code with a phone call',
      AuthCodeKind.fragment => 'Get the code on Fragment',
      AuthCodeKind.telegramMessage => 'Send the code in Telegram',
      AuthCodeKind.unknown => 'Send a new code',
    };

String describeUnsupported(AuthUnsupportedReason reason) => switch (reason) {
      AuthUnsupportedReason.registration =>
        'This number doesn\'t have a Telegram account yet. Sign up in the '
            'official Telegram app first, then come back.',
      AuthUnsupportedReason.premiumPurchase =>
        'Telegram requires Telegram Premium before this number can sign in '
            'to new apps. Get it in the official app, then try again.',
      AuthUnsupportedReason.otherDevice =>
        'Telegram wants you to confirm this login on another device. Enter '
            'your number again to get a code instead.',
    };

enum _Step { starting, phone, code, password, email, emailCode, failed }

_Step _stepOf(AuthViewState s) {
  if (s.editingPhone) return _Step.phone;
  return switch (s.stage) {
    AuthWaitPhone() || AuthUnsupported() => _Step.phone,
    AuthWaitCode() => _Step.code,
    AuthWaitPassword() => _Step.password,
    AuthWaitEmail() => _Step.email,
    AuthWaitEmailCode() => _Step.emailCode,
    AuthFailed() => _Step.failed,
    AuthStarting() || AuthReady() || AuthLoggingOut() => _Step.starting,
  };
}

/// Telegram's login, one step at a time: phone number, login code, two-step
/// password and, when Telegram asks for it, the login email. Styled by the
/// surrounding theme so the phone and desktop shells can share it.
class LoginSteps extends ConsumerStatefulWidget {
  const LoginSteps({super.key, this.tonalButton = false});

  /// Phone layout uses a tonal primary button, desktop a filled one.
  final bool tonalButton;

  @override
  ConsumerState<LoginSteps> createState() => _LoginStepsState();
}

class _LoginStepsState extends ConsumerState<LoginSteps> {
  final _field = TextEditingController();
  bool _obscure = true;
  Timer? _ticker;
  // Whether the last build showed the resend countdown, so the tick that
  // crosses the deadline still rebuilds into the resend button.
  bool _counting = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final at = ref.read(authControllerProvider).resendAvailableAt;
      if (_counting || (at != null && at.isAfter(ref.read(clockProvider)()))) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _field.dispose();
    super.dispose();
  }

  AuthController get _auth => ref.read(authControllerProvider.notifier);

  void _submit(_Step step) {
    final value = _field.text;
    switch (step) {
      case _Step.phone:
        _auth.submitPhone(value);
      case _Step.code:
        _auth.submitCode(value);
      case _Step.password:
        _auth.submitPassword(value);
      case _Step.email:
        _auth.submitEmail(value);
      case _Step.emailCode:
        _auth.submitEmailCode(value);
      case _Step.starting:
      case _Step.failed:
        break;
    }
  }

  void _onCodeChanged(String value, AuthCodeType type) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    final busy = ref.read(authControllerProvider).busy;
    if (type.numeric &&
        type.length > 0 &&
        digits.length == type.length &&
        !busy) {
      _auth.submitCode(digits);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (prev, next) {
      if (prev == null) return;
      if (_stepOf(prev) != _stepOf(next) ||
          prev.stage.runtimeType != next.stage.runtimeType) {
        _field.clear();
        _obscure = true;
      }
    });
    final auth = ref.watch(authControllerProvider);
    final step = _stepOf(auth);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    if (step == _Step.starting) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final stage = auth.stage;
    _counting = false;
    final String title;
    final String subtitle;
    String hint = '';
    String action = 'Continue';
    TextInputType keyboard = TextInputType.text;
    List<TextInputFormatter> formatters = const [];
    bool secret = false;
    ValueChanged<String>? onChanged;
    final extras = <Widget>[];

    switch (step) {
      case _Step.phone:
        title = 'Sign in with Telegram';
        subtitle = stage is AuthUnsupported
            ? describeUnsupported(stage.reason)
            : 'Enter the phone number of your Telegram account. Your files '
                'stay in your own Telegram cloud (Saved Messages).';
        hint = '+91 98765 43210';
        action = 'Send code';
        keyboard = TextInputType.phone;
        formatters = [
          FilteringTextInputFormatter.allow(RegExp(r'[\d+\s()\-.]'))
        ];
        if (auth.editingPhone && stage is AuthWaitCode) {
          extras.add(TextButton(
            key: const ValueKey('back-to-code'),
            onPressed: auth.busy ? null : _auth.cancelEditPhone,
            child: const Text('Back to the code'),
          ));
        }
      case _Step.code:
        final info = (stage as AuthWaitCode).info;
        title = 'Enter the code';
        subtitle = describeCodeDelivery(info);
        hint = info.type.length > 0
            ? List.filled(info.type.length, '•').join(' ')
            : 'Login code';
        action = 'Verify';
        if (info.type.numeric) {
          keyboard = TextInputType.number;
          formatters = [FilteringTextInputFormatter.digitsOnly];
          onChanged = (v) => _onCodeChanged(v, info.type);
        }
        final next = info.nextType;
        final at = auth.resendAvailableAt;
        if (next != null && at != null) {
          final left = at.difference(ref.read(clockProvider)());
          _counting = left > Duration.zero;
          extras.add(_counting
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '${resendCodeLabel(next)} in '
                    '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                )
              : TextButton(
                  key: const ValueKey('resend-code'),
                  onPressed: auth.busy ? null : _auth.resendCode,
                  child: Text(resendCodeLabel(next)),
                ));
        }
        extras.add(TextButton(
          key: const ValueKey('change-number'),
          onPressed: auth.busy ? null : _auth.editPhone,
          child: Text(auth.phone.isEmpty
              ? 'Use a different number'
              : 'Not ${auth.phone}? Change number'),
        ));
      case _Step.password:
        final p = stage as AuthWaitPassword;
        title = 'Two-step verification';
        subtitle = p.hint.isEmpty
            ? 'Your account is protected with a cloud password.'
            : 'Your account is protected with a cloud password.\nHint: ${p.hint}';
        hint = 'Password';
        action = 'Unlock';
        secret = true;
        keyboard = TextInputType.visiblePassword;
        extras.add(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'Forgot it? Reset it in the official Telegram app under Settings → '
            'Privacy and Security → Two-Step Verification.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ));
      case _Step.email:
        title = 'Add a login email';
        subtitle = 'Telegram needs an email address for this account to send '
            'login codes to.';
        hint = 'you@example.com';
        action = 'Send code';
        keyboard = TextInputType.emailAddress;
      case _Step.emailCode:
        final e = stage as AuthWaitEmailCode;
        title = 'Check your email';
        subtitle = e.emailPattern.isEmpty
            ? 'We sent a login code to your email.'
            : 'We sent a login code to ${e.emailPattern}.';
        hint =
            e.length > 0 ? List.filled(e.length, '•').join(' ') : 'Email code';
        action = 'Verify';
        keyboard = TextInputType.number;
      case _Step.failed:
        return _FailedView(
          message: (stage as AuthFailed).message,
          busy: auth.busy,
          onRetry: _auth.retry,
          tonal: widget.tonalButton,
        );
      case _Step.starting:
        return const SizedBox.shrink();
    }

    final button = auth.busy
        ? const SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(strokeWidth: 2))
        : Text(action);
    final onPressed = auth.busy ? null : () => _submit(step);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title,
            textAlign: TextAlign.center,
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13.5, height: 1.5, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 24),
        TextField(
          key: const ValueKey('login-field'),
          controller: _field,
          autofocus: true,
          obscureText: secret && _obscure,
          keyboardType: keyboard,
          inputFormatters: formatters,
          textAlign: TextAlign.center,
          autofillHints: switch (step) {
            _Step.phone => const [AutofillHints.telephoneNumber],
            _Step.code => const [AutofillHints.oneTimeCode],
            _Step.password => const [AutofillHints.password],
            _Step.email => const [AutofillHints.email],
            _ => null,
          },
          onChanged: onChanged,
          onSubmitted: (_) => _submit(step),
          decoration: InputDecoration(
            hintText: hint,
            suffixIcon: secret
                ? IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(_obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined),
                  )
                : null,
          ),
        ),
        if (auth.error != null) ...[
          const SizedBox(height: 12),
          Text(auth.error!,
              key: const ValueKey('login-error'),
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.error, fontSize: 13)),
        ],
        const SizedBox(height: 20),
        widget.tonalButton
            ? FilledButton.tonal(
                onPressed: onPressed,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52)),
                child: button,
              )
            : FilledButton(
                onPressed: onPressed,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                child: button,
              ),
        ...extras,
        if (step == _Step.phone)
          TextButton(
            key: const ValueKey('advanced-credentials'),
            onPressed: auth.busy
                ? null
                : () => showAppCredentialsDialog(context, signedIn: false),
            style: TextButton.styleFrom(
                foregroundColor: scheme.onSurfaceVariant,
                textStyle: text.labelMedium),
            child: const Text('Advanced: app credentials'),
          ),
      ],
    );
  }
}

class _FailedView extends StatelessWidget {
  const _FailedView({
    required this.message,
    required this.busy,
    required this.onRetry,
    required this.tonal,
  });

  final String message;
  final bool busy;
  final VoidCallback onRetry;
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Telegram couldn\'t start',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(message,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13.5, height: 1.5, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 20),
        tonal
            ? FilledButton.tonal(
                onPressed: busy ? null : onRetry,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52)),
                child: const Text('Try again'))
            : FilledButton(
                onPressed: busy ? null : onRetry,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                child: const Text('Try again')),
      ],
    );
  }
}
