import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/connection_service.dart';
import '../services/audio_service.dart';
import '../widgets/neumorphic.dart';

class MediaScreen extends StatelessWidget {
  const MediaScreen({super.key});

  void _trigger(String action) {
    HapticFeedback.lightImpact();
    ConnectionService().sendMedia(action);
  }

  void _sendKey(String key) {
    HapticFeedback.lightImpact();
    ConnectionService().sendKey(key, action: 'press');
  }

  Widget _buildMediaButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    double size = 56,
    bool isPrimary = false,
  }) {
    return NeuButton(
      width: size,
      height: size + 6,
      borderRadius: 16,
      highlighted: isPrimary,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: Colors.white, size: size * 0.42),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              color: isPrimary ? Colors.white : NeuColors.textSecondary,
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Playback & 10s Seek Card
            NeuEntrance(
              delayMs: 0,
              child: NeuCard(
                borderRadius: 24,
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    const Text(
                      'Playback & 10s Seek',
                      style: TextStyle(
                        color: NeuColors.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildMediaButton(
                          icon: Icons.skip_previous_rounded,
                          label: 'Prev',
                          onTap: () => _trigger('prev'),
                        ),
                        _buildMediaButton(
                          icon: Icons.replay_10_rounded,
                          label: '-10s',
                          onTap: () => _trigger('backward_10'),
                        ),
                        _buildMediaButton(
                          icon: Icons.play_arrow_rounded,
                          label: 'Play',
                          size: 68,
                          isPrimary: true,
                          onTap: () => _trigger('play_pause'),
                        ),
                        _buildMediaButton(
                          icon: Icons.forward_10_rounded,
                          label: '+10s',
                          onTap: () => _trigger('forward_10'),
                        ),
                        _buildMediaButton(
                          icon: Icons.skip_next_rounded,
                          label: 'Next',
                          onTap: () => _trigger('next'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),

            // Audio & Display Controls Card
            NeuEntrance(
              delayMs: 60,
              child: NeuCard(
                borderRadius: 24,
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    const Text(
                      'Audio & Display Controls',
                      style: TextStyle(
                        color: NeuColors.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildMediaButton(
                          icon: Icons.volume_down_rounded,
                          label: 'Vol -',
                          onTap: () => _trigger('vol_down'),
                        ),
                        _buildMediaButton(
                          icon: Icons.volume_off_rounded,
                          label: 'Mute',
                          onTap: () => _trigger('mute'),
                        ),
                        _buildMediaButton(
                          icon: Icons.volume_up_rounded,
                          label: 'Vol +',
                          onTap: () => _trigger('vol_up'),
                        ),
                        _buildMediaButton(
                          icon: Icons.fullscreen_rounded,
                          label: 'Full',
                          onTap: () => _sendKey('f'),
                        ),
                        _buildMediaButton(
                          icon: Icons.stop_rounded,
                          label: 'Stop',
                          onTap: () => _trigger('stop'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),

            // Live Audio Relay Card
            NeuEntrance(
              delayMs: 120,
              child: AnimatedBuilder(
                animation: AudioRelayService(),
                builder: (context, _) {
                  final audio = AudioRelayService();
                  final isStreaming = audio.isStreaming;
                  final isVirtual = audio.isVirtualSpeakerDefault;

                  return NeuCard(
                    borderRadius: 24,
                    highlighted: isStreaming,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                NeuWaveformIcon(active: isStreaming, size: 20),
                                const SizedBox(width: 10),
                                const Text(
                                  'Audio Relay (Phone Speaker)',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            NeuWell(
                              borderRadius: 12,
                              lit: isStreaming,
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              child: Text(
                                isStreaming ? 'Live' : 'Standby',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: NeuButton(
                                borderRadius: 14,
                                padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                                onTap: () {
                                  if (!audio.isAudioModeEnabled) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Tap Stream first to enable Audio Sharing.'),
                                        backgroundColor: Color(0xFF141418),
                                      ),
                                    );
                                    return;
                                  }
                                  audio.switchPcAudioDevice(isVirtual ? 'speakers' : 'virtual');
                                },
                                child: Center(
                                  child: Text(
                                    audio.isSwitching
                                        ? 'Switching Output...'
                                        : (isVirtual ? 'Output: Virtual (Phone)' : 'Output: Laptop Mirror'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            NeuButton(
                              borderRadius: 14,
                              highlighted: !isStreaming,
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                              onTap: () {
                                if (isStreaming) {
                                  audio.stopStream();
                                } else {
                                  audio.startStream();
                                }
                              },
                              child: Text(
                                isStreaming ? 'Stop' : 'Stream',
                                style: const TextStyle(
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
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
