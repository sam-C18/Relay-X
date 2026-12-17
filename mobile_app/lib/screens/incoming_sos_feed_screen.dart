import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../foundation/contracts/sos_protocol.dart';
import '../foundation/persistence/sqlite_sos_storage.dart';
import '../widgets/app_theme.dart';
import 'sos_incident_map.dart';

class IncomingSosFeedScreen extends StatefulWidget {
  const IncomingSosFeedScreen({
    super.key,
    required this.outbox,
    required this.localOriginId,
    this.apiBaseUrl = '',
    this.loadMapTiles = true,
  });

  final BackendSyncOutbox? outbox;
  final String? localOriginId;
  final String apiBaseUrl;
  final bool loadMapTiles;

  @override
  State<IncomingSosFeedScreen> createState() => _IncomingSosFeedScreenState();
}

class _IncomingSosFeedScreenState extends State<IncomingSosFeedScreen>
    with WidgetsBindingObserver {
  List<SosEnvelope> _alerts = const [];
  Timer? _refreshTimer;
  bool _isLoading = true;
  bool _loadFailed = false;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_refresh()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<List<SosEnvelope>> _loadAlerts() async {
    final outbox = widget.outbox;
    final localOriginId = widget.localOriginId;
    if (outbox == null || localOriginId == null) return const [];

    final now = DateTime.now().toUtc();
    final seenIds = <String>{};
    final alerts = <String, SosEnvelope>{};
    for (final item in await outbox.getAll()) {
      final message = item.message;
      if (message.originId == localOriginId ||
          !message.expiresAt.isAfter(now) ||
          !seenIds.add(message.messageId)) {
        continue;
      }
      alerts[message.messageId] = message;
    }
    if (widget.apiBaseUrl.trim().isNotEmpty) {
      try {
        final base = widget.apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
        final response = await http
            .get(Uri.parse('$base/sos'))
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200) {
          final decoded = jsonDecode(response.body);
          if (decoded is List) {
            const codec = JsonSosPayloadCodec();
            for (final item in decoded) {
              if (item is! Map<String, dynamic>) continue;
              final message = codec.decode(
                Uint8List.fromList(utf8.encode(jsonEncode(item))),
              );
              if (message.originId != localOriginId &&
                  message.status == 'active' &&
                  message.expiresAt.isAfter(now)) {
                alerts[message.messageId] = message;
              }
            }
          }
        }
      } catch (_) {
        // Keep locally received SOS visible if the backend is unreachable.
      }
    }
    final result = alerts.values.toList()
      ..sort((left, right) => right.createdAt.compareTo(left.createdAt));
    return result;
  }

  Future<void> _refresh() async {
    if (_isRefreshing || widget.outbox == null) return;
    _isRefreshing = true;
    try {
      final alerts = await _loadAlerts();
      if (mounted) {
        setState(() {
          _alerts = alerts;
          _isLoading = false;
          _loadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
      }
    } finally {
      _isRefreshing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundDark,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(context),
            _buildForwardingNote(),
            Expanded(
              child: widget.outbox == null
                  ? _buildUnavailable()
                  : _isLoading && _alerts.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : _loadFailed && _alerts.isEmpty
                          ? _buildError()
                          : _alerts.isEmpty
                              ? _buildEmpty()
                              : RefreshIndicator(
                                  onRefresh: _refresh,
                                  child: ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 16, 16, 24),
                                    itemCount: _alerts.length + 1,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 10),
                                    itemBuilder: (context, index) => index == 0
                                        ? SosIncidentMap(
                                            messages: _alerts,
                                            loadMapTiles: widget.loadMapTiles,
                                          )
                                        : _IncomingAlertCard(
                                            message: _alerts[index - 1]),
                                  ),
                                ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'Gateway feed shows active SOS records held locally or received from the backend. It does not confirm that responders were dispatched.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textMuted, fontSize: 10),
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
          Expanded(
            child: Text(
              'INCOMING SOS',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Refresh feed',
            onPressed: widget.outbox == null ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildForwardingNote() {
    final apiUri = Uri.tryParse(widget.apiBaseUrl.trim());
    final apiState = apiUri == null || apiUri.scheme != 'https'
        ? 'A reachable HTTPS backend is required to upload and load gateway-wide SOS records.'
        : 'This device forwards to connected peers and retries backend upload while the app is open.';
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
          Icon(Icons.info_outline_rounded,
              color: AppTheme.warningOrange, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              apiState,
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

  Widget _buildUnavailable() => const _FeedMessage(
        icon: Icons.storage_rounded,
        title: 'Incoming feed unavailable',
        detail: 'Local SOS storage is unavailable on this platform.',
      );

  Widget _buildError() => const _FeedMessage(
        icon: Icons.error_outline_rounded,
        title: 'Could not load incoming SOS',
        detail: 'Local feed data could not be read. Try refreshing.',
      );

  Widget _buildEmpty() => const _FeedMessage(
        icon: Icons.notifications_none_rounded,
        title: 'No active incoming SOS',
        detail: 'Validated, unexpired incoming alerts will appear here.',
      );
}

class _IncomingAlertCard extends StatelessWidget {
  const _IncomingAlertCard({required this.message});

  final SosEnvelope message;

  @override
  Widget build(BuildContext context) {
    final isCancelled = message.status == 'cancelled';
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
                isCancelled
                    ? Icons.notifications_off_outlined
                    : Icons.warning_amber_rounded,
                color: isCancelled ? AppTheme.textMuted : AppTheme.sosRed,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCancelled ? 'Cancelled alert' : 'Active incoming alert',
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (message.hopCount > 0)
                Text(
                  '${message.hopCount} prior hops',
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 10,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _FeedDetail(label: 'MESSAGE ID', value: message.messageId),
          const SizedBox(height: 8),
          const _FeedDetail(
            label: 'VALIDATION',
            value: 'Accepted by this device',
          ),
          const SizedBox(height: 8),
          _FeedDetail(
            label: 'EXPIRES',
            value: _formatTime(message.expiresAt),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime value) {
    final local = value.toLocal();
    final date = '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    final time = '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
    return '$date $time';
  }
}

class _FeedDetail extends StatelessWidget {
  const _FeedDetail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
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

class _FeedMessage extends StatelessWidget {
  const _FeedMessage({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Center(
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
