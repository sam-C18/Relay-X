import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../foundation/testing/debug_drill_controller.dart';
import '../widgets/app_theme.dart';

/// Settings screen — manage all permissions required by RelayX.
///
/// Mesh transport permissions (any ONE is enough to send SOS):
///   • Bluetooth Low Energy (BLE) — relay transport
///   • Google Nearby Connections — replaceable peer transport (not Wi-Fi Direct)
///                   Android: ACCESS_WIFI_STATE + CHANGE_WIFI_STATE
///                            + location permission on older Android versions
///                   iOS:     Platform support depends on Nearby Connections plugin
///
/// Location permission (REQUIRED for SOS GPS payload):
///   • Android: ACCESS_FINE_LOCATION
///   • iOS: NSLocationWhenInUseUsageDescription
///
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.drillController,
    this.localKeyFingerprint,
    this.localOriginId,
    this.localPublicKeyBase64,
  });

  final DebugDrillController? drillController;
  final Future<String> Function()? localKeyFingerprint;
  final String? localOriginId;
  final Future<String> Function()? localPublicKeyBase64;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  bool _bluetoothEnabled = true;
  bool _wifiDirectEnabled = false;
  bool _locationEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!kIsWeb) _refreshPermissionStates();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !kIsWeb) {
      _refreshPermissionStates();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refreshPermissionStates() async {
    try {
      final location = await Permission.location.status;
      final bluetooth = await Permission.bluetoothScan.status;
      final nearby = await Permission.nearbyWifiDevices.status;
      if (!mounted) return;
      setState(() {
        _locationEnabled = location.isGranted;
        _bluetoothEnabled = bluetooth.isGranted;
        _wifiDirectEnabled = nearby.isGranted;
      });
    } catch (_) {}
  }

  Future<void> _enablePermission(Permission permission) async {
    final status = await permission.request();
    if (!mounted) return;
    if (status.isPermanentlyDenied) {
      await openAppSettings();
      return;
    }
    await _refreshPermissionStates();
  }

  Future<void> _enableBluetooth() async {
    if (_bluetoothEnabled) {
      await openAppSettings();
      return;
    }
    await _enablePermission(Permission.bluetoothScan);
    await _enablePermission(Permission.bluetoothConnect);
    await _enablePermission(Permission.bluetoothAdvertise);
  }

  Future<void> _enableNearby() async {
    if (_wifiDirectEnabled) {
      await openAppSettings();
      return;
    }
    await _enablePermission(Permission.nearbyWifiDevices);
  }

  Future<void> _enableLocation() async {
    if (_locationEnabled) {
      await openAppSettings();
      return;
    }
    await _enablePermission(Permission.location);
  }

  /// The active Nearby transport requires Bluetooth, Nearby and location access.
  bool get _canSendSos =>
      _bluetoothEnabled && _wifiDirectEnabled && _locationEnabled;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundDark,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(context),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  // ── Mesh Transport ─────────────────────────────────────
                  _buildSectionLabel('MESH TRANSPORT'),
                  const SizedBox(height: 4),
                  _buildSectionNote(
                    'Nearby Connections is the active peer transport.',
                  ),
                  const SizedBox(height: 10),

                  // Bluetooth card
                  _buildToggleCard(
                    icon: Icons.bluetooth_rounded,
                    title: 'Bluetooth',
                    subtitle:
                        'Permission status only; Android controls the radio',
                    badgeLabel: 'REQUIRED',
                    value: _bluetoothEnabled,
                    actionLabel: _bluetoothEnabled
                        ? 'MANAGE IN SYSTEM SETTINGS'
                        : 'GRANT BLUETOOTH ACCESS',
                    onAction: _enableBluetooth,
                    permNote: 'Android: BLUETOOTH_CONNECT + BLUETOOTH_SCAN\n'
                        'iOS: NSBluetoothAlwaysUsageDescription',
                  ),
                  const SizedBox(height: 10),

                  // Nearby Connections card
                  _buildToggleCard(
                    icon: Icons.wifi_tethering_rounded,
                    title: 'Nearby Connections',
                    subtitle:
                        'Permission for automatic peer discovery and connection',
                    badgeLabel: 'NEARBY',
                    badgeColor: AppTheme.wifiBlue,
                    value: _wifiDirectEnabled,
                    actionLabel: _wifiDirectEnabled
                        ? 'MANAGE IN SYSTEM SETTINGS'
                        : 'GRANT NEARBY ACCESS',
                    onAction: _enableNearby,
                    permNote: 'Android: Nearby Wi-Fi / Bluetooth permissions\n'
                        '+ location permission on older Android versions',
                    highlightColor: AppTheme.wifiBlue,
                  ),

                  const SizedBox(height: 20),

                  // ── Location ───────────────────────────────────────────
                  _buildSectionLabel('LOCATION'),
                  const SizedBox(height: 4),
                  _buildSectionNote(
                    'GPS coordinates are embedded in every SOS broadcast.',
                  ),
                  const SizedBox(height: 10),
                  _buildToggleCard(
                    icon: Icons.gps_fixed_rounded,
                    title: 'Location / GPS',
                    subtitle: 'Embeds coordinates in SOS payload',
                    value: _locationEnabled,
                    actionLabel: _locationEnabled
                        ? 'MANAGE IN SYSTEM SETTINGS'
                        : 'GRANT LOCATION ACCESS',
                    onAction: _enableLocation,
                    permNote: 'Android: ACCESS_FINE_LOCATION\n'
                        'iOS: NSLocationWhenInUseUsageDescription',
                  ),

                  const SizedBox(height: 24),

                  _buildSectionLabel('APPEARANCE'),
                  const SizedBox(height: 10),
                  ValueListenableBuilder<RelayxThemeMode>(
                    valueListenable: AppTheme.displayTheme,
                    builder: (context, mode, _) =>
                        SegmentedButton<RelayxThemeMode>(
                      segments: const [
                        ButtonSegment<RelayxThemeMode>(
                          value: RelayxThemeMode.system,
                          icon: Icon(Icons.phone_android_outlined),
                          label: Text('System'),
                        ),
                        ButtonSegment<RelayxThemeMode>(
                          value: RelayxThemeMode.light,
                          icon: Icon(Icons.light_mode_outlined),
                          label: Text('Light'),
                        ),
                        ButtonSegment<RelayxThemeMode>(
                          value: RelayxThemeMode.dark,
                          icon: Icon(Icons.dark_mode_outlined),
                          label: Text('Dark'),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (selection) {
                        AppTheme.setDisplayTheme(selection.first);
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<bool>(
                    valueListenable: AppTheme.showGrid,
                    builder: (context, gridVisible, _) => SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      minVerticalPadding: 10,
                      title: const Text('Subtle Grid Background'),
                      value: gridVisible,
                      onChanged: AppTheme.setGridVisible,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<RelayxCardDensity>(
                    valueListenable: AppTheme.cardDensity,
                    builder: (context, density, _) =>
                        SegmentedButton<RelayxCardDensity>(
                      segments: const [
                        ButtonSegment<RelayxCardDensity>(
                          value: RelayxCardDensity.compact,
                          label: Text('Compact'),
                        ),
                        ButtonSegment<RelayxCardDensity>(
                          value: RelayxCardDensity.comfortable,
                          label: Text('Comfortable'),
                        ),
                      ],
                      selected: {density},
                      onSelectionChanged: (selection) {
                        AppTheme.setCardDensity(selection.first);
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildSectionNote('ACCENT COLOR'),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<RelayxAccent>(
                    valueListenable: AppTheme.selectedAccent,
                    builder: (context, selected, _) => Row(
                      children: [
                        for (final accent in const [
                          RelayxAccent.crimson,
                          RelayxAccent.amber,
                          RelayxAccent.slate,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 14),
                            child: Tooltip(
                              message: accent.name,
                              child: InkWell(
                                onTap: () => AppTheme.setAccent(accent),
                                customBorder: const CircleBorder(),
                                child: Semantics(
                                  button: true,
                                  selected: selected == accent,
                                  label: '${accent.name} accent',
                                  child: Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: AppTheme.accentColorFor(accent),
                                      border: Border.all(
                                        color: selected == accent
                                            ? AppTheme.textPrimary
                                            : AppTheme.borderColor,
                                        width: selected == accent ? 3 : 1,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // ── About ──────────────────────────────────────────────
                  _buildSectionLabel('ABOUT'),
                  const SizedBox(height: 10),
                  _buildInfoCard(
                    icon: Icons.info_outline_rounded,
                    title: 'RelayX v1.0.0',
                    subtitle: 'Emergency mesh SOS — no internet required',
                  ),
                  _buildInfoCard(
                    icon: Icons.security_rounded,
                    title: 'Data Privacy',
                    subtitle:
                        'Ed25519 signatures protect message integrity. SOS includes precise location; the backend stores active messages until expiry.',
                  ),
                  _buildInfoCard(
                    icon: Icons.hub_rounded,
                    title: 'Peer Network',
                    subtitle:
                        'Nearby discovers and connects automatically. Relays verify each origin signature without enrollment.',
                  ),

                  _buildDeviceIdentityCard(),
                  const SizedBox(height: 20),
                  _buildStatusSummary(),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceIdentityCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: ListTile(
        leading: Icon(Icons.fingerprint_rounded, color: AppTheme.textSecondary),
        title: const Text('Device Identity'),
        subtitle:
            const Text('View this device’s self-certifying public identity'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _showDeviceIdentity,
      ),
    );
  }

  Future<void> _showDeviceIdentity() async {
    final fingerprintFuture = widget.localKeyFingerprint?.call();
    final publicKeyFuture = widget.localPublicKeyBase64?.call();
    final identityFuture = fingerprintFuture == null
        ? null
        : Future.wait([fingerprintFuture, publicKeyFuture ?? Future.value('')]);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Device Identity'),
        content: identityFuture == null
            ? const Text('Local key fingerprint is unavailable.')
            : FutureBuilder<List<String>>(
                future: identityFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const SizedBox(
                      height: 48,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snapshot.hasError || !snapshot.hasData) {
                    return const Text('Local key fingerprint is unavailable.');
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                          'This public-key hash is the device Origin ID used in signed SOS packets.'),
                      const SizedBox(height: 10),
                      SelectableText(
                        snapshot.data![0],
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                      const SizedBox(height: 12),
                      if (publicKeyFuture != null) ...[
                        const Text(
                            'Origin ID and public key (included automatically in every SOS):'),
                        const SizedBox(height: 6),
                        SelectableText(
                            'Origin ID: ${widget.localOriginId ?? 'unavailable'}'),
                        const SizedBox(height: 6),
                        SelectableText(
                          'Public key (Base64): ${snapshot.data![1]}',
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ],
                      const SizedBox(height: 10),
                      const Text('Private key material is never displayed.'),
                    ],
                  );
                },
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // ── Back header ────────────────────────────────────────────────────────────
  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.borderColor)),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => Navigator.pop(context),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: AppTheme.textSecondary,
                size: 16,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Text(
            'SETTINGS',
            style: TextStyle(
              color: AppTheme.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String label) {
    return Text(
      label,
      style: TextStyle(
        color: AppTheme.textMuted,
        fontSize: 10,
        letterSpacing: 3,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildSectionNote(String text) {
    return Text(
      text,
      style: TextStyle(
        color: AppTheme.textMuted,
        fontSize: 11,
        letterSpacing: 0.3,
      ),
    );
  }

  // ── Permission toggle card ─────────────────────────────────────────────────
  Widget _buildToggleCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    String? badgeLabel,
    Color? badgeColor,
    Color? highlightColor,
    String? actionLabel,
    VoidCallback? onAction,
    String? permNote,
  }) {
    final activeColor = highlightColor ?? AppTheme.successGreen;
    final stateColor = value ? activeColor : AppTheme.sosRed;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: value
              ? AppTheme.borderColor
              : AppTheme.sosRed.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: stateColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: stateColor, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (badgeLabel != null) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: _buildBadge(
                                badgeLabel,
                                badgeColor ?? AppTheme.successGreen,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                value ? Icons.check_circle : Icons.error_outline,
                color: stateColor,
                size: 20,
              ),
            ],
          ),

          // Platform permission manifest note
          if (permNote != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.backgroundDark,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Text(
                permNote,
                style: TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 10,
                  letterSpacing: 0.3,
                  height: 1.6,
                  fontFamily: 'Courier',
                ),
              ),
            ),
          ],

          // Action button when permission is not granted
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 40,
              child: ElevatedButton(
                onPressed: onAction,
                style: ElevatedButton.styleFrom(
                  backgroundColor: highlightColor ?? AppTheme.sosRed,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  actionLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
        ),
      ),
    );
  }

  // ── Dual mesh active banner ────────────────────────────────────────────────
  Widget _buildInfoCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Row(
        children: [
          Icon(icon, color: AppTheme.textMuted, size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    )),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── System-wide readiness summary ──────────────────────────────────────────
  Widget _buildStatusSummary() {
    final String message;
    final Color color;
    final IconData icon;

    if (_canSendSos) {
      message =
          'Permissions granted. Peer connection is confirmed only when Home shows PEERS above 0.';
      color = AppTheme.warningOrange;
      icon = Icons.info_outline_rounded;
    } else {
      message = 'Grant Bluetooth, Nearby and location access to activate SOS.';
      color = AppTheme.sosRed;
      icon = Icons.error_outline_rounded;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
