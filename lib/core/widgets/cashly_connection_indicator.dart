import 'package:flutter/material.dart';

import '../sync/cashly_sync_service.dart';

class CashlyConnectionIndicator extends StatelessWidget {
  const CashlyConnectionIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CashlySyncConnectionStatus>(
      valueListenable: CashlySyncService.instance.connectionStatus,
      builder: (context, status, child) {
        final (label, color) = switch (status) {
          CashlySyncConnectionStatus.live => ('Live', Colors.green),
          CashlySyncConnectionStatus.reconnecting => (
            'Reconnecting',
            Colors.orange,
          ),
          CashlySyncConnectionStatus.offline => ('Offline', Colors.red),
        };

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle, size: 8, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: color),
            ),
          ],
        );
      },
    );
  }
}
