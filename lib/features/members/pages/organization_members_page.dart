import 'package:flutter/material.dart';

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
    final fullName = TextEditingController(text: member?.fullName ?? '');
    final email = TextEditingController(text: member?.email ?? '');
    final selectedRoles = <String>{...?member?.roles};
    if (selectedRoles.isEmpty && member == null) {
      selectedRoles.add('employee');
    }
    final formKey = GlobalKey<FormState>();
    var isActive = member?.isActive ?? true;

    final shouldSave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(member == null ? 'Add organization user' : 'Edit user'),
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
                      controller: fullName,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Full name'),
                      validator: (value) =>
                          value == null ||
                              value.trim().isEmpty ||
                              value.trim().length > 120
                          ? 'Enter a name of 1–120 characters'
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email address',
                        helperText: 'Email changes take effect immediately.',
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
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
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
                Navigator.pop(dialogContext, true);
              },
              child: Text(member == null ? 'Send invite' : 'Save changes'),
            ),
          ],
        ),
      ),
    );

    if (shouldSave != true || !mounted) {
      fullName.dispose();
      email.dispose();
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
        fullName.dispose();
        email.dispose();
        return;
      }
    }

    setState(() => _saving = true);
    try {
      var invitationSent = false;
      if (member == null) {
        invitationSent = await _repository.inviteMember(
          fullName: fullName.text,
          email: email.text,
          roles: selectedRoles.toList(),
        );
      } else {
        await _repository.updateMember(
          memberId: member.userId,
          fullName: fullName.text,
          email: email.text,
          roles: selectedRoles.toList(),
          isActive: isActive,
        );
      }
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            member == null
                ? invitationSent
                      ? 'Invitation sent to ${widget.organizationName}.'
                      : 'Existing account added to ${widget.organizationName}.'
                : 'User details updated.',
          ),
        ),
      );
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
      fullName.dispose();
      email.dispose();
      if (mounted) setState(() => _saving = false);
    }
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
      body: Column(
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
