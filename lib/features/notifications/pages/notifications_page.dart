import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/responsive_content.dart';
import '../data/notification_repository.dart';
import '../data/push_notification_service.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({
    super.key,
    required this.organizationId,
    required this.userId,
  });

  final String organizationId;
  final String userId;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  static const _ink = Color(0xFF111111);
  late final NotificationRepository _repository = NotificationRepository(
    organizationId: widget.organizationId,
    userId: widget.userId,
  );
  late Future<List<Map<String, dynamic>>> _notificationsFuture = _repository
      .fetchNotifications();
  late Future<bool> _pushEnabledFuture = _repository.fetchPushEnabled();
  late final RealtimeChannel _channel;
  bool _updatingPush = false;
  bool _markingAllRead = false;

  @override
  void initState() {
    super.initState();
    _channel = Supabase.instance.client
        .channel('mizan-notifications-page-${widget.userId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: widget.userId,
          ),
          callback: (_) {
            if (mounted) _reload();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    unawaited(Supabase.instance.client.removeChannel(_channel));
    super.dispose();
  }

  void _reload() {
    setState(() {
      _notificationsFuture = _repository.fetchNotifications();
      _pushEnabledFuture = _repository.fetchPushEnabled();
    });
  }

  Future<void> _setPushEnabled(bool enabled) async {
    setState(() => _updatingPush = true);
    try {
      if (enabled) {
        await PushNotificationService.instance.enable(
          organizationId: widget.organizationId,
          userId: widget.userId,
        );
      } else {
        await PushNotificationService.instance.disable(
          organizationId: widget.organizationId,
          userId: widget.userId,
        );
      }
      if (mounted) _reload();
    } catch (error) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.notifications_off_outlined),
          title: const Text('Push notifications unavailable'),
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      _reload();
    } finally {
      if (mounted) setState(() => _updatingPush = false);
    }
  }

  Future<void> _markAllRead() async {
    setState(() => _markingAllRead = true);
    try {
      await _repository.markAllRead();
      if (mounted) _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not mark notifications as read: $error')),
      );
    } finally {
      if (mounted) setState(() => _markingAllRead = false);
    }
  }

  Future<void> _openNotification(Map<String, dynamic> notification) async {
    if (notification['read_at'] == null) {
      try {
        await _repository.markRead(notification['id'].toString());
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update notification: $error')),
        );
      }
    }
    if (mounted) Navigator.pop(context, notification);
  }

  @override
  Widget build(BuildContext context) {
    final pushAvailable = defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: _ink,
        title: const Text(
          'Notifications',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton(
            onPressed: _markingAllRead ? null : _markAllRead,
            child: _markingAllRead
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Mark all read'),
          ),
        ],
      ),
      body: ResponsiveContent(
        child: Column(
          children: [
            if (pushAvailable)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(15, 13, 9, 13),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFEAEAEA)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.phone_android, color: _ink),
                      const SizedBox(width: 11),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Android push notifications',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Permission is requested only when you enable this.',
                              style: TextStyle(
                                color: Color(0xFF777777),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      FutureBuilder<bool>(
                        future: _pushEnabledFuture,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return IconButton(
                              tooltip: 'Retry loading push preference',
                              onPressed: _reload,
                              icon: const Icon(Icons.refresh),
                            );
                          }
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const SizedBox(
                              width: 38,
                              height: 38,
                              child: Padding(
                                padding: EdgeInsets.all(10),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            );
                          }
                          return Switch(
                            value: snapshot.data!,
                            onChanged: _updatingPush ? null : _setPushEnabled,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _notificationsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator(color: _ink),
                    );
                  }
                  if (snapshot.hasError) {
                    return _NotificationEmptyState(
                      icon: Icons.cloud_off_outlined,
                      title: 'Notifications could not be loaded',
                      message: snapshot.error.toString(),
                      action: OutlinedButton(
                        onPressed: _reload,
                        child: const Text('Try again'),
                      ),
                    );
                  }
                  final notifications = snapshot.data ?? const [];
                  if (notifications.isEmpty) {
                    return const _NotificationEmptyState(
                      icon: Icons.notifications_none_rounded,
                      title: 'You are all caught up',
                      message:
                          'New request, expense, and cash updates will appear here.',
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                    itemCount: notifications.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 9),
                    itemBuilder: (context, index) {
                      final notification = notifications[index];
                      return _NotificationCard(
                        notification: notification,
                        onTap: () => _openNotification(notification),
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

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({required this.notification, required this.onTap});

  final Map<String, dynamic> notification;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final category = (notification['category'] ?? '').toString();
    final createdAt = DateTime.tryParse(
      (notification['created_at'] ?? '').toString(),
    )?.toLocal();
    final dateText = createdAt == null
        ? ''
        : '${createdAt.day.toString().padLeft(2, '0')}/'
              '${createdAt.month.toString().padLeft(2, '0')}/'
              '${createdAt.year} '
              '${createdAt.hour.toString().padLeft(2, '0')}:'
              '${createdAt.minute.toString().padLeft(2, '0')}';
    final unread = notification['read_at'] == null;
    final icon = switch (category) {
      'requests' => Icons.assignment_outlined,
      'expenses' => Icons.receipt_long_outlined,
      'cash' => Icons.account_balance_wallet_outlined,
      _ => Icons.notifications_none_rounded,
    };

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: unread ? const Color(0xFFD8E8E3) : const Color(0xFFEAEAEA),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F3),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: const Color(0xFF123B35)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (notification['title'] ?? 'Mizan update').toString(),
                      style: TextStyle(
                        fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      (notification['body'] ?? '').toString(),
                      style: const TextStyle(
                        color: Color(0xFF666666),
                        height: 1.4,
                        fontSize: 12,
                      ),
                    ),
                    if (dateText.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        dateText,
                        style: const TextStyle(
                          color: Color(0xFF999999),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (unread)
                const Padding(
                  padding: EdgeInsets.only(top: 5, left: 8),
                  child: CircleAvatar(
                    radius: 4,
                    backgroundColor: Color(0xFF123B35),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationEmptyState extends StatelessWidget {
  const _NotificationEmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: const Color(0xFFAAAAAA)),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 7),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF777777), fontSize: 12),
          ),
          if (action != null) ...[const SizedBox(height: 15), action!],
        ],
      ),
    ),
  );
}
