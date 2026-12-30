import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart';

class LocalBrowserDialog extends StatefulWidget {
  const LocalBrowserDialog({
    super.key,
    required this.initial,
    required this.enable,
    required this.disable,
  });

  final LocalBrowserControl? initial;
  final Future<LocalBrowserControl> Function() enable;
  final Future<void> Function() disable;

  @override
  State<LocalBrowserDialog> createState() => _LocalBrowserDialogState();
}

class _LocalBrowserDialogState extends State<LocalBrowserDialog> {
  late LocalBrowserControl? _control = widget.initial;
  bool _busy = false;
  String? _message;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _control != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _toggle(bool enabled) async {
    setState(() { _busy = true; _message = null; });
    try {
      if (enabled) {
        _control = await widget.enable();
      } else {
        await widget.disable();
        _control = null;
      }
    } catch (_) {
      _message = 'Could not change local browser access.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text, String feedback) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _message = feedback);
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not copy.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final control = _control;
    final code = control?.pairingCode;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Local browser configuration'),
        scrollable: true,
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow local browser'),
                subtitle: const Text('This computer only · not phone or LAN'),
                value: control != null,
                onChanged: _busy ? null : _toggle,
              ),
              const Text('The local browser may view status, save idle or schedule settings, and stop monitoring. It cannot start monitoring or shut down. Access expires and is revoked when disabled or AutoShut closes.'),
              if (control != null) ...[
                const SizedBox(height: 12),
                SelectableText(control.address.toString()),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _copy(control.address.toString(), 'Local browser address copied.'),
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy address'),
                ),
                const SizedBox(height: 8),
                Text(control.paired ? 'Browser paired' : code == null ? 'Pairing code expired' : 'One-time pairing code (2 minutes)'),
                if (code != null) ...[
                  SelectableText(code),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _copy(code, 'Temporary code copied. Clear the clipboard after pairing.'),
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy code'),
                  ),
                ],
                TextButton(
                  onPressed: _busy ? null : () {
                    try {
                      control.issuePairingCode();
                      setState(() => _message = 'New code issued; previous browser access revoked.');
                    } catch (_) {
                      setState(() => _message = 'Could not issue a new code.');
                    }
                  },
                  child: const Text('Revoke and issue new code'),
                ),
                const Text('Open the address in a browser on this same computer. Pair with the code, then close this dialog to configure settings.'),
              ],
              if (_message case final message?) ...[
                const SizedBox(height: 8),
                Semantics(liveRegion: true, child: Text(message)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Done')),
        ],
      ),
    );
  }
}
