import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum CashlySyncCategory {
  dashboard,
  cashAccounts,
  cashOverview,
  disbursementQueue,
  wallet,
  reconciliation,
  requests,
  requestDetails,
  expenses,
  expenseDetails,
}

enum CashlySyncConnectionStatus { live, reconnecting, offline }

class CashlySyncService {
  CashlySyncService._();

  static final CashlySyncService instance = CashlySyncService._();

  static const Set<String> allTables = {
    'petty_cash_requests',
    'request_approvals',
    'cash_accounts',
    'cash_transactions',
    'cash_allocations',
    'cash_disbursements',
    'cash_returns',
    'expense_reports',
    'expense_lines',
    'attachments',
  };

  static const Set<String> dashboardTables = {
    'petty_cash_requests',
    'cash_accounts',
    'cash_transactions',
    'cash_allocations',
    'cash_disbursements',
    'cash_returns',
    'expense_reports',
    'expense_lines',
  };

  static const Set<String> cashAccountTables = {
    'cash_accounts',
    'cash_transactions',
  };

  static const Set<String> cashOverviewTables = {
    'cash_accounts',
    'cash_transactions',
    'cash_allocations',
    'cash_disbursements',
    'expense_reports',
  };

  static const Set<String> disbursementQueueTables = {
    'petty_cash_requests',
    'cash_allocations',
    'cash_disbursements',
  };

  static const Set<String> walletTables = {
    'petty_cash_requests',
    'cash_accounts',
    'cash_transactions',
    'cash_allocations',
    'cash_disbursements',
    'cash_returns',
    'expense_reports',
    'expense_lines',
  };

  static const Set<String> reconciliationTables = {
    'petty_cash_requests',
    'cash_allocations',
    'cash_disbursements',
    'cash_returns',
    'expense_reports',
  };

  static const Set<String> requestTables = {
    'petty_cash_requests',
    'request_approvals',
  };

  static const Set<String> requestDetailsTables = {
    ...requestTables,
    'attachments',
  };

  static const Set<String> expenseTables = {
    'petty_cash_requests',
    'expense_reports',
    'expense_lines',
    'cash_allocations',
    'cash_disbursements',
    'cash_returns',
  };

  static const Set<String> expenseDetailsTables = {
    'expense_reports',
    'expense_lines',
    'attachments',
  };

  static const Map<CashlySyncCategory, Set<String>> _tablesByCategory = {
    CashlySyncCategory.dashboard: dashboardTables,
    CashlySyncCategory.cashAccounts: cashAccountTables,
    CashlySyncCategory.cashOverview: cashOverviewTables,
    CashlySyncCategory.disbursementQueue: disbursementQueueTables,
    CashlySyncCategory.wallet: walletTables,
    CashlySyncCategory.reconciliation: reconciliationTables,
    CashlySyncCategory.requests: requestTables,
    CashlySyncCategory.requestDetails: requestDetailsTables,
    CashlySyncCategory.expenses: expenseTables,
    CashlySyncCategory.expenseDetails: expenseDetailsTables,
  };

  static const _debounceDuration = Duration(milliseconds: 400);
  static const _fallbackInterval = Duration(seconds: 25);

  final Map<int, _SyncListener> _listeners = {};
  final ValueNotifier<CashlySyncConnectionStatus> _connectionStatus =
      ValueNotifier(CashlySyncConnectionStatus.offline);

  RealtimeChannel? _channel;
  Timer? _debounce;
  Timer? _reconnectTimer;
  Timer? _fallbackTimer;
  String? _organizationId;
  String? _userId;
  int _generation = 0;
  int _reconnectAttempt = 0;
  int _listenerId = 0;
  int? _connectingGeneration;
  bool _connected = false;
  bool _hasConnected = false;
  bool _appActive = true;
  bool _pendingAll = false;
  final Set<String> _pendingTables = {};
  final Set<String> _pendingReasons = {};

  ValueListenable<CashlySyncConnectionStatus> get connectionStatus =>
      _connectionStatus;

  static Set<CashlySyncCategory> categoriesForTables(
    Iterable<String> tables,
  ) {
    final changedTables = tables.toSet();
    return {
      for (final entry in _tablesByCategory.entries)
        if (entry.value.intersection(changedTables).isNotEmpty) entry.key,
    };
  }

