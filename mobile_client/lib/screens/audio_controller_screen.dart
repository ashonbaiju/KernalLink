import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/connection_service.dart';
import '../services/audio_service.dart';
import '../widgets/neumorphic.dart';

class AudioControllerScreen extends StatefulWidget {
  const AudioControllerScreen({super.key});

  @override
  State<AudioControllerScreen> createState() => _AudioControllerScreenState();
}

class _AudioControllerScreenState extends State<AudioControllerScreen>
    with SingleTickerProviderStateMixin {
  final ConnectionService _conn = ConnectionService();
  final AudioRelayService _audio = AudioRelayService();
  late AnimationController _animCtrl;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);

    _audio.addListener(_onAudioUpdated);
    _conn.addListener(_onAudioUpdated);
    _audio.requestPcAudioStatus();
  }

  @override
  void dispose() {
    _audio.removeListener(_onAudioUpdated);
    _conn.removeListener(_onAudioUpdated);
    _animCtrl.dispose();
    super.dispose();
  }

  void _onAudioUpdated() {
    if (mounted) setState(() {});
  }

  void _triggerMedia(String action) {
    HapticFeedback.lightImpact();
    _conn.sendMedia(action);
  }

  @override
  Widget build(BuildContext context) {
    final bool isStreaming = _audio.isStreaming;
    final bool isSocketLive = _audio.socketConnected;
    final bool isVirtualActive = _audio.isVirtualSpeakerDefault;
    final bool isSwitching = _audio.isSwitching;
    final String activeDev = _audio.activePcDevice;
    final double rxMb = _audio.bytesReceived / (1024 * 1024);
    final String connType = _conn.address.startsWith('127.0.0.1') ? 'USB' : 'Wi-Fi';
    final String latencyText =
        _conn.address.startsWith('127.0.0.1') ? '<1ms' : '${_conn.latencyMs}ms';

    return Scaffold(
      backgroundColor: Colors.black,
      body: NeuBackground(
        child: SafeArea(
          child: Column(
            children: [
              // Neumorphic Top Header Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: NeuCard(
                  borderRadius: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Row(
                    children: [
                      NeuButton(
                        borderRadius: 16,
                        padding: const EdgeInsets.all(8),
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 18),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Audio Controller',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'KernalLink Virtual Speaker • 48kHz',
                              style: TextStyle(color: NeuColors.textSecondary, fontSize: 10),
                            ),
                          ],
                        ),
                      ),
                      NeuWell(
                        borderRadius: 14,
                        lit: _conn.isConnected,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: Text(
                          _conn.isConnected ? '$connType • $latencyText' : 'Offline',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Visualizer & Master Stream Card
                      NeuEntrance(
                        delayMs: 0,
                        child: NeuCard(
                          borderRadius: 24,
                          highlighted: isStreaming,
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: [
                              NeuWell(
                                borderRadius: 16,
                                lit: isStreaming,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                child: SizedBox(
                                  height: 44,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: List.generate(22, (i) {
                                      return AnimatedBuilder(
                                        animation: _animCtrl,
                                        builder: (context, _) {
                                          final double phase = i * 0.27;
                                          final double v = isStreaming
                                              ? (0.2 + 0.8 * ((_animCtrl.value + phase) % 1.0))
                                              : 0.16;
                                          return Container(
                                            width: 4.5,
                                            height: isStreaming ? (40 * v).clamp(5.0, 40.0) : 6,
                                            margin: const EdgeInsets.symmetric(horizontal: 2.5),
                                            decoration: BoxDecoration(
                                              color: isStreaming
                                                  ? Colors.white
                                                  : Colors.white.withValues(alpha: 0.16),
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                          );
                                        },
                                      );
                                    }),
                                  ),
                                ),
                              ),

                              const SizedBox(height: 16),

                              Text(
                                !isStreaming
                                    ? 'Audio Relay Standby'
                                    : (isSocketLive ? 'Streaming Laptop Audio' : 'Connecting to PC Audio...'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                !isStreaming
                                    ? 'Tap Start to stream PC sound directly to this phone'
                                    : (isSocketLive
                                        ? '48,000 Hz Stereo PCM • ${rxMb.toStringAsFixed(2)} MB Received'
                                        : 'Waiting for audio relay port 8891'),
                                style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11),
                              ),

                              const SizedBox(height: 18),

                              Row(
                                children: [
                                  Expanded(
                                    child: NeuButton(
                                      borderRadius: 16,
                                      highlighted: !isStreaming,
                                      padding: const EdgeInsets.symmetric(vertical: 13),
                                      onTap: () {
                                        if (isStreaming) {
                                          _audio.stopStream();
                                        } else {
                                          _audio.startStream();
                                        }
                                      },
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            isStreaming ? Icons.stop_rounded : Icons.play_arrow_rounded,
                                            color: Colors.white,
                                            size: 18,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            isStreaming ? 'Stop Audio Stream' : 'Start Audio Stream',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  NeuButton(
                                    borderRadius: 16,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                    onTap: () => _audio.triggerPcChime(),
                                    child: const Text(
                                      'Test Sound',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 16),

                      // Windows Playback Output Target
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Windows Output Target',
                              style: TextStyle(
                                color: NeuColors.textSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                isSwitching ? 'Switching...' : activeDev,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      NeuEntrance(
                        delayMs: 60,
                        child: NeuButton(
                          borderRadius: 20,
                          highlighted: isVirtualActive,
                          padding: const EdgeInsets.all(14),
                          onTap: () => _audio.switchPcAudioDevice('virtual'),
                          child: Row(
                            children: [
                              NeuWell(
                                borderRadius: 12,
                                lit: isVirtualActive,
                                padding: const EdgeInsets.all(10),
                                child: const Icon(Icons.headphones_rounded, color: Colors.white, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'KernalLink Virtual Speaker',
                                      style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _audio.virtualAvailable
                                          ? 'Routes PC sound to phone only (laptop muted)'
                                          : 'Virtual Speaker endpoint not detected on PC',
                                      style: const TextStyle(color: NeuColors.textSecondary, fontSize: 10.5),
                                    ),
                                  ],
                                ),
                              ),
                              if (isVirtualActive)
                                const NeuWell(
                                  borderRadius: 10,
                                  lit: true,
                                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  child: Text('Active', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                                ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),

                      NeuEntrance(
                        delayMs: 100,
                        child: NeuButton(
                          borderRadius: 20,
                          highlighted: !isVirtualActive && _conn.isConnected,
                          padding: const EdgeInsets.all(14),
                          onTap: () => _audio.switchPcAudioDevice('speakers'),
                          child: Row(
                            children: [
                              NeuWell(
                                borderRadius: 12,
                                lit: !isVirtualActive && _conn.isConnected,
                                padding: const EdgeInsets.all(10),
                                child: const Icon(Icons.speaker_group_rounded, color: Colors.white, size: 20),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Laptop Speakers (System Mirror)',
                                      style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Plays on laptop speakers & streams to phone',
                                      style: TextStyle(color: NeuColors.textSecondary, fontSize: 10.5),
                                    ),
                                  ],
                                ),
                              ),
                              if (!isVirtualActive && _conn.isConnected)
                                const NeuWell(
                                  borderRadius: 10,
                                  lit: true,
                                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  child: Text('Active', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                                ),
                            ],
                          ),
                        ),
                      ),

                      if (_audio.pcDevices.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _audio.pcDevices.map((d) {
                            final String devName = (d['name'] ?? '').toString();
                            final bool isDef = d['is_default'] == true;
                            return NeuButton(
                              borderRadius: 12,
                              highlighted: isDef,
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                              onTap: () => _audio.switchPcAudioDevice(devName),
                              child: Text(
                                devName,
                                style: TextStyle(
                                  color: isDef ? Colors.white : NeuColors.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],

                      const SizedBox(height: 16),

                      // Phone Volume Card
                      NeuEntrance(
                        delayMs: 140,
                        child: NeuCard(
                          borderRadius: 22,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'Phone Playback Volume',
                                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    '${(_audio.volume * 100).toInt()}%',
                                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  NeuButton(
                                    borderRadius: 12,
                                    padding: const EdgeInsets.all(8),
                                    onTap: () => _audio.toggleMute(),
                                    child: Icon(
                                      _audio.isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: NeuSlider(
                                      value: _audio.volume,
                                      min: 0.0,
                                      max: 1.0,
                                      onChanged: (val) => _audio.setVolume(val),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 12),

                      // PC Media Remote Strip
                      NeuEntrance(
                        delayMs: 180,
                        child: NeuCard(
                          borderRadius: 22,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'PC Media Remote',
                                style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  _buildQuickBtn(icon: Icons.skip_previous_rounded, label: 'Prev', onTap: () => _triggerMedia('prev')),
                                  _buildQuickBtn(icon: Icons.replay_10_rounded, label: '-10s', onTap: () => _triggerMedia('backward_10')),
                                  _buildQuickBtn(icon: Icons.play_arrow_rounded, label: 'Play', highlighted: true, onTap: () => _triggerMedia('play_pause')),
                                  _buildQuickBtn(icon: Icons.forward_10_rounded, label: '+10s', onTap: () => _triggerMedia('forward_10')),
                                  _buildQuickBtn(icon: Icons.skip_next_rounded, label: 'Next', onTap: () => _triggerMedia('next')),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool highlighted = false,
  }) {
    return NeuButton(
      width: 56,
      height: 58,
      borderRadius: 16,
      highlighted: highlighted,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: Colors.white, size: 22),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(color: NeuColors.textSecondary, fontSize: 9.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
