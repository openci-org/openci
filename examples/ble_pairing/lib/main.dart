import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const MaterialApp(home: PairingPage()));

class PairingPage extends StatefulWidget {
  const PairingPage({super.key});

  @override
  State<PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<PairingPage> {
  static const _channel = MethodChannel('org.openci.ble_pairing_sample/ble');
  final _events = <String>[];

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'event') _record(call.arguments as String);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run('bonds');
    });
  }

  void _record(String event) {
    if (mounted) setState(() => _events.insert(0, event));
  }

  Future<void> _run(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on PlatformException catch (error) {
      _record(error.message ?? error.code);
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('BLE pairing')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Advertise on one device, then find it on the other.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _run('advertise'),
                child: const Text('Advertise'),
              ),
              FilledButton(
                onPressed: () => _run('pair'),
                child: const Text('Find and pair'),
              ),
              OutlinedButton(
                onPressed: () => _run('bonds'),
                child: const Text('Check saved bonds'),
              ),
              const Divider(),
              Expanded(
                child: ListView(
                  children: [for (final event in _events) Text(event)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
