import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ForcePasswordChangePage extends StatefulWidget {
  const ForcePasswordChangePage({super.key, required this.email});

  final String email;

  @override
  State<ForcePasswordChangePage> createState() =>
      _ForcePasswordChangePageState();
}

class _ForcePasswordChangePageState extends State<ForcePasswordChangePage> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isSaving = false;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _changePassword() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      final client = Supabase.instance.client;
      final response = await client.functions.invoke(
        'complete-initial-password',
        body: {'password': _passwordController.text},
      );
      if (response.status < 200 || response.status >= 300) {
        final data = response.data;
        throw StateError(
          data is Map
              ? data['error']?.toString() ?? 'Password change failed.'
              : 'Password change failed.',
        );
      }

      // The admin password update revokes existing sessions, so the old
      // refresh token can no longer be used; sign in with the new password.
      final email = widget.email.isNotEmpty
          ? widget.email
          : client.auth.currentUser?.email ?? '';
      if (email.isEmpty) {
        await client.auth.signOut();
        throw StateError('Password updated. Please sign in again.');
      }
      final refreshedSession = await client.auth.signInWithPassword(
        email: email,
        password: _passwordController.text,
      );
      if (refreshedSession.session?.user.appMetadata['must_change_password'] ==
          true) {
        throw StateError(
          'Password updated, but the account is still marked for a password change. Please sign in again or contact your administrator.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String? _validatePassword(String? value) {
    final password = value ?? '';
    if (password.length < 12 ||
        !RegExp(r'[A-Z]').hasMatch(password) ||
        !RegExp(r'[a-z]').hasMatch(password) ||
        !RegExp(r'[0-9]').hasMatch(password) ||
        !RegExp(r'[^A-Za-z0-9]').hasMatch(password)) {
      return 'Use 12+ characters with uppercase, lowercase, a number, and a symbol.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF123B35);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F8),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.lock_reset_rounded,
                      size: 52,
                      color: primary,
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Set your new password',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF172B26),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'For security, replace the temporary password before using Mizan${widget.email.isEmpty ? '.' : ' (${widget.email}).'}',
                      style: const TextStyle(
                        color: Color(0xFF78847F),
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 28),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      autofillHints: const [AutofillHints.newPassword],
                      decoration: InputDecoration(
                        labelText: 'New password',
                        suffixIcon: IconButton(
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      validator: _validatePassword,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _confirmPasswordController,
                      obscureText: _obscurePassword,
                      autofillHints: const [AutofillHints.newPassword],
                      decoration: const InputDecoration(
                        labelText: 'Confirm new password',
                      ),
                      validator: (value) => value != _passwordController.text
                          ? 'Passwords do not match.'
                          : null,
                      onFieldSubmitted: (_) => _changePassword(),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _isSaving ? null : _changePassword,
                        style: FilledButton.styleFrom(
                          backgroundColor: primary,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Save new password'),
                      ),
                    ),
                    const SizedBox(height: 15),
                    Center(
                      child: TextButton(
                        onPressed: _isSaving
                            ? null
                            : () => Supabase.instance.client.auth.signOut(),
                        child: const Text('Sign out'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