  Future<void> start({
    required String organizationId,
    required String userId,
  }) async {
    if (_organizationId == organizationId &&
        _userId == userId &&
        _channel != null) {
      return;
    }

    final generation = ++_generation;
    _organizationId = organizationId;
    _userId = userId;
    _connected = false;
    _hasConnected = false;
    _reconnectAttempt = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _setConnectionStatus(CashlySyncConnectionStatus.reconnecting);
    _log(
      'Starting organization-scoped sync '
      '(organization=$organizationId, user=$userId).',
    );

    await _removeCurrentChannel();
    if (generation != _generation) return;
    await _connect(generation);
  }

  CashlySyncSubscription listen({
    required String organizationId,
    required CashlySyncCategory category,
    required Future<void> Function() onRefresh,
  }) {
    final id = ++_listenerId;
    _listeners[id] = _SyncListener(
      organizationId: organizationId,
      category: category,
      onRefresh: onRefresh,
    );
    _log('Added ${category.name} listener (organization=$organizationId).');
    _updateFallbackTimer();
    return CashlySyncSubscription(() {
      _listeners.remove(id);
      _log('Removed ${category.name} listener (organization=$organizationId).');
      _updateFallbackTimer();
    });
  }

  void setAppActive(bool active) {
    if (_appActive == active) return;
    _appActive = active;
    _log('Application ${active ? 'resumed' : 'paused'}.');
    _updateFallbackTimer();
  }

  Future<void> resume({
    required String organizationId,
    required String userId,
  }) async {
    setAppActive(true);
    if (_organizationId != organizationId || _userId != userId) {
      await start(organizationId: organizationId, userId: userId);
      return;
    }

    if (_connected && _channel != null) {
      _scheduleRefresh(all: true, reason: 'resume');
      return;
    }

    final generation = ++_generation;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _setConnectionStatus(CashlySyncConnectionStatus.reconnecting);
    await _removeCurrentChannel();
    if (generation != _generation) return;
    await _connect(generation);
  }

  Future<void> stop() async {
    _generation++;
    _connected = false;
    _hasConnected = false;
    _organizationId = null;
    _userId = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _debounce?.cancel();
    _debounce = null;
    _pendingAll = false;
    _pendingTables.clear();
    _pendingReasons.clear();
    _listeners.clear();
    _updateFallbackTimer();
    _setConnectionStatus(CashlySyncConnectionStatus.offline);
    _log('Stopping sync service.');
    await _removeCurrentChannel();
  }

  Future<void> _connect(int generation) async {
    final organizationId = _organizationId;
    if (organizationId == null || generation != _generation) return;
    if (_connectingGeneration == generation || _channel != null) return;

    _connectingGeneration = generation;
    _setConnectionStatus(CashlySyncConnectionStatus.reconnecting);
    _log('Connecting Realtime channel (generation=$generation).');

    RealtimeChannel? channel;
    try {
      channel = Supabase.instance.client.channel(
        'cashly-org-$organizationId',
      );

      for (final table in allTables) {
        channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'organization_id',
            value: organizationId,
          ),
          callback: (payload) {
            if (generation != _generation || !identical(_channel, channel)) {
              return;
            }
            _log(
              'Realtime event received '
              '(event=${payload.eventType}, table=${payload.table}).',
            );
            _scheduleRefresh(table: payload.table, reason: 'realtime');
          },
        );
      }

