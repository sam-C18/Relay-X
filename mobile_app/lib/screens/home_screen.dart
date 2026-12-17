import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
// import '../models/app_status.dart';
import '../models/sos_message.dart';
import '../services/gps_service.dart';
import '../services/sos_service.dart';
import '../foundation/adapters/ble_communication_adapter.dart';
import '../foundation/contracts/communication_port.dart';
import '../foundation/contracts/network_status_monitor.dart';
import '../foundation/persistence/sqlite_sos_storage.dart';
import '../foundation/application/local_sos_envelope_factory.dart';
import 'sos_queue_screen.dart';
import 'incoming_sos_feed_screen.dart';
import '../widgets/app_theme.dart';
import '../widgets/sos_button.dart';
import '../widgets/subtle_grid_painter.dart';
import '../widgets/permission_prompt_card.dart';

/// Home screen — the first screen users see.
/// Shows device status, the SOS button, and navigation to Settings.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.blePort,
    this.nearbyPort,
    this.networkStatusMonitor,
    this.outbox,
    this.localOriginId,
    this.backendApiBaseUrl = '',
    this.envelopeFactory,
    this.onConfirmedSos,
    this.enablePlatformServices = true,
  });

  final CommunicationPort? blePort;
  final CommunicationPort? nearbyPort;
  final NetworkStatusMonitor? networkStatusMonitor;
  final BackendSyncOutbox? outbox;
  final String? localOriginId;
  final String backendApiBaseUrl;
  final LocalSosEnvelopeFactory? envelopeFactory;
  final Future<void> Function(ConfirmedSosMessage)? onConfirmedSos;
  final bool enablePlatformServices;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isSending = false;
  bool _sosSent = false;
  SosMessage? _sentMessage;
  bool _showDetails = false;
  Timer? _tipTimer;
  Timer? _peerRefreshTimer;
  Timer? _outboxRefreshTimer;
  Timer? _sosCooldownTimer;
  DateTime? _sosCooldownUntil;
  int _sosCooldownSecondsRemaining = 0;
  int _tipIndex = 0;

  String get _sosCooldownLabel {
    final minutes =
        (_sosCooldownSecondsRemaining ~/ 60).toString().padLeft(2, '0');
    final seconds =
        (_sosCooldownSecondsRemaining % 60).toString().padLeft(2, '0');
    return 'Next SOS in $minutes:$seconds';
  }

  static const _calmTips = [
    'Help is on the way. Stay calm and stay where you are if safe.',
    'Breathe slowly: inhale 4 seconds, hold 4, exhale 4.',
    'Drop your shoulders and unclench your jaw.',
    'If safe, move to a visible, sheltered spot and conserve phone battery.',
    'Keep Bluetooth & Nearby on so nearby RELAYX devices can relay your signal.',
  ];

  final GpsService _gpsService = GpsService();
  late final BleCommunicationAdapter? _bleAdapter;
  StreamSubscription<BleStatus>? _bleStatusSubscription;
  late final SosService? _sosService;
  bool _locationEnabled = false;
  bool _bluetoothEnabled = false;
  bool _bluetoothPermissionMissing = false;
  bool _nearbyPermissionMissing = false;
  bool _locationPermissionMissing = false;
  int _pendingOutboxCount = 0;

  bool get _canSendSos {
    return _bluetoothEnabled && _locationEnabled;
  }

  @override
  void initState() {
    super.initState();
    _peerRefreshTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _outboxRefreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _refreshOutboxCount();
    });
    _bleAdapter = kIsWeb || !widget.enablePlatformServices
        ? null
        : BleCommunicationAdapter();
    _sosService =
        kIsWeb || !widget.enablePlatformServices ? null : SosService();
    if (kIsWeb || !widget.enablePlatformServices) {
      _refreshOutboxCount();
      return;
    }
    _initServices();
    _refreshOutboxCount();
    _bleStatusSubscription =
        _bleAdapter!.bluetoothStatusStream.listen((status) {
      if (!mounted) return;
      setState(() => _bluetoothEnabled = status == BleStatus.ready);
    });
  }

  Future<void> _initServices() async {
    await _checkBluetooth();
    await Future.delayed(const Duration(milliseconds: 500));
    await _checkGps();
    await _requestNearbyWifiPermission();
  }

  /// Request the Android 13+ Nearby Connections runtime permission.
  Future<void> _requestNearbyWifiPermission() async {
    try {
      if (kIsWeb ||
          defaultTargetPlatform != TargetPlatform.android ||
          (await DeviceInfoPlugin().androidInfo).version.sdkInt < 33) {
        return;
      }
      final status = await Permission.nearbyWifiDevices.request();
      if (!mounted) return;
      setState(() => _nearbyPermissionMissing =
          status.isDenied || status.isPermanentlyDenied);
    } catch (_) {}
  }

  Future<void> _refreshOutboxCount() async {
    final outbox = widget.outbox;
    if (outbox == null) return;
    final items = await outbox.getAll(limit: 100);
    if (mounted) setState(() => _pendingOutboxCount = items.length);
  }

  Future<void> _checkBluetooth() async {
    final bleAdapter = _bleAdapter;
    if (bleAdapter == null) return;
    final permissions = await bleAdapter.requestPermissions();
    final hasPermission =
        permissions.values.every((status) => status.isGranted);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final isBtOn = bleAdapter.bluetoothEnabled;

    if (!mounted) return;

    setState(() {
      _bluetoothPermissionMissing = !hasPermission;
      _bluetoothEnabled = hasPermission && isBtOn;
    });
  }

  Future<void> _checkGps() async {
    final hasPermission = await _gpsService.requestLocationPermission();
    final serviceEnabled = await _gpsService.isLocationServiceEnabled();

    if (!mounted) return;

    setState(() {
      _locationPermissionMissing = !hasPermission || !serviceEnabled;
      _locationEnabled = hasPermission && serviceEnabled;
    });
  }

  bool get _hasMissingPermissions =>
      _bluetoothPermissionMissing ||
      _nearbyPermissionMissing ||
      _locationPermissionMissing;

  Future<void> _requestMissingPermissions() async {
    await _checkBluetooth();
    await _checkGps();
    await _requestNearbyWifiPermission();
  }

  Future<void> _showPermissionDialog() async {
    final missing = <String>[];
    if (_bluetoothPermissionMissing) missing.add('Bluetooth');
    if (_nearbyPermissionMissing) missing.add('Nearby devices');
    if (_locationPermissionMissing) missing.add('Location');

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Turn on required permissions',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'RelayX needs ${missing.join(', ')} to activate the SOS trigger.',
                style: TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        await openAppSettings();
                      },
                      child: const Text('Open settings'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        Navigator.pop(sheetContext);
                        await _requestMissingPermissions();
                      },
                      child: const Text('Request again'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tipTimer?.cancel();
    _peerRefreshTimer?.cancel();
    _outboxRefreshTimer?.cancel();
    _sosCooldownTimer?.cancel();
    _bleStatusSubscription?.cancel();
    unawaited(_bleAdapter?.dispose());
    super.dispose();
  }

  void _handleSosPressed() async {
    if (_sosCooldownSecondsRemaining > 0 || _isSending) return;
    final sosService = _sosService;
    if (!kIsWeb && (!_canSendSos || sosService == null)) return;

    setState(() => _isSending = true);

    try {
      // Create SOS message with GPS and device ID (web uses a local preview message).
      final sosMessage = sosService != null
          ? await sosService.createSosMessage().timeout(
                const Duration(seconds: 3),
              )
          : SosMessage(
              messageId: 'web-${DateTime.now().millisecondsSinceEpoch}',
              latitude: 0.0,
              longitude: 0.0,
              altitude: 0.0,
              accuracy: 0.0,
              timestamp: DateTime.now(),
              relayCount: 0,
              isActive: true,
              deviceId: 'WEB_BROWSER',
            );
      final envelopeFactory = widget.envelopeFactory;
      ConfirmedSosMessage? confirmed;
      if (envelopeFactory != null) {
        confirmed = await envelopeFactory
            .createConfirmed(sosMessage)
            .timeout(const Duration(seconds: 3));
      }
      if (confirmed != null && widget.onConfirmedSos != null) {
        await widget.onConfirmedSos!(confirmed);
      } else if (!kIsWeb) {
        throw StateError(
          'SOS relay runtime is unavailable. The SOS was not sent.',
        );
      }

      if (!mounted) return;
      _tipTimer?.cancel();
      _tipTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!mounted) return;
        setState(() {
          _tipIndex = (_tipIndex + 1) % _calmTips.length;
        });
      });
      setState(() {
        _isSending = false;
        _sosSent = true;
        _sentMessage = sosMessage;
        _sosCooldownUntil = DateTime.now().add(const Duration(seconds: 30));
        _sosCooldownSecondsRemaining = 30;
      });
      _sosCooldownTimer?.cancel();
      _sosCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        final remaining =
            _sosCooldownUntil!.difference(DateTime.now()).inSeconds;
        if (remaining <= 0) {
          timer.cancel();
          _tipTimer?.cancel();
          setState(() {
            _sosSent = false;
            _sosCooldownSecondsRemaining = 0;
            _sosCooldownUntil = null;
          });
        } else {
          setState(() => _sosCooldownSecondsRemaining = remaining);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);

      // Show error snackbar
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $e'),
          backgroundColor: AppTheme.sosRed,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundDark,
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: AppTheme.showGrid,
          builder: (context, gridVisible, _) => Stack(
            fit: StackFit.expand,
            children: [
              if (gridVisible)
                CustomPaint(
                  painter: SubtleGridPainter(isLight: AppTheme.isLightForView),
                  size: Size.infinite,
                ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 700;
                  final bottomPadding = compact ? 78.0 : 92.0;
                  return Column(
                    children: [
                      _buildTopBar(compact),
                      Expanded(
                        child: SingleChildScrollView(
                          padding:
                              EdgeInsets.fromLTRB(18, 4, 18, bottomPadding),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                                minHeight:
                                    constraints.maxHeight - bottomPadding - 58),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildPrivacyCard(compact),
                                SizedBox(height: compact ? 10 : 16),
                                Center(
                                    child: SosButton(
                                  isEnabled: (kIsWeb || _canSendSos) &&
                                      _sosCooldownSecondsRemaining == 0,
                                  isSending: _isSending,
                                  isSent: _sosSent,
                                  onPressed: _handleSosPressed,
                                  compact: compact,
                                )),
                                if (_sosCooldownSecondsRemaining > 0) ...[
                                  const SizedBox(height: 2),
                                  Center(
                                    child: Text(
                                      _sosCooldownLabel,
                                      style: TextStyle(
                                        color: AppTheme.textSecondary,
                                        fontSize: 11,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                                if (_sosSent) ...[
                                  SizedBox(height: compact ? 10 : 14),
                                  _buildSentTipsAndDetails(),
                                ],
                                SizedBox(height: compact ? 8 : 14),
                                if (_hasMissingPermissions) ...[
                                  _buildPermissionPrompt(compact),
                                  SizedBox(height: compact ? 8 : 12),
                                ],
                                _buildStatusCards(compact),
                              ],
                            ),
                          ),
                        ),
                      ),
                      _buildBottomNavigation(compact),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Top bar with app name and settings icon ──────────────────────────────
  Widget _buildTopBar(bool compact) {
    return Padding(
      padding: EdgeInsets.fromLTRB(18, compact ? 8 : 12, 18, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'RELAYX',
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: compact ? 22 : 26,
                    fontWeight: FontWeight.w900,
                    height: 1,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'Offline SOS & Peer Relay',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                tooltip: 'Outbox queue',
                iconSize: 20,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => SosQueueScreen(
                      outbox: widget.outbox,
                      localOriginId: widget.localOriginId),
                )),
                icon: const Icon(Icons.inbox_outlined),
              ),
              if (_pendingOutboxCount > 0)
                Positioned(
                  right: 2,
                  top: 2,
                  child: Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: AppTheme.pendingAmber, shape: BoxShape.circle),
                    child: Text('$_pendingOutboxCount',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w800)),
                  ),
                ),
            ],
          ),
          IconButton(
            tooltip: 'Settings',
            iconSize: 20,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => Navigator.pushNamed(context, '/settings'),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionPrompt(bool compact) {
    final missing = <String>[];
    if (_bluetoothPermissionMissing) missing.add('Bluetooth');
    if (_nearbyPermissionMissing) missing.add('Nearby');
    if (_locationPermissionMissing) missing.add('Location');

    return PermissionPromptCard(
      missingPermissions: missing,
      onTurnOn: _showPermissionDialog,
      compact: compact,
    );
  }

  Widget _buildPrivacyCard(bool compact) {
    final keyReady = widget.localOriginId != null;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 12 : 15),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderColor),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 14,
              offset: const Offset(0, 5))
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
                color: AppTheme.activePeer.withValues(alpha: 0.1),
                shape: BoxShape.circle),
            child: Icon(Icons.verified_user_outlined,
                color: AppTheme.activePeer, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('DEVICE IDENTITY',
                    style: TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 9,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text('SOS is signed on this device. Peer delivery is unconfirmed.',
                    style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            constraints: const BoxConstraints(maxWidth: 82),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
                color: AppTheme.surfaceDark,
                borderRadius: BorderRadius.circular(999)),
            child: Text(keyReady ? 'KEY READY' : 'KEY LOCAL',
                style: TextStyle(
                    color:
                        keyReady ? AppTheme.activePeer : AppTheme.pendingAmber,
                    fontSize: 8,
                    fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }

  Widget _buildSentTipsAndDetails() {
    final msg = _sentMessage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: AppTheme.successGreen.withValues(alpha: 0.4),
            ),
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: child,
            ),
            child: Center(
              key: ValueKey(_tipIndex),
              child: Text(
                _calmTips[_tipIndex],
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        InkWell(
          onTap: () => setState(() => _showDetails = !_showDetails),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.surfaceCard,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'SOS Details',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _showDetails
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: AppTheme.textSecondary,
                    ),
                  ],
                ),
                if (_showDetails && msg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Status: SOS Sent',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppTheme.successGreen,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ID: ${msg.messageId}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Coordinates: ${msg.latitude.toStringAsFixed(4)}, ${msg.longitude.toStringAsFixed(4)}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusCards(bool compact) {
    final peerIds = <String>{
      ...?widget.blePort?.connectedPeerIds,
      ...?widget.nearbyPort?.connectedPeerIds,
    };
    final peerCount = peerIds.length;
    final nearbyState = widget.nearbyPort?.state;
    final meshState = switch (nearbyState) {
      null => 'UNAVAILABLE',
      TransportState.ready => 'READY',
      TransportState.starting => 'STARTING',
      TransportState.stopped => 'STOPPED',
      TransportState.unavailable => 'UNAVAILABLE',
      TransportState.failed => 'FAILED',
    };
    final spacing =
        AppTheme.cardDensity.value == RelayxCardDensity.compact ? 7.0 : 10.0;
    final cardHeight = compact ? 66.0 : 74.0;
    return Row(
      children: [
        Expanded(
            child: _StatusCard(
                icon: Icons.hub_outlined,
                label: 'PEERS',
                value: '$peerCount Active',
                height: cardHeight,
                color:
                    peerCount > 0 ? AppTheme.activePeer : AppTheme.textMuted)),
        SizedBox(width: spacing),
        Expanded(
            child: _StatusCard(
                icon: Icons.inbox_outlined,
                label: 'OUTBOX',
                value: '$_pendingOutboxCount Queued',
                height: cardHeight,
                color: _pendingOutboxCount > 0
                    ? AppTheme.pendingAmber
                    : AppTheme.textMuted)),
        SizedBox(width: spacing),
        Expanded(
            child: _StatusCard(
                icon: Icons.route_outlined,
                label: 'MESH',
                value: meshState,
                height: cardHeight,
                color: nearbyState == TransportState.ready
                    ? AppTheme.activePeer
                    : AppTheme.textMuted)),
      ],
    );
  }

  Widget _buildBottomNavigation(bool compact) {
    return Container(
      height: compact ? 62 : 68,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: AppTheme.borderColor),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 18,
                offset: const Offset(0, 6))
          ]),
      child: Row(
        children: [
          _NavItem(
              icon: Icons.home_rounded,
              label: 'Home',
              selected: true,
              onTap: () {}),
          _NavItem(
              icon: Icons.notifications_outlined,
              label: 'Feed',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => IncomingSosFeedScreen(
                      outbox: widget.outbox,
                      localOriginId: widget.localOriginId,
                      apiBaseUrl: widget.backendApiBaseUrl)))),
          _NavItem(
              icon: Icons.inbox_outlined,
              label: 'Outbox',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => SosQueueScreen(
                      outbox: widget.outbox,
                      localOriginId: widget.localOriginId)))),
          _NavItem(
              icon: Icons.settings_outlined,
              label: 'Settings',
              onTap: () => Navigator.pushNamed(context, '/settings')),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.height,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.textPrimary : AppTheme.textSecondary;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          height: 56,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 9,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
