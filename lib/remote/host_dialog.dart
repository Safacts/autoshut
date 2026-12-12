import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart';

class RemoteHostDialog extends StatefulWidget {
  const RemoteHostDialog({
    super.key,
    required this.initial,
    required this.enable,
    required this.disable,
    required this.reset,
  });

  final RemoteHost? initial;
  final Future<RemoteHost> Function() enable;
  final Future<void> Function() disable;
  final Future<void> Function() reset;

  @override
  State<RemoteHostDialog> createState() => _RemoteHostDialogState();
}

class _RemoteHostDialogState extends State<RemoteHostDialog> {
  late RemoteHost? _host = widget.initial;
  bool _busy = false;
  String? _feedback;

  Future<void> _toggle(bool enable) async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      if (enable) {
        _host = await widget.enable();
      } else {
        await widget.disable();
        _host = null;
      }
    } catch (_) {
      _feedback = enable
          ? 'Could not open the remote connection. Check whether AutoShut is already running.'
          : 'Could not close the remote connection.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await widget.reset();
      _feedback = 'Old pairing links have been revoked.';
    } catch (_) {
      _feedback = 'Could not revoke the pairing link.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Remote control'),
        content: SizedBox(
          width: 310,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow LAN control'),
                value: host != null,
                onChanged: _busy ? null : _toggle,
              ),
              if (host != null) ...[
                const SizedBox(height: 8),
                Text(
                  host.invite.name,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Share this link privately. Anyone with it can control this computer while remote control is on.',
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () async {
                          try {
                            await Clipboard.setData(
                              ClipboardData(text: host.invite.toString()),
                            );
                            if (mounted) {
                              setState(
                                () => _feedback = 'Pairing link copied.',
                              );
                            }
                          } catch (_) {
                            if (mounted) {
                              setState(
                                () => _feedback =
                                    'Could not copy the pairing link.',
                              );
                            }
                          }
                        },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy pairing link'),
                ),
              ] else ...[
                const Text(
                  'Turn this on to pair your Android phone. Keep AutoShut open to receive commands.',
                ),
                TextButton(
                  onPressed: _busy ? null : _reset,
                  child: const Text('Revoke previous pairing links'),
                ),
              ],
              if (_feedback case final message?) ...[
                const SizedBox(height: 8),
                Semantics(liveRegion: true, child: Text(message)),
              ],
            ],
          ),
        ),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
