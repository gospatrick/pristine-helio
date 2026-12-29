import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../services/customer_auth_service.dart';

/// AddDevicePairingScreen — pairs a physical ESP32-S3 unit to the authenticated
/// customer's Firebase UID using a short-lived, single-use pairing code verified
/// exclusively by trusted backend logic.
class AddDevicePairingScreen extends StatefulWidget {
  const AddDevicePairingScreen({super.key});

  @override
  State<AddDevicePairingScreen> createState() => _AddDevicePairingScreenState();
}

class _AddDevicePairingScreenState extends State<AddDevicePairingScreen> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _zoneCtrl = TextEditingController(text: 'Primary Solar Array');
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _zoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitPairing(
    CustomerAuthProvider auth,
    Esp32Provider esp32,
  ) async {
    final code = _codeCtrl.text.trim();
    if (code.length < 6) {
      setState(() => _error = 'Enter a valid one-time ESP32 pairing code.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      auth.updateConfig(esp32.firebaseConfig);
      final claimedDevice = await auth.claimDeviceWithPairingCode(
        pairingCode: code,
        displayName: _nameCtrl.text.trim(),
        arrayZone: _zoneCtrl.text.trim(),
      );
      await esp32.registerPairedDevice(claimedDevice);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Paired ${claimedDevice.name} (${claimedDevice.id}) to your account.',
          ),
        ),
      );
      Navigator.of(context).pop(claimedDevice);
    } on CustomerAuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Device pairing failed: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<CustomerAuthProvider>();
    final esp32 = context.watch<Esp32Provider>();

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTheme.bgDeep,
        elevation: 0,
        title: const Text(
          'Pair ESP32-S3 Device',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
          ),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: AppTheme.cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.qr_code_scanner_rounded,
                        color: AppTheme.deepBurgundy,
                        size: 24,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'One-Time Device Pairing Code',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Enter the random, single-use pairing code issued for your ESP32-S3 unit. '
                    'Ownership is verified and assigned exclusively by the trusted backend — device IP addresses are never used as identity.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecond,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('pairing_code_field'),
                    controller: _codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'One-Time Pairing Code',
                      hintText: 'e.g. 9A4F2C8E1B70',
                      prefixIcon: Icon(Icons.key_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('pairing_device_name_field'),
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Device Display Name (optional)',
                      hintText: 'South Roof Unit 01',
                      prefixIcon: Icon(Icons.developer_board_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('pairing_array_zone_field'),
                    controller: _zoneCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Solar Array Zone',
                      hintText: 'Primary Solar Array',
                      prefixIcon: Icon(Icons.grid_view_rounded),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.accentRed.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.accentRed.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.accentRed,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('submit_pairing_code_button'),
                    onPressed: _submitting || !auth.isAuthenticated
                        ? null
                        : () => _submitPairing(auth, esp32),
                    icon: _submitting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.verified_rounded, size: 18),
                    label: Text(
                      _submitting
                          ? 'Verifying & Claiming…'
                          : 'Verify Code & Pair Device',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
