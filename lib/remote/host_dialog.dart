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
    required this.revoke,
  });

  final RemoteHost? initial;
  final Future<RemoteHost> Function() enable;
  final Future<void> Function() disable;
  final Future<void> Function() reset;
  final void Function(String) revoke;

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

  Future<void> _copy(RemoteCredential credential) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: credential.invite.toString()),
      );
      if (mounted) {
        setState(() => _feedback = 'Pairing link copied. Share it privately.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _feedback = 'Could not copy the pairing link.');
      }
    }
  }

  Future<void> _addController(RemoteHost host) async {
    final label = await showDialog<String>(
      context: context,
      builder: (_) => const _ApproveControllerDialog(),
    );
    if (!mounted || label == null || host != _host) return;
    try {
      host.addCredential(label);
      setState(() => _feedback = 'Controller approved. Copy its private link.');
    } catch (_) {
      setState(() => _feedback = 'Could not approve this controller.');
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
                  'Approve a separate pairing link for each controller. Links are private, revocable, and expire when LAN control is disabled or AutoShut closes.',
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: _busy || host.credentials.length >= 20
                      ? null
                      : () => _addController(host),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Approve new controller'),
                ),
                for (final credential in host.credentials)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(credential.label),
                    subtitle: const Text('Private session credential'),
                    trailing: Wrap(
                      spacing: 4,
                      children: [
                        IconButton(
                          tooltip: 'Copy ${credential.label} pairing link',
                          onPressed: _busy ? null : () => _copy(credential),
                          icon: const Icon(Icons.copy, size: 18),
                        ),
                        IconButton(
                          tooltip: 'Revoke ${credential.label}',
                          onPressed: _busy
                              ? null
                              : () {
                                  widget.revoke(credential.invite.id);
                                  setState(
                                    () => _feedback = 'Controller revoked.',
                                  );
                                },
                          icon: const Icon(Icons.link_off, size: 18),
                        ),
                      ],
                    ),
                  ),
              ] else ...[
                const Text(
                  'Turn this on to pair your Android phone. Keep AutoShut open to receive commands. Disabling or closing revokes every session credential.',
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

class _ApproveControllerDialog extends StatefulWidget {
  const _ApproveControllerDialog();
  @override
  State<_ApproveControllerDialog> createState() =>
      _ApproveControllerDialogState();
}

class _ApproveControllerDialogState extends State<_ApproveControllerDialog> {
  String _label = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Approve a trusted controller'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Anyone receiving this private link can request monitoring or a shutdown warning from this computer until you revoke the credential. Only share it with a trusted device.',
        ),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(labelText: 'Controller name'),
          maxLength: 48,
          onChanged: (value) => setState(() => _label = value.trim()),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _label.isEmpty ? null : () => Navigator.pop(context, _label),
        child: const Text('Approve'),
      ),
    ],
  );
}
