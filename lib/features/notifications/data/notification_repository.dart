import 'package:supabase_flutter/supabase_flutter.dart';

class NotificationRepository {
  NotificationRepository({required this.organizationId, required this.userId})
    : _client = Supabase.instance.client;

  final String organizationId;
  final String userId;
  final SupabaseClient _client;

  Future<List<Map<String, dynamic>>> fetchNotifications() async {
    final rows = await _client
        .from('notifications')
        .select(
          'id, category, title, body, entity_type, entity_id, created_at, read_at',
        )
        .eq('organization_id', organizationId)
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(50);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<int> fetchUnreadCount() async {
    final response = await _client
        .from('notifications')
        .count(CountOption.exact)
        .eq('organization_id', organizationId)
        .eq('user_id', userId)
        .isFilter('read_at', null);
    return response;
  }

  Future<void> markRead(String notificationId) async {
    await _client.rpc(
      'mark_notification_read',
      params: {'p_notification_id': notificationId},
    );
  }

  Future<void> markAllRead() async {
    await _client.rpc(
      'mark_all_notifications_read',
      params: {'p_organization_id': organizationId},
    );
  }

  Future<bool> fetchPushEnabled() async {
    final row = await _client
        .from('notification_preferences')
        .select('push_enabled')
        .eq('organization_id', organizationId)
        .eq('user_id', userId)
        .maybeSingle();
    return row?['push_enabled'] == true;
  }

  Future<void> setPushEnabled(bool enabled) async {
    await _client.from('notification_preferences').upsert({
      'organization_id': organizationId,
      'user_id': userId,
      'push_enabled': enabled,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'organization_id,user_id');
  }
}
