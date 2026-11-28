import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service.dart';
import 'login_page.dart';
import 'organization_selection_page.dart';
import 'force_password_change_page.dart';
import '../dashboard/dashboard_page.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = Supabase.instance.client.auth.currentSession;

        if (session == null) {
          return const LoginPage();
        }

        if (session.user.appMetadata['must_change_password'] == true) {
          return ForcePasswordChangePage(email: session.user.email ?? '');
        }

        return _AuthenticatedSession(
          key: ValueKey(session.user.id),
          user: session.user,
        );
      },
    );
  }
}

class _AuthenticatedSession extends StatefulWidget {
  final User user;

  const _AuthenticatedSession({super.key, required this.user});

  @override
  State<_AuthenticatedSession> createState() => _AuthenticatedSessionState();
}

class _AuthenticatedSessionState extends State<_AuthenticatedSession> {
  late Future<AuthContext> _authFuture;

  @override
  void initState() {
    super.initState();
    _authFuture = AuthService().loadUserAccess(widget.user);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AuthContext>(
      future: _authFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return _AuthErrorPage(
            message: snapshot.error.toString().replaceFirst('Exception: ', ''),
          );
        }

        final authContext = snapshot.data!;

        if (authContext.organizations.length > 1) {
          return OrganizationSelectionPage(authContext: authContext);
        }

        return DashboardPage(
          authContext: authContext,
          organization: authContext.organizations.first,
        );
      },
    );
  }
}

class _AuthErrorPage extends StatelessWidget {
  final String message;

  const _AuthErrorPage({required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_outline_rounded,
                size: 55,
                color: Color(0xFF123B35),
              ),
              const SizedBox(height: 20),
              const Text(
                'Account access unavailable',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  AuthService().signOut();
                },
                child: const Text('Back to Login'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
