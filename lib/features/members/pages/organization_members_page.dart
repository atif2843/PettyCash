import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/widgets/responsive_content.dart';
import '../data/organization_member_repository.dart';

class OrganizationMembersPage extends StatefulWidget {
  const OrganizationMembersPage({
    super.key,
    required this.organizationId,
    required this.organizationName,
  });

  final String organizationId;
  final String organizationName;

  @override
  State<OrganizationMembersPage> createState() =>
      _OrganizationMembersPageState();
}

class _OrganizationMembersPageState extends State<OrganizationMembersPage> {
  static const _ink = Color(0xFF111111);
  static const _muted = Color(0xFF888888);
  static const _roles = ['admin', 'approver', 'cashier', 'employee'];

  late final OrganizationMemberRepository _repository =
      OrganizationMemberRepository(organizationId: widget.organizationId);
  late Future<List<OrganizationMember>> _membersFuture = _repository
      .fetchMembers();
  bool _saving = false;
  String _search = '';

  void _reload() {
    final membersFuture = _repository.fetchMembers();
    setState(() {
      _membersFuture = membersFuture;
    });
  }

  Future<void> _showMemberForm({OrganizationMember? member}) async {
    final firstName = TextEditingController(text: member?.firstName ?? '');
    final lastName = TextEditingController(text: member?.lastName ?? '');
    final username = TextEditingController(text: member?.username ?? '');
    final email = TextEditingController(text: member?.email ?? '');
    final selectedRoles = <String>{...?member?.roles};
    if (selectedRoles.isEmpty && member == null) {
      selectedRoles.add('employee');
    }
    final formKey = GlobalKey<FormState>();
    var isActive = member?.isActive ?? true;

    final formAction = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(
            member == null ? 'Create organization account' : 'Edit user',
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: firstName,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'First name',
                      ),
                      validator: (value) =>
                          value == null ||
                              value.trim().isEmpty ||
                              value.trim().length > 60
                          ? 'Enter a first name of 1–60 characters'
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: lastName,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Last name'),
                      validator: (value) =>
                          value == null ||
                              value.trim().isEmpty ||
                              value.trim().length > 60
                          ? 'Enter a last name of 1–60 characters'
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: username,
                      autocorrect: false,
                      textCapitalization: TextCapitalization.none,
                      decoration: const InputDecoration(
                        labelText: 'Username',
                        helperText:
                            'Users can sign in with this or their email. Must be globally unique.',
                      ),
                      validator: (value) =>
                          value == null ||
                              !RegExp(
                                r'^[a-zA-Z0-9._-]{3,30}$',
                              ).hasMatch(value.trim())
                          ? 'Use 3–30 letters, numbers, dots, underscores, or hyphens'
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email address',
                        helperText:
                            'Email changes take effect immediately. Email remains an alternate sign-in.',
                      ),
                      validator: (value) {
                        final candidate = value?.trim() ?? '';
                        return RegExp(
                              r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                            ).hasMatch(candidate)
                            ? null
                            : 'Enter a valid email address';
                      },
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Organization roles',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    ..._roles.map(
                      (role) => CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(_capitalize(role)),
                        value: selectedRoles.contains(role),
                        onChanged: (selected) => setDialogState(() {
                          if (selected == true) {
                            selectedRoles.add(role);
                          } else {
                            selectedRoles.remove(role);
                          }
                        }),
                      ),
                    ),
                    if (member != null) ...[
                      const Divider(),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Organization access'),
                        subtitle: Text(
                          isActive ? 'Active' : 'Deactivated',
                          style: const TextStyle(color: _muted),
                        ),
                        value: isActive,
                        onChanged: (value) =>
                            setDialogState(() => isActive = value),
                      ),
                      const Text(
                        'Deactivating removes access to this organization only. The login and financial history are kept.',
                        style: TextStyle(
                          color: _muted,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () =>
                            Navigator.pop(dialogContext, 'resetPassword'),
                        icon: const Icon(Icons.key_rounded),
                        label: const Text('Generate one-time password'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'cancel'),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                if (selectedRoles.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Assign at least one organization role.'),
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext, 'save');
              },
              child: Text(member == null ? 'Create account' : 'Save changes'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || (formAction != 'save' && formAction != 'resetPassword')) {
      firstName.dispose();
      lastName.dispose();
      username.dispose();
      email.dispose();
      return;
    }

    if (formAction == 'resetPassword') {
      firstName.dispose();
      lastName.dispose();
      username.dispose();
      email.dispose();
      if (mounted && member != null) {
        await _resetMemberPassword(member);
      }
      return;
    }

    if (member?.isActive == true && !isActive) {
      final confirmDeactivation = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Deactivate organization access?'),
          content: const Text(
            'This removes the user from this organization only. Their login and financial history will remain.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Deactivate'),
            ),
          ],
        ),
      );
      if (confirmDeactivation != true || !mounted) {
        firstName.dispose();
        lastName.dispose();
        username.dispose();
        email.dispose();
        return;
      }
    }

    setState(() => _saving = true);
    try {
      OrganizationMemberCreationResult? creationResult;
      if (member == null) {
        creationResult = await _repository.createMember(
          firstName: firstName.text,
          lastName: lastName.text,
          username: username.text,
          email: email.text,
          roles: selectedRoles.toList(),
        );
      } else {
        await _repository.updateMember(
          memberId: member.userId,
          firstName: firstName.text,
          lastName: lastName.text,
          username: username.text,
          email: email.text,
          roles: selectedRoles.toList(),
          isActive: isActive,
        );
      }
      if (!mounted) return;
      _reload();
      if (creationResult?.accountCreated == true &&
          creationResult?.temporaryPassword != null) {
        await _showCreatedCredentials(
          fullName: _composeName(firstName.text, lastName.text),
          username: username.text.trim(),
          email: email.text.trim(),
          password: creationResult!.temporaryPassword!,
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              member == null
                  ? 'Existing account added. Its current password was not changed.'
                  : 'User details updated.',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.error_outline, color: Color(0xFFB42318)),
          title: const Text('Unable to save user'),
          content: Text(error.toString().replaceFirst('Exception: ', '')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      firstName.dispose();
      lastName.dispose();
      username.dispose();
      email.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resetMemberPassword(OrganizationMember member) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Generate a new one-time password?'),
        content: Text(
          'This changes ${member.fullName}’s password. They must use the new one-time password and set a new password at their next sign-in.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Generate password'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    try {
      final password = await _repository.resetPassword(memberId: member.userId);
      if (!mounted) return;
      await _showCreatedCredentials(
        fullName: member.fullName,
        username: member.username,
        email: member.email,
        password: password,
      );
    } catch (error) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.error_outline, color: Color(0xFFB42318)),
          title: const Text('Unable to generate password'),
          content: Text(error.toString().replaceFirst('Exception: ', '')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _composeName(String first, String last) =>
      [first.trim(), last.trim()].where((part) => part.isNotEmpty).join(' ');

  Future<void> _showCreatedCredentials({
    required String fullName,
    required String username,
    required String email,
    required String password,
  }) async {
    final credentials = [
      'Mizan account for ${widget.organizationName}',
      'Name: $fullName',
      'Username: $username',
      'Email: $email',
      'Temporary password: $password',
      '',
      'Sign in to Mizan with this username or email and the temporary password. You will be required to set a new password at first sign-in.',
    ].join('\n');

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.key_rounded, color: Color(0xFF123B35)),
        title: const Text('One-time credentials ready'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Share these credentials directly with the user. The temporary password is shown only once, and they must change it at their next sign-in.',
              ),
              const SizedBox(height: 14),
              SelectableText(credentials),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Done'),
          ),
          FilledButton.icon(
            onPressed: () async {
              try {
                await SharePlus.instance.share(ShareParams(text: credentials));
              } catch (error) {
                if (!dialogContext.mounted) return;
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(
                    content: Text('Could not share credentials: $error'),
                  ),
                );
              }
            },
            icon: const Icon(Icons.share_outlined),
            label: const Text('Share credentials'),
          ),
        ],
      ),
    );
  }

  String _capitalize(String value) =>
      '${value[0].toUpperCase()}${value.substring(1)}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: _ink,
        title: const Text(
          'Organization users',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh users',
            onPressed: _saving ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _saving ? null : () => _showMemberForm(),
        backgroundColor: _ink,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add user'),
      ),
      body: ResponsiveContent(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: TextField(
                onChanged: (value) => setState(() => _search = value.trim()),
                decoration: InputDecoration(
                  hintText: 'Search name or email',
                  prefixIcon: const Icon(Icons.search),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                  ),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<OrganizationMember>>(
                future: _membersFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator(color: _ink),
                    );
                  }
                  if (snapshot.hasError) {
                    return _MessageState(
                      message: snapshot.error.toString(),
                      action: OutlinedButton(
                        onPressed: _reload,
                        child: const Text('Try again'),
                      ),
                    );
                  }
                  final members = (snapshot.data ?? const []).where((member) {
                    final query = _search.toLowerCase();
                    return query.isEmpty ||
                        member.fullName.toLowerCase().contains(query) ||
                        member.username.toLowerCase().contains(query) ||
                        member.email.toLowerCase().contains(query);
                  }).toList();
                  if (members.isEmpty) {
                    return const _MessageState(
                      message: 'No organization users match your search.',
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 100),
                    itemCount: members.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final member = members[index];
                      return _MemberCard(
                        member: member,
                        onEdit: () => _showMemberForm(member: member),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.member, required this.onEdit});

  final OrganizationMember member;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: const Color(0xFFF1F1F1),
            foregroundColor: const Color(0xFF333333),
            child: Text(
              member.fullName.trim().isEmpty
                  ? 'U'
                  : member.fullName.trim()[0].toUpperCase(),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member.fullName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  member.email,
                  style: const TextStyle(
                    color: Color(0xFF777777),
                    fontSize: 12,
                  ),
                ),
                Text(
                  '@${member.username}',
                  style: const TextStyle(
                    color: Color(0xFF777777),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: -8,
                  children: [
                    ...member.roles.map(
                      (role) => Chip(
                        label: Text(role.toUpperCase()),
                        labelStyle: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: const Color(0xFFF3F3F3),
                        side: BorderSide.none,
                      ),
                    ),
                    if (!member.isActive)
                      const Chip(
                        label: Text('DEACTIVATED'),
                        labelStyle: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF8F1D18),
                        ),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: Color(0xFFFFF1F0),
                        side: BorderSide.none,
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit user',
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({required this.message, this.action});

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.people_outline, size: 44, color: Color(0xFF999999)),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    ),
  );
}
