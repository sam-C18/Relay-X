import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_theme.dart';

/// SOS button that activates its callback only after a continuous three-second
/// hold. Releasing early cancels and resets the countdown.
class SosButton extends StatefulWidget {
  final bool isEnabled;
  final bool isSending;
  final bool isSent;
  final VoidCallback? onPressed;
  final bool compact;

  const SosButton({
    super.key,
    required this.isEnabled,
    required this.isSending,
    this.isSent = false,
    this.onPressed,
    this.compact = false,
  });

  @override
  State<SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<SosButton> with TickerProviderStateMixin {
  static const _holdDuration = Duration(seconds: 3);

  late AnimationController _pulseController;
  late AnimationController _holdController;
  late Animation<double> _pulseAnimation;
  Timer? _holdTimer;
  Timer? _cancelMessageTimer;
  bool _isHolding = false;
  bool _hasTriggered = false;
  bool _showCancelledMessage = false;
  int? _activePointer;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: false);

    _pulseAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeOut),
    );
    _holdController = AnimationController(vsync: this, duration: _holdDuration);
  }

  @override
  void didUpdateWidget(covariant SosButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isEnabled && _isHolding) _cancelHold();
    if (oldWidget.isSending && !widget.isSending && _hasTriggered) {
      setState(() => _hasTriggered = false);
    }
  }

  @override
  void dispose() {
    _cancelMessageTimer?.cancel();
    _holdTimer?.cancel();
    _holdController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  void _startHold(PointerDownEvent event) {
    if (!widget.isEnabled || widget.isSending || _hasTriggered || _isHolding) {
      return;
    }
    _activePointer = event.pointer;
    unawaited(HapticFeedback.lightImpact());
    _cancelMessageTimer?.cancel();
    setState(() {
      _isHolding = true;
      _showCancelledMessage = false;
    });
    _holdController
      ..stop()
      ..value = 0
      ..forward();
    _holdTimer = Timer(_holdDuration, _completeHold);
  }

  void _releaseHold(PointerUpEvent event) {
    if (event.pointer == _activePointer) _cancelHold();
  }

  void _cancelHold() {
    if (!_isHolding || _hasTriggered) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdController
      ..stop()
      ..value = 0;
    setState(() {
      _isHolding = false;
      _showCancelledMessage = true;
      _activePointer = null;
    });
    _cancelMessageTimer?.cancel();
    _cancelMessageTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _showCancelledMessage = false);
    });
  }

  void _completeHold() {
    if (!_isHolding || _hasTriggered) return;
    _holdTimer = null;
    _holdController
      ..stop()
      ..value = 1;
    setState(() {
      _isHolding = false;
      _hasTriggered = true;
      _activePointer = null;
    });
    unawaited(HapticFeedback.heavyImpact());
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = widget.isSent
        ? AppTheme.successGreen
        : (widget.isEnabled ? AppTheme.sosRed : AppTheme.disabledGrey);
    final glowColor = widget.isSent
        ? AppTheme.successGreen
        : (widget.isEnabled ? AppTheme.sosRed : AppTheme.disabledGrey);
    final isActivating = widget.isSending || _hasTriggered;

    final outerSize = widget.compact ? 196.0 : 220.0;
    final buttonSize = widget.compact ? 140.0 : 160.0;
    final ringSize = widget.compact ? 176.0 : 198.0;
    return SizedBox(
      width: outerSize,
      height: outerSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // ── Pulsing rings (only when enabled) ──────────────────────────
          if (widget.isEnabled) ...[
            AnimatedBuilder(
              animation: _pulseAnimation,
              builder: (context, child) {
                return _PulseRing(
                  scale: 1.0 + _pulseAnimation.value * 0.45,
                  opacity: (1.0 - _pulseAnimation.value) * 0.25,
                  color: glowColor,
                  size: 180,
                );
              },
            ),
            AnimatedBuilder(
              animation: _pulseAnimation,
              builder: (context, child) {
                // Offset the second ring by half a cycle
                final offset = (_pulseAnimation.value + 0.4) % 1.0;
                return _PulseRing(
                  scale: 1.0 + offset * 0.45,
                  opacity: (1.0 - offset) * 0.18,
                  color: glowColor,
                  size: 180,
                );
              },
            ),
          ],

          if (_isHolding)
            SizedBox(
              width: ringSize,
              height: ringSize,
              child: AnimatedBuilder(
                animation: _holdController,
                builder: (context, child) => CircularProgressIndicator(
                  value: _holdController.value,
                  strokeWidth: 3,
                  color: AppTheme.successGreen,
                  backgroundColor: AppTheme.textMuted.withValues(alpha: 0.25),
                ),
              ),
            ),

          // ── Main button ─────────────────────────────────────────────────
          Semantics(
            button: true,
            enabled: widget.isEnabled && !isActivating,
            label: 'SOS emergency signal',
            hint: 'Press and hold continuously for three seconds to send.',
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown:
                  widget.isEnabled && !isActivating && !widget.isSent
                      ? _startHold
                      : null,
              onPointerUp: _releaseHold,
              onPointerCancel: (_) => _cancelHold(),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: buttonSize,
                height: buttonSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: activeColor,
                  boxShadow: widget.isEnabled
                      ? [
                          BoxShadow(
                            color: glowColor.withValues(alpha: 0.5),
                            blurRadius: 30,
                            spreadRadius: 4,
                          ),
                          BoxShadow(
                            color: glowColor.withValues(alpha: 0.2),
                            blurRadius: 60,
                            spreadRadius: 10,
                          ),
                        ]
                      : [],
                ),
                child: Center(
                  child: widget.isSent
                      ? Icon(
                          Icons.check_rounded,
                          color: Colors.white,
                          size: widget.compact ? 56 : 64,
                        )
                      : isActivating
                          ? const CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            )
                          : AnimatedBuilder(
                          animation: _holdController,
                          builder: (context, child) => Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _isHolding
                                    ? '${(_holdDuration.inMilliseconds * (1 - _holdController.value) / 1000).toStringAsFixed(1)}s'
                                    : 'SOS',
                                style: TextStyle(
                                  color: Colors.white.withValues(
                                      alpha: widget.isEnabled ? 1.0 : 0.4),
                                  fontSize: widget.compact
                                      ? (_isHolding ? 28 : 34)
                                      : (_isHolding ? 34 : 42),
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: _isHolding ? 1 : 6,
                                  height: 1.0,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                              const SizedBox(height: 2),
                              Container(
                                width: 40,
                                height: 1.5,
                                color: Colors.white.withValues(
                                    alpha: widget.isEnabled ? 0.4 : 0.15),
                              ),
                              const SizedBox(height: 6),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _showCancelledMessage
                                      ? 'CANCELLED / 3.0s'
                                      : _isHolding
                                          ? 'KEEP HOLDING'
                                          : 'HOLD 3 SECONDS',
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: Colors.white.withValues(
                                        alpha: widget.isEnabled ? 0.6 : 0.25),
                                    fontSize: widget.compact ? 8 : 10,
                                    letterSpacing: widget.compact ? 1.5 : 3,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A single expanding ring used for the pulse animation
class _PulseRing extends StatelessWidget {
  final double scale;
  final double opacity;
  final Color color;
  final double size;

  const _PulseRing({
    required this.scale,
    required this.opacity,
    required this.color,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return Transform.scale(
      scale: scale,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: color.withValues(alpha: opacity),
            width: 2,
          ),
        ),
      ),
    );
  }
}
