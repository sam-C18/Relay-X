import 'package:flutter/material.dart';

import '../foundation/persistence/sqlite_sos_storage.dart';
import '../widgets/app_theme.dart';

class SosQueueScreen extends StatefulWidget {
  const SosQueueScreen({
    super.key,
    required this.outbox,
    required this.localOriginId,
  });

  final BackendSyncOutbox? outbox;
  final String? localOriginId;

  @override
  State<SosQueueScreen> createState() => _SosQueueScreenState();
}

class _SosQueueScreenState extends State<SosQueueScreen> {
  late Future<List<BackendSyncOutboxItem>> _itemsFuture;

  @override
  void initState() {
    super.initState();
    _itemsFuture = _loadItems();
  }

  Future<List<BackendSyncOutboxItem>> _loadItems() async {
    final outbox = widget.outbox;
    if (outbox == null) return const [];
    return outbox.getAll();
  }

  Future<void> _refresh() async {
    setState(() => _itemsFuture = _loadItems());
    await _itemsFuture;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundDark,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(context),
            _buildSafetyBanner(),
            Expanded(
              child: widget.outbox == null
                  ? _buildUnavailable()
                  : FutureBuilder<List<BackendSyncOutboxItem>>(
                      future: _itemsFuture,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (snapshot.hasError) return _buildLoadError();
                        final items = snapshot.data ?? const [];
                        if (items.isEmpty) return _buildEmpty();
                        return RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                            itemCount: items.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) => _QueueRecordCard(
                              item: items[index],
                              localOriginId: widget.localOriginId,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.borderColor)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'SOS DELIVERY QUEUE',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Refresh queue',
            onPressed: widget.outbox == null ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildSafetyBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.warningOrange.withValues(alpha: 0.08),
        border:
            Border.all(color: AppTheme.warningOrange.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded,
              color: AppTheme.warningOrange, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Peer delivery or backend queueing does not mean emergency responders have been dispatched. Backend sync runs while the app is open when an API URL is configured.',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 11,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnavailable() => const _QueueMessage(
        icon: Icons.storage_rounded,
        title: 'Queue storage unavailable',
        detail: 'The local SOS outbox is not available on this platform.',
      );

  Widget _buildLoadError() => const _QueueMessage(
        icon: Icons.error_outline_rounded,
        title: 'Could not load SOS queue',
        detail: 'Local queue data could not be read. Try refreshing.',
      );

  Widget _buildEmpty() => const _QueueMessage(
        icon: Icons.inbox_outlined,
        title: 'No queued SOS records',
        detail: 'Records awaiting backend synchronization will appear here.',
      );
}

class _QueueRecordCard extends StatelessWidget {
  const _QueueRecordCard({
    required this.item,
    required this.localOriginId,
  });

  final BackendSyncOutboxItem item;
  final String? localOriginId;

  @override
  Widget build(BuildContext context) {
    final message = item.message;
    final isLocal = localOriginId != null && message.originId == localOriginId;
    final isPreviouslyRelayed = !isLocal && message.hopCount > 0;
    final expired = !message.expiresAt.isAfter(DateTime.now().toUtc());
    final recordKind = isLocal
        ? 'Outbound from this device'
        : isPreviouslyRelayed
            ? 'Accepted inbound via relay'
            : 'Accepted inbound SOS';
    final peerState = isLocal
        ? 'Saved locally; peer receipt not recorded'
        : 'Accepted here; forwarded to connected peers when available';
    final backendState = expired
        ? 'Queued locally; message expired before sync'
        : 'Queued for backend sync';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLocal
                    ? Icons.north_east_rounded
                    : Icons.call_received_rounded,
                color: isLocal ? AppTheme.sosRed : AppTheme.warningOrange,
                size: 16,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  recordKind,
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (isPreviouslyRelayed)
                Text(
                  '${message.hopCount} hops',
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 10,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _StatusLine(label: 'MESSAGE ID', value: message.messageId),
          const SizedBox(height: 10),
          _StatusLine(label: 'PEER / LINK STATE', value: peerState),
          const SizedBox(height: 8),
          _StatusLine(label: 'BACKEND SYNC STATE', value: backendState),
          if (item.attemptCount > 0) ...[
            const SizedBox(height: 8),
            _StatusLine(
              label: 'UPLOAD ATTEMPTS',
              value: item.attemptCount.toString(),
            ),
          ],
          if (item.nextAttemptAt != null) ...[
            const SizedBox(height: 8),
            _StatusLine(
              label: 'NEXT RETRY',
              value: _formatTime(item.nextAttemptAt!),
            ),
          ],
        ],
      ),
    );
  }

  String _formatTime(DateTime value) {
    final local = value.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: AppTheme.textMuted,
            fontSize: 9,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

class _QueueMessage extends StatelessWidget {
  const _QueueMessage({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppTheme.textMuted, size: 34),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
