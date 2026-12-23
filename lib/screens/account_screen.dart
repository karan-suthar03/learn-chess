import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../sync/api.dart';
import '../ui/widgets.dart';

/// Create an account or log in. Pops with true once logged in.
///
/// With [onDone] it is the app's first screen instead: there is no way back,
/// and [onDone] runs once logged in.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.createAccount = true, this.email, this.onDone});

  /// Opens on "Create account" (true) or "Log in" (false).
  final bool createAccount;

  /// Prefills the email, for logging in again.
  final String? email;

  final VoidCallback? onDone;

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

  /// The last try couldn't reach the server, so the button offers a retry.
  bool _offline = false;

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
      setState(() {
        _error = problem;
        _offline = false;
      });
      return;
    }
    final sync = context.app.sync!;
    setState(() {
      _busy = true;
      _error = null;
      _offline = false;
    });
    try {
      if (_create) {
        await sync.signUp(_email.text, _password.text);
      } else {
        await sync.logIn(_email.text, _password.text);
      }
      TextInput.finishAutofillContext();
      if (!mounted) return;
      if (widget.onDone != null) {
        widget.onDone!();
      } else {
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _offline = e.kind == ApiError.offline;
        });
      }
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

  bool get _gate => widget.onDone != null;

  /// The welcome at the top of the first screen.
  Widget _intro() {
    final p = context.palette;
    final progress = context.app.progress;
    final hasProgress = progress.onboarded || progress.lessons.isNotEmpty;
    return Column(
      children: [
        SizedBox(
          width: 160,
          child: ChessBoard(
            position: Position.fromFen('8/8/8/3k4/8/2N5/8/4K3 w - - 0 1'),
            window: BoardWindow.parse('a1-f6'),
            interactive: false,
            showCoordinates: false,
            arrows: [BoardArrow(parseSquare('c3'), parseSquare('e4'), kind: MarkKind.good)],
          ),
        ),
        const SizedBox(height: Gap.xl),
        Text(_create ? 'Learn chess, calmly' : 'Welcome back',
            key: const Key('account-gate'),
            style: context.text.displayMedium,
            textAlign: TextAlign.center),
        const SizedBox(height: Gap.m),
        Text(
          _create
              ? (hasProgress
                  ? 'Create a free account to keep going. What you\'ve done on this device comes with you.'
                  : 'Create a free account to start. Your lessons and games are saved to it, so you can carry on from the web or another phone.')
              : 'Log in and carry on where you left off.',
          style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: _gate
          ? null
          : AppBar(title: Text(_create ? 'Create account' : 'Log in', style: context.text.titleLarge)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Gap.xl),
          children: [
            Readable(
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_gate)
                      _intro()
                    else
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
                          : _offline
                              ? 'Try again'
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
                                _offline = false;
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