      _channel = channel;
      channel.subscribe((status, error) {
        if (generation != _generation || !identical(_channel, channel)) return;
        _log(
          'Realtime status: $status'
          '${error == null ? '' : ', error=$error'}.',
        );

        if (status == RealtimeSubscribeStatus.subscribed) {
          final reconnected = _hasConnected;
          _connected = true;
          _reconnectAttempt = 0;
          _reconnectTimer?.cancel();
          _reconnectTimer = null;
          _hasConnected = true;
          _setConnectionStatus(CashlySyncConnectionStatus.live);
          if (reconnected) {
            _scheduleRefresh(all: true, reason: 'reconnected');
          }
          return;
        }

        if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut ||
            status == RealtimeSubscribeStatus.closed) {
          _connected = false;
          if (identical(_channel, channel)) _channel = null;
          _scheduleReconnect(channel, generation, error);
        }
      });
    } catch (error, stackTrace) {
      if (generation == _generation) {
        _connected = false;
        if (identical(_channel, channel)) _channel = null;
        _log('Realtime connection error: $error\n$stackTrace');
        _scheduleReconnect(channel, generation, error);
      }
    } finally {
      if (_connectingGeneration == generation) _connectingGeneration = null;
    }
  }

  void _scheduleReconnect(
    RealtimeChannel? failedChannel,
    int generation,
    Object? error,
  ) {
    if (generation != _generation || _reconnectTimer != null) return;

    _setConnectionStatus(
      _reconnectAttempt >= 3
          ? CashlySyncConnectionStatus.offline
          : CashlySyncConnectionStatus.reconnecting,
    );
    final delaySeconds = (2 << _reconnectAttempt).clamp(2, 30).toInt();
    _reconnectAttempt++;
    _log(
      'Scheduling Realtime reconnect in ${delaySeconds}s'
      '${error == null ? '' : ' after error: $error'}.',
    );

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () async {
      _reconnectTimer = null;
      if (generation != _generation) return;
      if (failedChannel != null) {
        try {
          await Supabase.instance.client.removeChannel(failedChannel);
        } catch (removeError, stackTrace) {
          _log('Failed to remove Realtime channel: $removeError\n$stackTrace');
        }
      }
      await _connect(generation);
    });
    _updateFallbackTimer();
  }

  void _scheduleRefresh({
    String? table,
    bool all = false,
    required String reason,
  }) {
    if (table != null) _pendingTables.add(table);
    _pendingAll = _pendingAll || all;
    _pendingReasons.add(reason);
    _debounce?.cancel();
    _debounce = Timer(_debounceDuration, () {
      final refreshAll = _pendingAll;
      final tables = refreshAll ? allTables : Set<String>.of(_pendingTables);
      final reasons = Set<String>.of(_pendingReasons);
      _pendingAll = false;
      _pendingTables.clear();
      _pendingReasons.clear();
      _debounce = null;

      final categories = categoriesForTables(tables);
      _log(
        'Refreshing categories=${categories.map((category) => category.name).join(',')} '
        'for tables=${tables.join(',')} (reason=${reasons.join(',')}).',
      );
      final listeners = _listeners.values
          .where(
            (listener) =>
                listener.organizationId == _organizationId &&
                categories.contains(listener.category),
          )
          .toList();
      unawaited(
        Future.wait<void>(
          listeners.map(
            (listener) => _refreshListener(listener, tables, reasons),
          ),
        ),
      );
    });
  }

  Future<void> _refreshListener(
    _SyncListener listener,
    Set<String> tables,
    Set<String> reasons,
  ) async {
    final affectedTables =
        _tablesByCategory[listener.category]!.intersection(tables);
    _log(
      'Refresh start category=${listener.category.name} '
      '(tables=${affectedTables.join(',')}, reason=${reasons.join(',')}).',
    );
    try {
      await listener.onRefresh();
      _log('Refresh end category=${listener.category.name}.');
    } catch (error, stackTrace) {
      _log(
        'Refresh error category=${listener.category.name}: '
        '$error\n$stackTrace',
      );
    }
  }

  void _updateFallbackTimer() {
    final shouldRefresh =
        _appActive &&
        _listeners.isNotEmpty &&
        _organizationId != null &&
        !_connected;
    if (!shouldRefresh) {
      _fallbackTimer?.cancel();
      _fallbackTimer = null;
      return;
    }
    if (_fallbackTimer != null) return;

    _log(
      'Starting $_fallbackInterval fallback refresh while Realtime is disconnected.',
    );
    _fallbackTimer = Timer.periodic(_fallbackInterval, (_) {
      if (!_appActive ||
          _listeners.isEmpty ||
          _organizationId == null ||
          _connected) {
        _updateFallbackTimer();
        return;
      }
      _log('Running disconnected-session fallback refresh.');
      _scheduleRefresh(all: true, reason: 'fallback');
    });
  }

  void _setConnectionStatus(CashlySyncConnectionStatus status) {
    if (_connectionStatus.value == status) {
      _updateFallbackTimer();
      return;
    }
    _connectionStatus.value = status;
    _log('Connection state: ${status.name}.');
    _updateFallbackTimer();
  }

  Future<void> _removeCurrentChannel() async {
    final channel = _channel;
    _channel = null;
    if (channel == null) return;
    try {
      await Supabase.instance.client.removeChannel(channel);
    } catch (error, stackTrace) {
      _log('Failed to remove Realtime channel: $error\n$stackTrace');
    }
  }

  void _log(String message) {
    if (kDebugMode) debugPrint('[CashlySync] $message');
  }
}

class _SyncListener {
  const _SyncListener({
    required this.organizationId,
    required this.category,
    required this.onRefresh,
  });

  final String organizationId;
  final CashlySyncCategory category;
  final Future<void> Function() onRefresh;
}

class CashlySyncSubscription {
  CashlySyncSubscription(this._dispose);

  final VoidCallback _dispose;
  bool _isDisposed = false;

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _dispose();
  }
}
