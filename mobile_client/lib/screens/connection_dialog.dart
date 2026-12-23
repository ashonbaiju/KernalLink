import 'package:flutter/material.dart';
import '../services/connection_service.dart';
import '../widgets/neumorphic.dart';

class ConnectionDialog extends StatefulWidget {
  const ConnectionDialog({super.key});

  @override
  State<ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<ConnectionDialog> {
  final ConnectionService _conn = ConnectionService();
  late TextEditingController _addressCtrl;

  @override
  void initState() {
    super.initState();
    _addressCtrl = TextEditingController(
      text: _conn.hasDiscoveredServer ? _conn.discoveredAddress! : _conn.address,
    );
    _conn.sendDiscoveryProbe();
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    super.dispose();
  }

  void _connect(String addr) {
    _conn.connect(addr);
    Navigator.of(context).pop();
  }

  Widget _buildPresetBtn({
    required String title,
    required String subtitle,
    required String address,
    required IconData icon,
    bool isHighlighted = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: NeuButton(
        borderRadius: 16,
        highlighted: isHighlighted,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        onTap: () {
          _addressCtrl.text = address;
          _connect(address);
        },
        child: Row(
          children: [
            NeuWell(
              borderRadius: 10,
              lit: isHighlighted,
              padding: const EdgeInsets.all(8),
              child: Icon(icon, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: NeuColors.textSecondary, fontSize: 10),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: NeuColors.textSecondary, size: 18),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _conn,
      builder: (context, _) {
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: NeuCard(
            width: 400,
            borderRadius: 24,
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.85,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.power_rounded, color: Colors.white, size: 20),
                            SizedBox(width: 10),
                            Text(
                              'Connect to PC',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        NeuButton(
                          borderRadius: 12,
                          padding: const EdgeInsets.all(6),
                          onTap: () => Navigator.of(context).pop(),
                          child: const Icon(Icons.close_rounded, color: NeuColors.textSecondary, size: 16),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    if (_conn.hasDiscoveredServer) ...[
                      NeuCard(
                        borderRadius: 16,
                        highlighted: true,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            const Icon(Icons.wifi_tethering_rounded, color: Colors.white, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Found PC: ${_conn.discoveredHostname ?? "Windows PC"}',
                                    style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    '${_conn.discoveredAddress} • Wi-Fi',
                                    style: const TextStyle(color: NeuColors.textSecondary, fontSize: 9.5),
                                  ),
                                ],
                              ),
                            ),
                            NeuButton(
                              borderRadius: 10,
                              highlighted: true,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              onTap: () {
                                _addressCtrl.text = _conn.discoveredAddress!;
                                _connect(_conn.discoveredAddress!);
                              },
                              child: const Text('Connect', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Quick Presets',
                          style: TextStyle(color: NeuColors.textSecondary, fontSize: 10.5, fontWeight: FontWeight.w600),
                        ),
                        GestureDetector(
                          onTap: () => _conn.sendDiscoveryProbe(),
                          child: const Row(
                            children: [
                              Icon(Icons.refresh_rounded, color: Colors.white, size: 13),
                              SizedBox(width: 4),
                              Text('Scan Wi-Fi', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    _buildPresetBtn(
                      title: 'USB Cable (ADB Reverse)',
                      subtitle: '127.0.0.1:8889 • Ultra Low Latency (<0.5ms)',
                      address: '127.0.0.1:8889',
                      icon: Icons.usb_rounded,
                    ),

                    _buildPresetBtn(
                      title: _conn.hasDiscoveredServer ? 'Local Wi-Fi (Detected PC)' : 'Local Wi-Fi Network',
                      subtitle: _conn.hasDiscoveredServer
                          ? '${_conn.discoveredAddress} • Active PC'
                          : (_conn.host.startsWith('192.168.') ? _conn.address : '192.168.1.3:8889'),
                      address: _conn.hasDiscoveredServer
                          ? _conn.discoveredAddress!
                          : (_conn.host.startsWith('192.168.') ? _conn.address : '192.168.1.3:8889'),
                      icon: Icons.wifi_rounded,
                      isHighlighted: _conn.hasDiscoveredServer,
                    ),

                    _buildPresetBtn(
                      title: 'USB Tethering',
                      subtitle: '192.168.42.129:8889 • RNDIS',
                      address: '192.168.42.129:8889',
                      icon: Icons.cable_rounded,
                    ),

                    const SizedBox(height: 6),
                    const Text(
                      'Manual PC IP',
                      style: TextStyle(color: NeuColors.textSecondary, fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),

                    Row(
                      children: [
                        Expanded(
                          child: NeuWell(
                            borderRadius: 12,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                            child: TextField(
                              controller: _addressCtrl,
                              style: const TextStyle(color: Colors.white, fontSize: 12.5),
                              decoration: const InputDecoration(
                                hintText: '192.168.1.x:8889',
                                hintStyle: TextStyle(color: NeuColors.textMuted, fontSize: 12),
                                border: InputBorder.none,
                                isDense: true,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        NeuButton(
                          borderRadius: 12,
                          highlighted: true,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          onTap: () => _connect(_addressCtrl.text),
                          child: const Text('Connect', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),

                    if (_conn.isConnected) ...[
                      const SizedBox(height: 12),
                      NeuButton(
                        borderRadius: 12,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        onTap: () {
                          _conn.disconnect();
                          Navigator.of(context).pop();
                        },
                        child: const Center(
                          child: Text('Disconnect from PC', style: TextStyle(color: NeuColors.textSecondary, fontSize: 11, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
