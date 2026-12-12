import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote.dart';

class ControllerPage extends StatefulWidget {
  const ControllerPage({super.key});

  @override
  State<ControllerPage> createState() => _ControllerPageState();
}

class _ControllerPageState extends State<ControllerPage> {
  final _devices = <String, RemoteInvite>{};
  final _addresses = <String, String>{};
  final _status = <String, Map<String, Object?>>{};
  final _busy = <String>{};
  final _epochs = <String, int>{};
  SharedPreferences? _preferences;
  Timer? _timer;
  bool _refreshing = false;
  bool _saving = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _preferences = prefs;
        _loadError = null;
        for (final value
            in prefs.getStringList('paired_desktops_v1') ?? <String>[]) {
          try {
            final invite = RemoteInvite.parse(value);
            _devices[invite.id] = invite;
          } on FormatException {
            // An invalid saved invitation cannot be used.
          }
        }
      });
      unawaited(_refresh());
      _timer = Timer.periodic(const Duration(seconds: 2), (timer) {
        if (timer.tick % 4 == 0 ||
            _status.values.any((state) => state['remaining'] is int)) {
          unawaited(_refresh());
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = 'Could not load paired computers.');
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing || _devices.isEmpty || !mounted) return;
    setState(() => _refreshing = true);
    try {
      Map<String, String> found;
      try {
        found = await discoverHosts();
      } catch (_) {
        found = {};
      }
      if (!mounted) return;
      await Future.wait(
        _devices.values.toList().map((device) async {
          if (_busy.contains(device.id)) return;
          final epoch = _epochs[device.id] ?? 0;
          bool current() =>
              mounted &&
              _devices[device.id] == device &&
              !_busy.contains(device.id) &&
              (_epochs[device.id] ?? 0) == epoch;
          final candidates = <String>{
            if (found[device.id] case final address?) address,
            if (_addresses[device.id] case final last?) last,
            ...device.addresses,
          };
          for (final address in candidates.take(4)) {
            try {
              final state = await sendCommand(
                device,
                address,
                RemoteCommand.status,
              ).timeout(const Duration(seconds: 3));
              if (!current()) return;
              setState(() {
                _status[device.id] = state;
                _addresses[device.id] = address;
              });
              return;
            } catch (_) {
              // Try the next advertised or last known address.
            }
          }
          if (current()) {
            setState(() => _status.remove(device.id));
          }
        }),
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<bool> _save(Iterable<RemoteInvite> devices) =>
      _preferences!.setStringList(
        'paired_desktops_v1',
        devices.map((device) => device.toString()).toList(),
      );

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pair() async {
    if (_saving) return;
    final invite = await showDialog<RemoteInvite>(
      context: context,
      builder: (_) => const _PairDialog(),
    );
    if (!mounted || invite == null) return;
    if (_devices.length >= 20 && !_devices.containsKey(invite.id)) {
      _message('The controller can hold up to 20 computers.');
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = {..._devices, invite.id: invite};
      if (!await _save(updated.values)) throw StateError('Pairing save failed');
      if (!mounted) return;
      setState(() {
        _devices[invite.id] = invite;
        _status.remove(invite.id);
      });
      unawaited(_refresh());
    } catch (_) {
      if (mounted) _message('Could not save this computer.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _forget(RemoteInvite device) async {
    if (_saving || _busy.contains(device.id)) return;
    setState(() => _saving = true);
    try {
      if (!await _save(_devices.values.where((item) => item.id != device.id))) {
        throw StateError('Could not save');
      }
      if (!mounted) return;
      setState(() {
        _devices.remove(device.id);
        _status.remove(device.id);
        _addresses.remove(device.id);
        _epochs.remove(device.id);
      });
    } catch (_) {
      if (mounted) _message('Could not remove this computer.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _command(RemoteInvite device, RemoteCommand command) async {
    if (_busy.contains(device.id) || !_status.containsKey(device.id)) return;
    if (command == RemoteCommand.shutdown) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Shut down ${device.name}?'),
          content: const Text(
            'The computer will show a 10-second countdown. Local keyboard or mouse activity cancels it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Start countdown'),
            ),
          ],
        ),
      );
      if (!mounted ||
          approved != true ||
          _devices[device.id] != device ||
          _busy.contains(device.id) ||
          !_status.containsKey(device.id)) {
        return;
      }
    }
    setState(() {
      _epochs.update(device.id, (epoch) => epoch + 1, ifAbsent: () => 1);
      _busy.add(device.id);
    });
    try {
      final state = await sendCommand(device, _addresses[device.id]!, command);
      if (!mounted || _devices[device.id] != device) return;
      setState(() => _status[device.id] = state);
      if (state['error'] case final String error) _message(error);
    } catch (_) {
      if (!mounted) return;
      setState(() => _status.remove(device.id));
      _message(
        'Could not confirm the command. Check the computer before retrying.',
      );
    } finally {
      if (mounted) setState(() => _busy.remove(device.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('AutoShut Remote'),
        actions: [
          IconButton(
            tooltip: 'Refresh connections',
            onPressed: _refreshing ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Pair computer',
            onPressed: _preferences == null || _saving ? null : _pair,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: SafeArea(
        child: _loadError != null
            ? Center(
                child: TextButton(
                  onPressed: _load,
                  child: const Text('Retry loading computers'),
                ),
              )
            : _preferences == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.phone_android),
                      title: Text(
                        'This phone',
                        style: theme.textTheme.titleMedium,
                      ),
                      subtitle: const Text('Local network controller'),
                    ),
                    if (_refreshing)
                      const LinearProgressIndicator(minHeight: 2)
                    else
                      const Divider(),
                    if (_devices.isEmpty) ...[
                      const SizedBox(height: 20),
                      const Text(
                        'Open Remote on a computer and copy its pairing link.',
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton(
                          onPressed: _saving ? null : _pair,
                          child: const Text('Pair computer'),
                        ),
                      ),
                    ],
                    for (final device in _devices.values) _deviceRow(device),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _deviceRow(RemoteInvite device) {
    final state = _status[device.id];
    final online = state != null;
    final working = _busy.contains(device.id);
    final armed = state?['armed'] == true;
    final ready = state?['busy'] != true;
    final remaining = state?['remaining'];
    final subtitle = !online
        ? 'Offline · waiting for connection'
        : remaining is int
        ? 'Shutdown countdown · ${remaining}s'
        : armed
        ? 'Monitoring · ${state['idle']}s idle'
        : 'Connected · monitoring off';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 18, right: 8),
          child: Icon(
            online ? Icons.subdirectory_arrow_right : Icons.link_off,
            size: 19,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(device.name),
                subtitle: Text(subtitle),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Computer options',
                  onSelected: (_) => unawaited(_forget(device)),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'forget',
                      enabled: !working,
                      child: const Text('Forget computer'),
                    ),
                  ],
                ),
              ),
              if (online)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: working || !ready
                          ? null
                          : () => _command(
                              device,
                              armed ? RemoteCommand.stop : RemoteCommand.start,
                            ),
                      child: Text(
                        armed ? 'Stop monitoring' : 'Start monitoring',
                      ),
                    ),
                    TextButton(
                      onPressed: working || armed || !ready
                          ? null
                          : () => _command(device, RemoteCommand.shutdown),
                      child: const Text('Shut down…'),
                    ),
                  ],
                ),
              const Divider(),
            ],
          ),
        ),
      ],
    );
  }
}

class _PairDialog extends StatefulWidget {
  const _PairDialog();

  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      Navigator.pop(context, RemoteInvite.parse(_text.text));
    } on FormatException {
      setState(() => _error = 'Enter a valid AutoShut pairing link.');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Pair computer'),
    content: TextField(
      controller: _text,
      autocorrect: false,
      maxLines: 3,
      decoration: InputDecoration(labelText: 'Pairing link', errorText: _error),
    ),
    actions: [
      TextButton(
        onPressed: () async {
          final data = await Clipboard.getData(Clipboard.kTextPlain);
          if (mounted && data?.text != null) {
            setState(() {
              _text.text = data!.text!;
              _error = null;
            });
          }
        },
        child: const Text('Paste'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Pair')),
    ],
  );
}
