import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote/controller.dart';
import 'remote/host_dialog.dart';
import 'remote/remote.dart';

void main() => runApp(const AutoShutApp());

const _desktop = MethodChannel('autoshut/desktop');
const _demo = kIsWeb && bool.fromEnvironment('AUTOSHUT_DEMO');
const _warning = Duration(seconds: 5);
const _remoteWarning = Duration(seconds: 10);
const _remoteCredential = 'remote_host_v1';

class AutoShutApp extends StatelessWidget {
  const AutoShutApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AutoShut',
      debugShowCheckedModeBanner: false,
      theme: _utilityTheme(Brightness.light),
      darkTheme: _utilityTheme(Brightness.dark),
      home: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? const ControllerPage()
          : const HomePage(),
    );
  }
}

ThemeData _utilityTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF354FAD),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFBAC7FF) : const Color(0xFF354FAD),
        onPrimary: dark ? const Color(0xFF172D72) : Colors.white,
        surface: dark ? const Color(0xFF202228) : const Color(0xFFFDFDFE),
        surfaceContainer: dark
            ? const Color(0xFF292C33)
            : const Color(0xFFF3F4F7),
        surfaceContainerHigh: dark
            ? const Color(0xFF353841)
            : const Color(0xFFE7E9EF),
        onSurface: dark ? const Color(0xFFF0F1F5) : const Color(0xFF20232C),
        onSurfaceVariant: dark
            ? const Color(0xFFB7BDCC)
            : const Color(0xFF565F70),
        outline: dark ? const Color(0xFF8A919F) : const Color(0xFF777F8D),
        outlineVariant: dark
            ? const Color(0xFF40444E)
            : const Color(0xFFDADEE6),
        tertiary: dark ? const Color(0xFFFFBD89) : const Color(0xFF8D3A12),
        tertiaryContainer: dark
            ? const Color(0xFF332723)
            : const Color(0xFFFFF4E9),
        error: dark ? const Color(0xFFFFB4AA) : const Color(0xFFA32525),
      );
  const buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(6)),
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: _demo ? scheme.surfaceContainer : scheme.surface,
    dialogTheme: const DialogThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(0, 40),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(0, 40),
      ),
    ),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.createStopwatch = Stopwatch.new});

  final Stopwatch Function() createStopwatch;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final _armedTime = widget.createStopwatch();
  final _demoIdle = Stopwatch();
  SharedPreferences? _preferences;
  Timer? _poll;
  Duration? _previousPoll;
  Duration? _shutdownAt;
  int? _previousIdle;
  int? _remainingSeconds;
  int _idleSeconds = 0;
  int _limit = 30;
  int _session = 0;
  bool _armed = false;
  bool _remoteCountdown = false;
  bool _settingsOpen = false;
  bool _remoteDialogOpen = false;

  bool get _handlingLocalInput =>
      _settingsOpen || _remoteDialogOpen || _preparing || _requestingShutdown;
  RemoteHost? _remoteHost;
  bool _preparing = false;
  bool _requestingShutdown = false;
  String? _message;

  bool get _supported =>
      _demo ||
      (!kIsWeb &&
          const {
            TargetPlatform.windows,
            TargetPlatform.macOS,
            TargetPlatform.linux,
          }.contains(defaultTargetPlatform));

  @override
  void initState() {
    super.initState();
    if (_demo) {
      _demoIdle.start();
      HardwareKeyboard.instance.addHandler(_onDemoKey);
    }
    if (_supported) unawaited(_loadSettings());
  }

  bool _onDemoKey(KeyEvent event) {
    _demoIdle.reset();
    return false;
  }

  Future<void> _loadSettings() async {
    setState(() => _message = null);
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.get('idle_limit');
      if (!mounted) return;
      setState(() {
        _preferences = preferences;
        _limit = saved is int && saved >= 1 && saved <= 3599 ? saved : 30;
        _message = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not load settings.');
      }
    }
  }

  Future<void> _start({
    bool remoteCountdown = false,
    RemoteHost? source,
  }) async {
    final session = ++_session;
    if (!_demo && defaultTargetPlatform == TargetPlatform.macOS) {
      setState(() {
        _preparing = true;
        _message = null;
      });
      try {
        await _desktop.invokeMethod<void>('prepareMonitoring');
      } catch (error) {
        if (!_isCurrent(session)) return;
        setState(() {
          _preparing = false;
          _message = error is PlatformException
              ? error.message ?? 'macOS could not authorize shutdown.'
              : 'macOS could not authorize shutdown.';
        });
        return;
      }
      if (!_isCurrent(session)) return;
      if (source != null && source != _remoteHost) {
        setState(() => _preparing = false);
        return;
      }
    }
    _armedTime
      ..reset()
      ..start();
    setState(() {
      _preparing = false;
      _armed = true;
      _remoteCountdown = remoteCountdown;
      _remainingSeconds = remoteCountdown ? _remoteWarning.inSeconds : null;
      _idleSeconds = 0;
      _message = null;
    });
    unawaited(_sample(session));
  }

  void _stop({String? message}) {
    ++_session;
    _poll?.cancel();
    _armedTime.stop();
    setState(() {
      _armed = false;
      _remoteCountdown = false;
      _idleSeconds = 0;
      _requestingShutdown = false;
      _previousPoll = null;
      _previousIdle = null;
      _shutdownAt = null;
      _remainingSeconds = null;
      _message = message;
    });
  }

  bool _isCurrent(int session) => mounted && session == _session;

  Future<void> _sample(int session) async {
    try {
      final idleMilliseconds = _demo
          ? _demoIdle.elapsedMilliseconds
          : await _desktop.invokeMethod<int>('idleMilliseconds');
      if (!_isCurrent(session)) return;
      if (idleMilliseconds == null || idleMilliseconds < 0) {
        throw StateError('Invalid idle time');
      }

      final elapsed = _armedTime.elapsed;
      final idle = Duration(
        milliseconds: math.min(idleMilliseconds, elapsed.inMilliseconds),
      );
      final warning = _remoteCountdown ? _remoteWarning : _warning;
      final limit = _remoteCountdown
          ? _remoteWarning
          : Duration(seconds: _limit);
      final previousPoll = _previousPoll;
      final previousIdle = _previousIdle;
      final activityResumed =
          previousIdle != null && idleMilliseconds < previousIdle;
      final interrupted =
          previousPoll != null &&
          elapsed - previousPoll > const Duration(seconds: 2);
      final inputSinceRemoteRequest =
          idleMilliseconds + 300 < elapsed.inMilliseconds;
      if (_remoteCountdown &&
          (activityResumed || inputSinceRemoteRequest || interrupted)) {
        _stop(message: 'Remote shutdown cancelled.');
        return;
      }
      final previousShutdownAt = _shutdownAt;
      if (activityResumed || interrupted) _shutdownAt = null;
      _previousPoll = elapsed;
      _previousIdle = idleMilliseconds;

      final untilLimit = limit - idle;
      final warningThreshold = _remoteCountdown
          ? Duration.zero
          : limit > warning
          ? limit - warning
          : limit;
      if (idle < warningThreshold || activityResumed) {
        _shutdownAt = null;
      } else {
        _shutdownAt ??= elapsed + warning;
      }

      final shutdownAt = _shutdownAt;
      // Bring the cancellable warning to the foreground even when AutoShut
      // was minimized. Fail closed if the OS refuses to show the warning.
      if (shutdownAt != null && !_demo) {
        if (_settingsOpen || _remoteDialogOpen) {
          _stop(message: 'Shutdown cancelled: a settings dialog is open.');
          return;
        }
        final previousWarning = previousShutdownAt == shutdownAt;
        if (!previousWarning) {
          await _desktop.invokeMethod<void>('presentShutdownWarning');
          if (!_isCurrent(session)) return;
        } else {
          final visible = await _desktop.invokeMethod<bool>(
            'isShutdownWarningVisible',
          );
          if (!_isCurrent(session)) return;
          if (visible != true) {
            _stop(
              message:
                  'Shutdown cancelled: the warning could not stay visible.',
            );
            return;
          }
        }
      }
      final untilShutdown = shutdownAt == null
          ? null
          : Duration(
              milliseconds: math.max(
                untilLimit.inMilliseconds,
                (shutdownAt - elapsed).inMilliseconds,
              ),
            );
      setState(() {
        _idleSeconds = idle.inSeconds;
        _remainingSeconds = untilShutdown == null
            ? null
            : math.max(0, (untilShutdown.inMilliseconds / 1000).ceil());
      });

      if (untilShutdown != null && untilShutdown <= Duration.zero) {
        setState(() => _requestingShutdown = true);
        final accepted = _demo
            ? true
            : await _desktop.invokeMethod<bool>(
                'shutdownIfStillIdle',
                idleMilliseconds,
              );
        if (!_isCurrent(session)) return;
        if (accepted == true) {
          _stop(
            message: _demo
                ? 'Demo complete. A desktop shutdown would now be requested.'
                : 'The system accepted the shutdown request.',
          );
          return;
        }
        if (_remoteCountdown) {
          _stop(message: 'Remote shutdown cancelled.');
          return;
        }
        setState(() {
          _requestingShutdown = false;
          _shutdownAt = null;
          _remainingSeconds = null;
        });
      }
      _poll = Timer(const Duration(seconds: 1), () => _sample(session));
    } catch (error) {
      if (!_isCurrent(session)) return;
      _stop(
        message: error is PlatformException && error.message != null
            ? error.message
            : _requestingShutdown
            ? 'The system could not shut down. Check your account permissions.'
            : 'Could not read system idle time. Monitoring stopped.',
      );
    }
  }

  Future<void> _settings() async {
    final preferences = _preferences!;
    _settingsOpen = true;
    try {
      final limit = await showDialog<int>(
        context: context,
        builder: (_) =>
            _IdleLimitDialog(limit: _limit, preferences: preferences),
      );
      if (mounted && limit != null) setState(() => _limit = limit);
    } finally {
      _settingsOpen = false;
    }
  }

  Future<RemoteHost> _enableRemote() async {
    final prefs = _preferences!;
    final previous = prefs.getString(_remoteCredential);
    final addresses = await localAddresses();
    final rawName = localDeviceName().trim();
    final name = rawName.isEmpty
        ? 'AutoShut'
        : rawName.substring(0, math.min(80, rawName.length));
    final saved = previous == null ? null : RemoteInvite.parse(previous);
    final invite = RemoteInvite(
      saved?.id ?? randomToken(16),
      name,
      saved?.key ?? randomToken(32),
      addresses,
    );
    if (!await prefs.setString(_remoteCredential, invite.toString())) {
      throw StateError('Could not store pairing credentials.');
    }
    final host = await openRemoteHost(invite, _handleRemote);
    if (!mounted) {
      await host.close();
      throw StateError('AutoShut closed.');
    }
    setState(() => _remoteHost = host);
    return host;
  }

  Future<void> _disableRemote() async {
    final host = _remoteHost;
    setState(() => _remoteHost = null);
    if (_remoteCountdown && !_requestingShutdown) {
      _stop(message: 'Remote shutdown cancelled.');
    }
    await host?.close();
  }

  Future<void> _resetRemote() async {
    if (!await _preferences!.remove(_remoteCredential)) {
      throw StateError('Could not remove pairing credentials.');
    }
  }

  Future<Map<String, Object?>> _handleRemote(RemoteCommand command) async {
    String? error;
    final source = _remoteHost;
    if (!mounted || source == null) {
      return {'error': 'Remote control is off.'};
    }
    if (command != RemoteCommand.status) {
      if (_handlingLocalInput) {
        error = 'This computer is busy. Try again when it is ready.';
      } else {
        switch (command) {
          case RemoteCommand.status:
            break;
          case RemoteCommand.stop:
            if (_armed) {
              _stop(message: 'Monitoring stopped by the remote controller.');
            }
          case RemoteCommand.start:
            if (!_armed) await _start(source: source);
          case RemoteCommand.shutdown:
            if (_armed) {
              error = 'Stop monitoring before requesting a remote shutdown.';
            } else {
              await _start(remoteCountdown: true, source: source);
            }
        }
        if (command != RemoteCommand.stop && !_armed) {
          error ??= _message ?? 'Monitoring did not start.';
        }
      }
    }
    return {
      'armed': _armed,
      'busy': _handlingLocalInput,
      'idle': _idleSeconds,
      'remaining': _remainingSeconds,
      if (error != null) 'error': error,
    };
  }

  Future<void> _showRemote() async {
    _remoteDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => RemoteHostDialog(
          initial: _remoteHost,
          enable: _enableRemote,
          disable: _disableRemote,
          reset: _resetRemote,
        ),
      );
    } finally {
      _remoteDialogOpen = false;
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _armedTime.stop();
    if (_demo) HardwareKeyboard.instance.removeHandler(_onDemoKey);
    unawaited(_remoteHost?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _demo ? (_) => _demoIdle.reset() : null,
      onPointerHover: _demo ? (_) => _demoIdle.reset() : null,
      onPointerMove: _demo ? (_) => _demoIdle.reset() : null,
      onPointerSignal: _demo ? (_) => _demoIdle.reset() : null,
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const padding = EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 20,
              );
              final colors = Theme.of(context).colorScheme;
              final content = _buildUtility(context);
              return SingleChildScrollView(
                padding: padding,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(
                      0,
                      constraints.maxHeight - padding.vertical,
                    ),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 500),
                      child: _demo
                          ? Material(
                              color: colors.surface,
                              elevation: 2,
                              shadowColor: Colors.black.withValues(alpha: 0.20),
                              shape: RoundedRectangleBorder(
                                side: BorderSide(color: colors.outlineVariant),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: content,
                            )
                          : content,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildUtility(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasPreferences = _preferences != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: !_demo && hasPreferences
              ? const EdgeInsets.symmetric(horizontal: 24)
              : const EdgeInsets.fromLTRB(24, 14, 24, 14),
          child: Row(
            children: [
              Icon(Icons.power_settings_new, size: 18, color: colors.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _demo ? 'AutoShut' : 'Idle shutdown',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!_demo && hasPreferences)
                TextButton.icon(
                  onPressed: _remainingSeconds == null ? _showRemote : null,
                  icon: Icon(
                    _remoteHost == null ? Icons.link_off : Icons.link,
                    size: 16,
                  ),
                  label: const Text('Remote'),
                ),
            ],
          ),
        ),
        const Divider(),
        if (!_supported)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('AutoShut requires Windows, macOS, or Linux.'),
          )
        else if (!hasPreferences && _message == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (hasPreferences) ...[
          _buildReadout(context),
          const Divider(),
          _buildIdleLimit(context),
        ],
        if (_message case final message?) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
            child: Semantics(
              liveRegion: true,
              child: Text(message, style: theme.textTheme.bodyMedium),
            ),
          ),
        ],
        if (hasPreferences || (_supported && _message != null)) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
            child: Wrap(
              alignment: _demo ? WrapAlignment.spaceBetween : WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                if (_demo)
                  Text(
                    'Shutdown is simulated',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (hasPreferences)
                  if (_armed)
                    OutlinedButton(
                      onPressed: _requestingShutdown ? null : () => _stop(),
                      child: const Text('Stop monitoring'),
                    )
                  else
                    FilledButton(
                      onPressed: _preparing ? null : _start,
                      child: Text(
                        _preparing
                            ? 'Checking permissions…'
                            : 'Start monitoring',
                      ),
                    )
                else
                  OutlinedButton(
                    onPressed: _loadSettings,
                    child: const Text('Retry loading settings'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildReadout(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final remaining = _remainingSeconds;
    final countingDown = remaining != null;
    final seconds = remaining ?? _idleSeconds;
    final minutesText = (seconds ~/ 60).toString().padLeft(2, '0');
    final secondsText = (seconds % 60).toString().padLeft(2, '0');
    final label = countingDown ? 'Shutting down in' : 'Idle time';
    final color = countingDown ? colors.tertiary : colors.onSurface;
    final status = _requestingShutdown
        ? 'Requesting shutdown…'
        : countingDown
        ? 'Move the mouse or press a key to cancel.'
        : _armed
        ? 'Monitoring is active'
        : 'Monitoring is off';
    final progress = countingDown
        ? (remaining / (_remoteCountdown ? _remoteWarning : _warning).inSeconds)
              .clamp(0.0, 1.0)
        : (_idleSeconds / _limit).clamp(0.0, 1.0);

    return ColoredBox(
      color: countingDown ? colors.tertiaryContainer : colors.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              label: countingDown
                  ? 'Shutting down in $seconds seconds'
                  : 'Idle time, $seconds seconds',
              liveRegion: countingDown,
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: countingDown ? color : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$minutesText:$secondsText',
                    style: theme.textTheme.displayLarge?.copyWith(
                      color: color,
                      letterSpacing: -2.5,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox.square(
                  dimension: 7,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: countingDown
                          ? color
                          : _armed
                          ? colors.primary
                          : colors.outline,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: countingDown ? color : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 3,
              child: _armed
                  ? ExcludeSemantics(
                      child: LinearProgressIndicator(
                        value: progress,
                        borderRadius: BorderRadius.circular(1.5),
                        stopIndicatorRadius: 0,
                        trackGap: 0,
                        color: countingDown ? color : colors.primary,
                        backgroundColor: countingDown
                            ? color.withValues(alpha: 0.17)
                            : colors.surfaceContainerHigh,
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIdleLimit(BuildContext context) {
    final theme = Theme.of(context);
    final minutes = _limit ~/ 60;
    final seconds = _limit % 60;
    final limit = [
      if (minutes > 0) '$minutes min',
      if (seconds > 0) '$seconds sec',
    ].join(' ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 5, 18, 5),
      child: Row(
        children: [
          Expanded(
            child: Text('Idle limit', style: theme.textTheme.bodyMedium),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              limit,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 5),
          Tooltip(
            message: 'Change idle limit',
            child: TextButton(
              onPressed: _armed || _preparing ? null : _settings,
              child: const Text('Edit'),
            ),
          ),
        ],
      ),
    );
  }
}

class _IdleLimitDialog extends StatefulWidget {
  const _IdleLimitDialog({required this.limit, required this.preferences});

  final int limit;
  final SharedPreferences preferences;

  @override
  State<_IdleLimitDialog> createState() => _IdleLimitDialogState();
}

class _IdleLimitDialogState extends State<_IdleLimitDialog> {
  late String _minutes = (widget.limit ~/ 60).toString();
  late String _seconds = (widget.limit % 60).toString();
  bool _saving = false;
  bool _saveFailed = false;

  Future<void> _save(int limit) async {
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      if (!await widget.preferences.setInt('idle_limit', limit)) {
        throw StateError('Failed saving idle limit');
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
      return;
    }
    if (mounted) Navigator.of(context).pop(limit);
  }

  int get _minuteCount => int.tryParse(_minutes) ?? 0;
  int get _secondCount => int.tryParse(_seconds) ?? 0;
  int get _limit => _minuteCount * 60 + _secondCount;
  bool get _valid => _minuteCount < 60 && _secondCount < 60 && _limit > 0;

  void _submit() {
    if (!_saving && _valid) unawaited(_save(_limit));
  }

  Widget _durationField({
    required String label,
    required String value,
    required TextInputAction action,
    required ValueChanged<String> onChanged,
  }) {
    return TextFormField(
      initialValue: value,
      enabled: !_saving,
      decoration: InputDecoration(labelText: label, hintText: '0'),
      keyboardType: TextInputType.number,
      textInputAction: action,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(2),
      ],
      onChanged: onChanged,
      onFieldSubmitted: action == TextInputAction.done
          ? (_) => _submit()
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _minuteCount > 59 || _secondCount > 59
        ? 'Enter a value from 0 to 59 in each field.'
        : _limit == 0
        ? 'Choose at least one second.'
        : _saveFailed
        ? 'Could not save the idle limit.'
        : null;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Set idle limit'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
        insetPadding: const EdgeInsets.all(20),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _durationField(
                    label: 'Minutes',
                    value: _minutes,
                    action: TextInputAction.next,
                    onChanged: (value) => setState(() => _minutes = value),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _durationField(
                    label: 'Seconds',
                    value: _seconds,
                    action: TextInputAction.done,
                    onChanged: (value) => setState(() => _seconds = value),
                  ),
                ),
              ],
            ),
            if (error != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving || !_valid ? null : _submit,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
