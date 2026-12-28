import 'package:flutter/material.dart';
import '../services/connection_service.dart';
import '../services/file_transfer_service.dart';
import '../widgets/neumorphic.dart';

class FileTransferScreen extends StatefulWidget {
  const FileTransferScreen({super.key});

  @override
  State<FileTransferScreen> createState() => _FileTransferScreenState();
}

class _FileTransferScreenState extends State<FileTransferScreen> {
  final ConnectionService _conn = ConnectionService();
  final FileTransferService _files = FileTransferService();
  final TextEditingController _searchCtrl = TextEditingController();
  bool _wasConnected = false;

  @override
  void initState() {
    super.initState();
    _files.ensureInitialized();
    _wasConnected = _conn.isConnected;
    _conn.addListener(_onConnChanged);
    _files.addListener(_onTransferChanged);
    if (_conn.isConnected) {
      _conn.requestSharedFiles();
    }
  }

  void _onConnChanged() {
    if (!mounted) return;
    if (_conn.isConnected && !_wasConnected) {
      _wasConnected = true;
      _conn.requestSharedFiles();
    } else if (!_conn.isConnected) {
      _wasConnected = false;
    }
    setState(() {});
  }

  void _onTransferChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _conn.removeListener(_onConnChanged);
    _files.removeListener(_onTransferChanged);
    _searchCtrl.dispose();
    if (_conn.isConnected && !_files.isBusy) {
      _conn.setFileModeEnabled(false, sendToPc: true);
    }
    super.dispose();
  }

  IconData _iconForFileName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.xlsx') ||
        lower.endsWith('.pptx')) {
      return Icons.description_outlined;
    }
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif')) {
      return Icons.image_outlined;
    }
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.webm')) {
      return Icons.movie_outlined;
    }
    if (lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.m4a')) {
      return Icons.audio_file_outlined;
    }
    if (lower.endsWith('.zip') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.7z') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz') ||
        lower.endsWith('.apk') ||
        lower.endsWith('.iso')) {
      return Icons.folder_zip_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  String _formatModified(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final connected = _conn.isConnected;
    final query = _searchCtrl.text.trim().toLowerCase();

    return Scaffold(
      backgroundColor: NeuColors.bgBottom,
      body: NeuBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(connected),
                const SizedBox(height: 12),
                _buildSharedFolderHeader(connected),
                if (_files.isBusy) ...[
                  const SizedBox(height: 10),
                  _buildActiveTransferCard(),
                ],
                if (_files.errorMessage != null || _files.statusMessage != null) ...[
                  const SizedBox(height: 10),
                  _buildStatusBanner(),
                ],
                const SizedBox(height: 10),
                _buildSearchAndCountRow(),
                const SizedBox(height: 8),
                Expanded(
                  child: ValueListenableBuilder<List<Map<String, dynamic>>>(
                    valueListenable: _conn.fileListNotifier,
                    builder: (context, items, _) {
                      final filtered = query.isEmpty
                          ? items
                          : items
                              .where((f) =>
                                  (f['name']?.toString() ?? '').toLowerCase().contains(query))
                              .toList(growable: false);

                      if (!connected && filtered.isEmpty) {
                        return _buildEmptyState(
                          icon: Icons.link_off_rounded,
                          title: 'PC Not Connected',
                          subtitle:
                              'Connect to your Windows PC to upload documents and browse files in its shared folder.',
                        );
                      }

                      if (filtered.isEmpty) {
                        return _buildEmptyState(
                          icon: Icons.folder_open_rounded,
                          title: query.isEmpty ? 'Shared Folder Is Empty' : 'No Matching Files',
                          subtitle: query.isEmpty
                              ? 'Tap Upload below to send files to your PC, or drop any file into the shared folder on Windows to see it here immediately.'
                              : 'No files matched "$query".',
                        );
                      }

                      return RefreshIndicator(
                        color: Colors.white,
                        backgroundColor: const Color(0xFF141418),
                        onRefresh: () async {
                          _conn.refreshSharedFiles();
                          await Future.delayed(const Duration(milliseconds: 280));
                        },
                        child: ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) => _buildFileTile(filtered[index]),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(bool connected) {
    return Row(
      children: [
        NeuButton(
          borderRadius: 14,
          width: 42,
          height: 42,
          padding: EdgeInsets.zero,
          onTap: () => Navigator.of(context).pop(),
          child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'File Share',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                'Two-Way Shared Folder · Heavy File Stream',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: NeuColors.textSecondary,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        NeuWell(
          borderRadius: 14,
          lit: connected && _conn.pcFileModeEnabled,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: connected ? Colors.white : NeuColors.textMuted,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                connected ? '${_conn.latencyMs}ms' : 'OFFLINE',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        NeuButton(
          borderRadius: 14,
          width: 40,
          height: 40,
          padding: EdgeInsets.zero,
          onTap: connected ? () => _conn.refreshSharedFiles() : null,
          child: Icon(
            Icons.refresh_rounded,
            color: connected ? Colors.white : NeuColors.textMuted,
            size: 19,
          ),
        ),
      ],
    );
  }

  Widget _buildSharedFolderHeader(bool connected) {
    return NeuCard(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      highlighted: connected,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.folder_shared_outlined, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              const Text(
                'PC Shared Folder',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              NeuButton(
                borderRadius: 10,
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onTap: connected ? () => _conn.openPcSharedFolder() : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.launch_rounded,
                      size: 13,
                      color: connected ? Colors.white : NeuColors.textMuted,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Open on PC',
                      style: TextStyle(
                        color: connected ? Colors.white : NeuColors.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<String>(
            valueListenable: _conn.sharedDirNotifier,
            builder: (_, path, _) {
              return NeuWell(
                borderRadius: 12,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Text(
                  path.isNotEmpty ? path : 'Default: Documents\\KernalLink Shared',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: NeuColors.textSecondary,
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          NeuButton(
            borderRadius: 14,
            height: 44,
            highlighted: connected && !_files.isBusy,
            onTap: (!connected || _files.isBusy) ? null : () => _files.pickAndUploadFiles(),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.upload_file_rounded,
                  color: (!connected || _files.isBusy) ? NeuColors.textMuted : Colors.white,
                  size: 19,
                ),
                const SizedBox(width: 8),
                Text(
                  _files.isBusy
                      ? 'Transfer In Progress...'
                      : 'Upload Documents / Heavy Files to PC',
                  style: TextStyle(
                    color: (!connected || _files.isBusy) ? NeuColors.textMuted : Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveTransferCard() {
    final isUpload = _files.direction == 'upload';
    final progress = _files.totalBytes > 0
        ? (_files.transferredBytes / _files.totalBytes).clamp(0.0, 1.0)
        : null;
    final batchLabel = _files.fileCount > 1
        ? ' (${_files.fileIndex + 1}/${_files.fileCount})'
        : '';

    return NeuCard(
      borderRadius: 18,
      highlighted: true,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isUpload ? Icons.north_east_rounded : Icons.south_west_rounded,
                color: Colors.white,
                size: 17,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${isUpload ? 'UPLOADING' : 'DOWNLOADING'}$batchLabel · ${_files.activeFileName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_files.percent}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: const Color(0xFF1F1F26),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '${FileTransferService.formatBytes(_files.transferredBytes)} / '
                '${_files.totalBytes > 0 ? FileTransferService.formatBytes(_files.totalBytes) : '--'}'
                ' · ${FileTransferService.formatSpeed(_files.speedBps)}',
                style: const TextStyle(
                  color: NeuColors.textSecondary,
                  fontSize: 11,
                ),
              ),
              const Spacer(),
              NeuButton(
                borderRadius: 10,
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onTap: () => _files.cancelTransfer(),
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBanner() {
    final isErr = _files.errorMessage != null;
    final text = _files.errorMessage ?? _files.statusMessage ?? '';
    return NeuWell(
      borderRadius: 14,
      lit: !isErr,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Icon(
            isErr ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: Colors.white,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: isErr ? const Color(0xFFE5E5EC) : Colors.white,
                fontSize: 11.5,
              ),
            ),
          ),
          GestureDetector(
            onTap: _files.clearBanner,
            child: const Icon(Icons.close_rounded, color: NeuColors.textSecondary, size: 16),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchAndCountRow() {
    return Row(
      children: [
        Expanded(
          child: NeuWell(
            borderRadius: 14,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Filter shared PC files...',
                hintStyle: TextStyle(color: NeuColors.textMuted, fontSize: 12),
                icon: Icon(Icons.search_rounded, color: NeuColors.textSecondary, size: 17),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        ValueListenableBuilder<List<Map<String, dynamic>>>(
          valueListenable: _conn.fileListNotifier,
          builder: (_, list, _) {
            return NeuWell(
              borderRadius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(
                '${list.length} ${list.length == 1 ? 'File' : 'Files'}',
                style: const TextStyle(
                  color: NeuColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildFileTile(Map<String, dynamic> item) {
    final name = item['name']?.toString() ?? 'Unknown';
    final size = (item['size'] as num?)?.toInt() ?? 0;
    final modMs = (item['modified_ms'] as num?)?.toInt() ?? 0;
    final dateStr = _formatModified(modMs);
    final subtitle = dateStr.isEmpty
        ? FileTransferService.formatBytes(size)
        : '${FileTransferService.formatBytes(size)} · $dateStr';

    return NeuCard(
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          NeuWell(
            borderRadius: 12,
            padding: const EdgeInsets.all(9),
            child: Icon(_iconForFileName(name), color: Colors.white, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: NeuColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          NeuButton(
            borderRadius: 12,
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            onTap: (!_conn.isConnected || _files.isBusy)
                ? null
                : () => _files.downloadFile(name, expectedSize: size),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.download_rounded,
                  color: (!_conn.isConnected || _files.isBusy)
                      ? NeuColors.textMuted
                      : Colors.white,
                  size: 16,
                ),
                const SizedBox(width: 4),
                Text(
                  'Save',
                  style: TextStyle(
                    color: (!_conn.isConnected || _files.isBusy)
                        ? NeuColors.textMuted
                        : Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: NeuWell(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: NeuColors.textSecondary, size: 32),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: NeuColors.textSecondary,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
