import 'package:flutter/material.dart';
import '../services/connection_service.dart';
import '../widgets/neumorphic.dart';

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({super.key});

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  final ConnectionService _conn = ConnectionService();
  late double _sensitivity;
  late double _deadzone;

  @override
  void initState() {
    super.initState();
    _sensitivity = _conn.sensitivity;
    _deadzone = _conn.deadzone;
  }

  void _save() {
    _conn.sensitivity = _sensitivity;
    _conn.deadzone = _deadzone;
    _conn.saveSettings();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: NeuCard(
        width: 350,
        borderRadius: 24,
        padding: const EdgeInsets.all(18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Controls Tuning',
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  NeuButton(
                    borderRadius: 12,
                    padding: const EdgeInsets.all(6),
                    onTap: () => Navigator.of(context).pop(),
                    child: const Icon(Icons.close_rounded, color: NeuColors.textSecondary, size: 16),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Motion Sensitivity', style: TextStyle(color: NeuColors.textSecondary, fontSize: 11.5)),
                  Text('${_sensitivity.toStringAsFixed(1)}x', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
              NeuSlider(
                value: _sensitivity,
                min: 0.2,
                max: 3.0,
                divisions: 28,
                onChanged: (val) => setState(() => _sensitivity = val),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Joystick Deadzone', style: TextStyle(color: NeuColors.textSecondary, fontSize: 11.5)),
                  Text('${(_deadzone * 100).toInt()}%', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
              NeuSlider(
                value: _deadzone,
                min: 0.0,
                max: 0.3,
                divisions: 30,
                onChanged: (val) => setState(() => _deadzone = val),
              ),
              const SizedBox(height: 16),
              NeuButton(
                borderRadius: 14,
                highlighted: true,
                padding: const EdgeInsets.symmetric(vertical: 12),
                onTap: _save,
                child: const Center(
                  child: Text('Apply Settings', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
