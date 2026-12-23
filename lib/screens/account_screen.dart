import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../sync/api.dart';
import '../ui/widgets.dart';

/// Create an account or log in. Pops with true once logged in.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.createAccount = true, this.email});

  /// Opens on "Create account" (true) or "Log in" (false).
  final bool createAccount;

  /// Prefills the email, for logging in again.
  final String? email;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late bool _create = widget.createAccount;
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _check() {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@') || email.endsWith('@')) {
      return 'Enter your email address.';
    }
    if (_password.text.length < 8) {
      return _create
          ? 'Use a password of at least 8 characters.'
          : 'Enter your password.';
    }
    return null;
  }

  Future<void> _submit() async {
    final problem = _check();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final sync = context.app.sync!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_create) {
        await sync.signUp(_email.text, _password.text);
      } else {
        await sync.logIn(_email.text, _password.text);
      }
      TextInput.finishAutofillContext();
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter your email address first, then tap "Forgot password?" again.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.app.sync!.requestPasswordReset(email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('If $email has an account, a link to set a new password is on its way.')));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text(_create ? 'Create account' : 'Log in', style: context.text.titleLarge)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Gap.xl),
          children: [
            Readable(
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CoachSays(
                      _create
                          ? 'Save your progress to an account.'
                          : 'Welcome back.',
                      secondary: _create
                          ? 'Then log in on the web or another phone and carry on where you left off. What you\'ve done so far comes with you.'
                          : 'Log in and your lessons, reviews and games come back. Anything you did on this device is kept too.',
                    ),
                    const SizedBox(height: Gap.xl),
                    TextField(
                      key: const Key('account-email'),
                      controller: _email,
                      enabled: !_busy,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'Email'),
                    ),
                    const SizedBox(height: Gap.m),
                    TextField(
                      key: const Key('account-password'),
                      controller: _password,
                      enabled: !_busy,
                      obscureText: !_showPassword,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      autofillHints: [_create ? AutofillHints.newPassword : AutofillHints.password],
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText: _create ? 'At least 8 characters' : null,
                        suffixIcon: IconButton(
                          tooltip: _showPassword ? 'Hide password' : 'Show password',
                          icon: Icon(_showPassword ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                              color: p.inkSoft),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: Motion.fast,
                      child: _error == null
                          ? const SizedBox(height: Gap.l)
                          : Padding(
                              padding: const EdgeInsets.symmetric(vertical: Gap.m),
                              child: Text(_error!,
                                  key: const Key('account-error'),
                                  style: context.text.bodyMedium!.copyWith(color: p.clay)),
                            ),
                    ),
                    BigButton(
                      key: const Key('account-submit'),
                      label: _busy
                          ? (_create ? 'Creating account' : 'Logging in')
                          : (_create ? 'Create account' : 'Log in'),
                      onPressed: _busy ? null : _submit,
                    ),
                    const SizedBox(height: Gap.l),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _create = !_create;
                                _error = null;
                              }),
                      child: Text(_create ? 'I already have an account' : 'I\'m new here: create an account'),
                    ),
                    if (!_create)
                      TextButton(
                        onPressed: _busy ? null : _forgot,
                        child: const Text('Forgot password?'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
