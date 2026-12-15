import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../services/diagnostics_service.dart';
import '../../services/op_trace.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../components/vb_native.dart';
import '../widgets/report_problem.dart';

enum DiagnosticsTab { pipeline, operations, audio, logs }

/// Centered Debug & Tracing Panel for diagnosing audio capture, VAD gating,
/// STT/FFI execution, Stop latency, and side-by-side WAV verification.
class WorkspaceDiagnosticsSheet extends StatefulWidget {
  const WorkspaceDiagnosticsSheet({
    super.key,
    required this.state,
    this.sessionId,
    this.initialTab = DiagnosticsTab.pipeline,
  });

  final AppState state;
  final String? sessionId;
  final DiagnosticsTab initialTab;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    String? sessionId,
    DiagnosticsTab initialTab = DiagnosticsTab.pipeline,
  }) {
    return VbModal.show<void>(
      context,
      maxWidth: 820,
      maxHeightFraction: 0.9,
      builder: (_) => WorkspaceDiagnosticsSheet(
        state: state,
        sessionId: sessionId,
        initialTab: initialTab,
      ),
    );
  }

  @override
  State<WorkspaceDiagnosticsSheet> createState() =>
      _WorkspaceDiagnosticsSheetState();
}

class _WorkspaceDiagnosticsSheetState extends State<WorkspaceDiagnosticsSheet> {
  late DiagnosticsTab _tab;
  String? _selectedSessionId;
  WavFileInspection? _wavInspection;
  bool _inspectingWav = false;
  bool _retranscribing = false;
  bool _probingFfi = false;
  DiagLevel? _levelFilter;
  String _categoryFilter = 'all';
  String _logSearch = '';
  final TextEditingController _logSearchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _selectedSessionId = _resolveInitialSessionId();
    if (_selectedSessionId != null) {
      _refreshWavInspection(_selectedSessionId!);
    }
  }

  @override
  void dispose() {
    _logSearchController.dispose();
    super.dispose();
  }

  String? _resolveInitialSessionId() {
    if (widget.sessionId != null &&
        widget.state.meetings.getSessionById(widget.sessionId) != null) {
      return widget.sessionId;
    }
    if (widget.state.recording.activeLiveSessionId != null) {
      return widget.state.recording.activeLiveSessionId;
    }
    if (widget.state.meetings.selectedSessionId != null &&
        widget.state.meetings.getSessionById(
              widget.state.meetings.selectedSessionId,
            ) !=
            null) {
      return widget.state.meetings.selectedSessionId;
    }
    for (final s in widget.state.meetings.sessions) {
      if (!s.isTrashed && (s.audioFilePath?.isNotEmpty ?? false)) {
        return s.id;
      }
    }
    return widget.state.meetings.sessions.isNotEmpty
        ? widget.state.meetings.sessions.first.id
        : null;
  }

  Future<void> _refreshWavInspection(String sessionId) async {
    if (_inspectingWav) return;
    setState(() => _inspectingWav = true);
    try {
      final result = await widget.state.recording.inspectSessionAudio(
        sessionId,
      );
      if (mounted && _selectedSessionId == sessionId) {
        setState(() => _wavInspection = result);
      }
    } finally {
      if (mounted) setState(() => _inspectingWav = false);
    }
  }

  Future<void> _handleRetranscribe(
    SessionRecord session, {
    required bool replaceExisting,
    required bool isZh,
  }) async {
    if (_retranscribing) return;
    setState(() => _retranscribing = true);
    try {
      final count = await widget.state.recording.retranscribeSessionAudio(
        session.id,
        replaceExisting: replaceExisting,
      );
      if (!mounted) return;
      VbToast.show(
        context,
        count > 0
            ? (isZh
                  ? '已从录音 WAV 转写出 $count 段文字'
                  : 'Transcribed $count segment(s) from saved WAV')
            : (isZh
                  ? '重新转写未产出语音段落，请检查下方日志与 RMS 电平'
                  : 'Re-transcription produced 0 segments — check RMS & STT logs'),
        tone: count > 0 ? VbTone.success : VbTone.warning,
      );
    } finally {
      if (mounted) setState(() => _retranscribing = false);
    }
  }

  Future<void> _handleReprobeFfi(bool isZh) async {
    if (_probingFfi) return;
    setState(() => _probingFfi = true);
    try {
      await widget.state.models.refreshNativeFfiEnginesAsync();
      if (!mounted) return;
      VbToast.show(
        context,
        isZh ? '已重新探测本地 FFI 引擎' : 'Re-probed native FFI engines',
        tone: VbTone.info,
      );
    } finally {
      if (mounted) setState(() => _probingFfi = false);
    }
  }

  Future<void> _handleCopyReport(bool isZh) async {
    final report = widget.state.system.buildSupportReport();
    await Clipboard.setData(ClipboardData(text: report));
    if (!mounted) return;
    VbToast.show(
      context,
      isZh ? '已复制诊断报告到剪贴板' : 'Diagnostic report copied to clipboard',
      tone: VbTone.success,
    );
  }

  Future<void> _handleExportReport(bool isZh) async {
    final path = await widget.state.system.exportDiagnosticReportToFile();
    if (!mounted) return;
    if (path != null) {
      VbToast.show(
        context,
        isZh ? '已导出诊断报告：$path' : 'Exported report: $path',
        tone: VbTone.success,
      );
    } else {
      VbToast.show(
        context,
        isZh ? '导出诊断报告失败' : 'Failed to export diagnostic report',
        tone: VbTone.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final state = widget.state;

    return ListenableBuilder(
      listenable: Listenable.merge([
        state,
        state.diagnostics,
        state.live.playback,
      ]),
      builder: (context, _) {
        final isZh = state.settings.uiLocale.startsWith('zh');
        final diag = state.diagnostics;
        final telemetry = diag.telemetry;
        final logPath = diag.currentLogFilePath ?? diag.logDirectoryPath;

        return Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.oliveSoft,
                      borderRadius: BorderRadius.circular(VbRadius.md),
                      border: Border.all(color: colors.oliveBorder),
                    ),
                    child: Icon(
                      Icons.bug_report_outlined,
                      size: 18,
                      color: colors.olive,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                isZh ? '调试与实时追踪' : 'Debug & Tracing',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: colors.ink,
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            VbStatusBadge(
                              label: telemetry.isCapturing
                                  ? (isZh ? '采集中' : 'Capturing')
                                  : (isZh ? '空闲' : 'Idle'),
                              tone: telemetry.isCapturing
                                  ? VbTone.success
                                  : VbTone.neutral,
                              showDot: telemetry.isCapturing,
                              compact: true,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          logPath != null && logPath.isNotEmpty
                              ? (isZh ? '日志文件：$logPath' : 'Log file: $logPath')
                              : (isZh
                                    ? '实时排查麦克风 PCM、VAD、STT/FFI、停止耗时与录音 WAV'
                                    : 'Inspect live PCM, VAD, STT/FFI, Stop latency & recorded WAVs'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VoxbarTypography.mono(
                            fontSize: 11,
                            color: colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  VbIconButton(
                    icon: Icons.copy_all_rounded,
                    tooltip: isZh ? '复制诊断报告' : 'Copy diagnostic report',
                    onPressed: () => _handleCopyReport(isZh),
                  ),
                  const SizedBox(width: 4),
                  VbIconButton(
                    icon: Icons.folder_open_rounded,
                    tooltip: isZh ? '打开日志目录' : 'Open logs folder',
                    onPressed: () => state.system.openDiagnosticsLogsFolder(),
                  ),
                  const SizedBox(width: 4),
                  VbIconButton(
                    icon: Icons.close_rounded,
                    tooltip: isZh ? '关闭' : 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),

            // Segmented tab bar
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: VbSegmentedControl<DiagnosticsTab>(
                      value: _tab,
                      options: [
                        VbSegmentOption(
                          value: DiagnosticsTab.pipeline,
                          label: isZh ? '实时流水线' : 'Live Pipeline',
                          icon: Icons.speed_rounded,
                        ),
                        VbSegmentOption(
                          value: DiagnosticsTab.operations,
                          label: isZh ? '操作' : 'Operations',
                          icon: Icons.timeline_rounded,
                        ),
                        VbSegmentOption(
                          value: DiagnosticsTab.audio,
                          label: isZh ? '录音对照' : 'Audio WAV',
                          icon: Icons.audio_file_outlined,
                        ),
                        VbSegmentOption(
                          value: DiagnosticsTab.logs,
                          label: isZh
                              ? '日志 (${diag.entries.length})'
                              : 'Logs (${diag.entries.length})',
                          icon: Icons.terminal_rounded,
                        ),
                      ],
                      onChanged: (next) {
                        setState(() => _tab = next);
                        if (next == DiagnosticsTab.audio &&
                            _selectedSessionId != null) {
                          _refreshWavInspection(_selectedSessionId!);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),

            Divider(height: 1, color: colors.border),

            // Active tab body
            Expanded(
              child: switch (_tab) {
                DiagnosticsTab.pipeline => _buildPipelineTab(
                  context,
                  state,
                  telemetry,
                  telemetry.lastStopTrace,
                  isZh,
                ),
                DiagnosticsTab.operations => _buildOperationsTab(context, isZh),
                DiagnosticsTab.audio => _buildAudioTab(context, state, isZh),
                DiagnosticsTab.logs => _buildLogsTab(context, diag, isZh),
              },
            ),

            Divider(height: 1, color: colors.border),

            // Footer action bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      VbButton(
                        label: tx('Report a problem'),
                        icon: Icons.support_agent_rounded,
                        size: VbButtonSize.sm,
                        onPressed: () =>
                            ReportProblemSheet.show(context, widget.state),
                      ),
                      VbButton(
                        label: isZh ? '复制报告' : 'Copy Report',
                        icon: Icons.content_copy_rounded,
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: () => _handleCopyReport(isZh),
                      ),
                      VbButton(
                        label: isZh ? '导出报告' : 'Export Report',
                        icon: Icons.download_rounded,
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: () => _handleExportReport(isZh),
                      ),
                      // Folders open in a file manager on a computer.
                      if (DeviceKind.isComputer) ...[
                        VbButton(
                          label: isZh ? '日志目录' : 'Logs Folder',
                          icon: Icons.folder_outlined,
                          variant: VbButtonVariant.ghost,
                          size: VbButtonSize.sm,
                          onPressed: () =>
                              state.system.openDiagnosticsLogsFolder(),
                        ),
                        VbButton(
                          label: isZh ? '录音目录' : 'Recordings',
                          icon: Icons.audiotrack_outlined,
                          variant: VbButtonVariant.ghost,
                          size: VbButtonSize.sm,
                          onPressed: () => state.recording.openRecordingsFolder(
                            sessionId: _selectedSessionId,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (DeviceKind.isComputer)
                    Text(
                      isZh ? '快捷键：Ctrl+Shift+D' : 'Shortcut: Ctrl+Shift+D',
                      style: VoxbarTypography.mono(
                        fontSize: 11,
                        color: colors.inkMuted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPipelineTab(
    BuildContext context,
    AppState state,
    DiagnosticTelemetrySnapshot t,
    StopSessionTrace? stopTrace,
    bool isZh,
  ) {
    final colors = context.vox;
    final hasHttpBackoff = (t.localHttpBackoffSummary ?? '').isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        // 1. Audio Capture & PCM Card
        _DiagCard(
          title: isZh ? '1. 音频采集与 PCM 电平' : '1. Audio Capture & PCM Signal',
          trailing: VbStatusBadge(
            label: t.isCapturing
                ? (t.usingNativeCapture
                      ? (isZh ? '原生采集' : 'Native')
                      : (isZh ? '回退模式' : 'Fallback'))
                : (isZh ? '未在录音' : 'Stopped'),
            tone: t.isCapturing
                ? (t.usingNativeCapture ? VbTone.success : VbTone.warning)
                : VbTone.neutral,
            compact: true,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _KvGrid(
                items: [
                  _KvItem(isZh ? '采集引擎' : 'Engine', t.captureEngineLabel),
                  _KvItem(
                    isZh ? 'EventChannel' : 'EventChannel',
                    t.eventChannelAttached
                        ? (isZh ? '已连接' : 'Attached')
                        : (isZh ? '未连接' : 'Detached'),
                    tone: t.eventChannelAttached
                        ? VbTone.success
                        : VbTone.neutral,
                  ),
                  _KvItem(
                    isZh ? 'PCM 帧数 (总/麦/系)' : 'PCM Frames (All/Mic/Sys)',
                    '${t.pcmFrameCount} / ${t.micFrameCount} / ${t.systemFrameCount}',
                  ),
                  _KvItem(
                    isZh ? '本地保留 WAV' : 'Keep WAV Locally',
                    t.keepAudioLocally
                        ? (isZh
                              ? '开启 (${_formatBytes(t.recordingWavBytes)})'
                              : 'ON (${_formatBytes(t.recordingWavBytes)})')
                        : (isZh ? '关闭' : 'OFF'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _RmsBar(
                label: isZh ? '麦克风 RMS / 峰值' : 'Mic RMS / Peak',
                current: t.micRawRms,
                peak: t.micPeakRms,
                threshold: t.vadSpeechThreshold,
              ),
              const SizedBox(height: 6),
              _RmsBar(
                label: isZh ? '系统音频 RMS / 峰值' : 'System RMS / Peak',
                current: t.systemRawRms,
                peak: t.systemPeakRms,
                threshold: t.vadSpeechThreshold,
              ),
              if (t.eventChannelError != null &&
                  t.eventChannelError!.isNotEmpty) ...[
                const SizedBox(height: 8),
                _AlertStrip(
                  tone: VbTone.danger,
                  message:
                      '${isZh ? '音频通道错误：' : 'Audio channel error: '}${t.eventChannelError}',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. VAD & Segmenter Card
        _DiagCard(
          title: isZh ? '2. VAD 语音检测与分段器' : '2. VAD & Speech Segmenter',
          trailing: Wrap(
            spacing: 6,
            children: [
              VbStatusBadge(
                label: isZh
                    ? '麦:${t.vadMicSpeaking ? '说话中' : '静音'}'
                    : 'Mic:${t.vadMicSpeaking ? 'Speech' : 'Quiet'}',
                tone: t.vadMicSpeaking ? VbTone.success : VbTone.neutral,
                compact: true,
              ),
              VbStatusBadge(
                label: isZh
                    ? '系:${t.vadSystemSpeaking ? '说话中' : '静音'}'
                    : 'Sys:${t.vadSystemSpeaking ? 'Speech' : 'Quiet'}',
                tone: t.vadSystemSpeaking ? VbTone.info : VbTone.neutral,
                compact: true,
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _KvGrid(
                items: [
                  _KvItem(
                    isZh ? 'VAD 阈值' : 'VAD Threshold',
                    t.vadSpeechThreshold.toStringAsFixed(4),
                  ),
                  _KvItem(
                    isZh ? '缓冲时长 (麦/系)' : 'Buffered ms (Mic/Sys)',
                    '${t.vadMicBufferedMs} ms / ${t.vadSystemBufferedMs} ms',
                  ),
                  _KvItem(
                    isZh ? '已送出段落 / 丢弃' : 'Emitted / Dropped',
                    '${t.vadSegmentsEmitted} / ${t.vadSegmentsDropped}',
                    tone: t.vadSegmentsDropped > 0
                        ? VbTone.warning
                        : VbTone.neutral,
                  ),
                  _KvItem(
                    isZh ? '最近 VAD 决策' : 'Last Decision',
                    t.lastVadDecision,
                  ),
                ],
              ),
              if (t.pcmFrameCount > 20 &&
                  t.vadSegmentsEmitted == 0 &&
                  t.micPeakRms < t.vadSpeechThreshold) ...[
                const SizedBox(height: 8),
                _AlertStrip(
                  tone: VbTone.warning,
                  message: isZh
                      ? '提示：已收到 PCM 帧，但峰值 RMS (${t.micPeakRms.toStringAsFixed(4)}) 低于 VAD 阈值 (${t.vadSpeechThreshold.toStringAsFixed(4)})，因此尚未切出语音段。'
                      : 'Hint: PCM frames are arriving, but peak RMS (${t.micPeakRms.toStringAsFixed(4)}) is below the VAD threshold (${t.vadSpeechThreshold.toStringAsFixed(4)}), so no segments were emitted yet.',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3. STT & Native FFI Card
        _DiagCard(
          title: isZh
              ? '3. 语音转写 (STT) 与本地 FFI 引擎'
              : '3. STT Pipeline & Native FFI',
          trailing: Wrap(
            spacing: 6,
            children: [
              VbStatusBadge(
                label: t.sttActiveBackend,
                tone: t.sttSegmentsSucceeded > 0
                    ? VbTone.success
                    : (t.sttSegmentsFailed > 0
                          ? VbTone.danger
                          : VbTone.neutral),
                compact: true,
              ),
              VbButton(
                label: isZh ? '重探 FFI' : 'Re-probe FFI',
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.xs,
                loading: _probingFfi,
                onPressed: _probingFfi ? null : () => _handleReprobeFfi(isZh),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _KvGrid(
                items: [
                  _KvItem(
                    isZh ? 'ASR 模型' : 'ASR Model',
                    '${t.activeAsrModelId} (${t.activeAsrModelExists ? (isZh ? '文件就绪' : 'Ready') : (isZh ? '未下载' : 'Missing')})',
                    tone: t.activeAsrModelExists
                        ? VbTone.success
                        : VbTone.warning,
                  ),
                  _KvItem(
                    isZh ? '后端模式 / 队列' : 'Mode / Queue',
                    txf('{0} · queue {1} · in flight {2}', [
                      t.sttBackendMode,
                      t.sttQueueDepth,
                      t.sttInFlight,
                    ]),
                  ),
                  _KvItem(
                    isZh ? '成功 / 空 / 失败 / 回退' : 'OK / Empty / Fail / Fallback',
                    '${t.sttSegmentsSucceeded} / ${t.sttSegmentsEmpty} / ${t.sttSegmentsFailed} / ${t.sttFallbackCount}',
                    tone: t.sttSegmentsFailed > 0
                        ? VbTone.danger
                        : VbTone.neutral,
                  ),
                  _KvItem(
                    isZh ? '最近耗时 / 引擎' : 'Last Latency / Engine',
                    '${t.lastSttLatencyMs} ms · ${t.lastSttEngine ?? '-'}',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${isZh ? 'FFI 状态：' : 'FFI Status: '}${t.ffiSummary}',
                style: VoxbarTypography.mono(
                  fontSize: VbFont.caption,
                  color: colors.inkSecondary,
                ),
              ),
              if (t.ffiErrors.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final entry in t.ffiErrors.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _AlertStrip(
                      tone: VbTone.warning,
                      message: 'FFI[${entry.key}]: ${entry.value}',
                    ),
                  ),
              ],
              if (t.lastSttError != null && t.lastSttError!.isNotEmpty) ...[
                const SizedBox(height: 8),
                _AlertStrip(
                  tone: VbTone.danger,
                  message:
                      '${isZh ? '最近 STT 错误：' : 'Last STT error: '}${t.lastSttError}',
                ),
              ],
              if (hasHttpBackoff) ...[
                const SizedBox(height: 8),
                _AlertStrip(
                  tone: VbTone.info,
                  message: isZh
                      ? '本地 HTTP 端口冷却中（避免 20s 卡顿）：${t.localHttpBackoffSummary}'
                      : 'Local HTTP endpoint in cooldown (avoiding 20s hangs): ${t.localHttpBackoffSummary}',
                  trailing: VbButton(
                    label: isZh ? '重置冷却' : 'Reset',
                    variant: VbButtonVariant.secondary,
                    size: VbButtonSize.xs,
                    onPressed: () {
                      state.liveTranscription.resetHttpBackoff();
                      VbToast.show(
                        context,
                        isZh ? '已清除本地 HTTP 退避状态' : 'Cleared local HTTP backoff',
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 4. Stop Session Trace Card
        _DiagCard(
          title: isZh ? '4. 最近一次停止录音耗时追踪' : '4. Last Stop-Session Trace',
          trailing: stopTrace != null
              ? VbStatusBadge(
                  label: txf('UI {0} ms · total {1} ms', [
                    stopTrace.uiUnlockMs,
                    stopTrace.totalMs,
                  ]),
                  tone: stopTrace.uiUnlockMs <= 500
                      ? VbTone.success
                      : VbTone.warning,
                  compact: true,
                )
              : null,
          child: stopTrace == null
              ? Text(
                  isZh ? '尚无停止录音记录。完成一次录音后，此处会展示每一步的精确耗时。' : 'No completed stop trace yet. Finish a recording to see per-step durations.',
                  style: TextStyle(
                    fontSize: VbFont.label,
                    color: colors.inkMuted,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final e in stopTrace.stepDurationsMs.entries)
                          VbStatusBadge(
                            label: '${tx(e.key)}: ${e.value} ms',
                            tone: e.value > 1500
                                ? VbTone.warning
                                : VbTone.neutral,
                            compact: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      stopTrace.audioRetained &&
                              (stopTrace.savedAudioPath?.isNotEmpty ?? false)
                          ? '${isZh ? '已保留录音 WAV：' : 'Retained WAV: '}${stopTrace.savedAudioPath}'
                          : (isZh
                                ? '未保留本地 WAV 录音（可于下方“录音对照”或设置中开启）'
                                : 'Local WAV not retained (enable in Audio WAV tab or Settings)'),
                      style: VoxbarTypography.mono(
                        fontSize: VbFont.caption,
                        color: colors.inkSecondary,
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 14),
        _performanceCard(state, isZh),
      ],
    );
  }

  /// Where the recording's time goes: live while recording, else the last
  /// recording's.
  Widget _performanceCard(AppState state, bool isZh) {
    final live = state.liveTranscription;
    final r = live.perf.isRunning ? live.perf.snapshot() : live.lastPerformance;
    return _DiagCard(
      title: tx('5. Performance'),
      trailing: r == null
          ? null
          : VbStatusBadge(
              label: live.perf.isRunning
                  ? tx('Recording')
                  : tx('Last recording'),
              tone: VbTone.neutral,
              compact: true,
            ),
      child: r == null
          ? Text(
              tx(
                'Record to see the CPU, speech decoding and UI time it takes.',
              ),
              style: TextStyle(
                fontSize: VbFont.label,
                color: context.vox.inkMuted,
              ),
            )
          : _KvGrid(
              items: [
                _KvItem(
                  tx('CPU per minute'),
                  r.cpuPerMinute == null
                      ? '–'
                      : '${r.cpuPerMinute!.toStringAsFixed(1)} s',
                ),
                _KvItem(
                  tx('Speech decoded'),
                  '×${r.decodeMultiplier.toStringAsFixed(2)}',
                  tone: r.decodeMultiplier > 2.5
                      ? VbTone.warning
                      : VbTone.neutral,
                ),
                _KvItem(
                  tx('Speech to text'),
                  '${r.textLatencyP50Ms} / ${r.textLatencyP95Ms} ms',
                  tone: r.textLatencyP95Ms > 3000
                      ? VbTone.warning
                      : VbTone.neutral,
                ),
                _KvItem(
                  tx('UI frames'),
                  '${r.uiFramesPerSecond.toStringAsFixed(1)}/s',
                ),
                _KvItem(
                  tx('Audio work on UI'),
                  '${(r.frameWorkShare * 100).toStringAsFixed(1)}% · '
                  '${r.frameWorkMaxMs.toStringAsFixed(1)} ms',
                  tone: r.frameWorkMaxMs > 16 ? VbTone.warning : VbTone.neutral,
                ),
                _KvItem(
                  tx('UI delay'),
                  '${r.loopLagP95Ms} / ${r.loopLagMaxMs} ms',
                  tone: r.loopLagP95Ms > 50 ? VbTone.warning : VbTone.neutral,
                ),
              ],
            ),
    );
  }

  Widget _buildAudioTab(BuildContext context, AppState state, bool isZh) {
    final colors = context.vox;
    final availableSessions = state.meetings.sessions
        .where((s) => !s.isTrashed)
        .toList(growable: false);
    final selected = _selectedSessionId != null
        ? state.meetings.getSessionById(_selectedSessionId)
        : (availableSessions.isNotEmpty ? availableSessions.first : null);
    final inspection = _wavInspection;
    final turns = selected != null
        ? state.meetings.visibleTurnsForSession(selected.id)
        : const <TranscriptTurn>[];
    final pb = state.live.playback.value;
    final isPlayingThis =
        selected != null &&
        selected.audioFilePath != null &&
        pb.audioPath == selected.audioFilePath &&
        pb.isPlaying;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        // Audio retention policy card
        _DiagCard(
          title: isZh ? '录音保留策略' : 'Local Audio Retention',
          child: Column(
            children: [
              VbSwitchTile(
                value: state.settings.keepAudioLocally,
                onChanged: (v) {
                  state.settingsController.updateSettings(
                    state.settings.copyWith(keepAudioLocally: v),
                  );
                },
                title: isZh ? '保留本地录音 WAV 文件' : 'Keep local WAV recordings',
                subtitle: isZh ? '开启后每次录音都会保留 16kHz PCM WAV，便于回放、对照排查和重新转写' : 'Retains a 16kHz PCM WAV per session for playback, troubleshooting, and re-transcription',
              ),
              Divider(height: 1, color: colors.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      isZh ? '自动清理周期' : 'Auto-prune retention',
                      style: TextStyle(
                        fontSize: VbFont.body,
                        fontWeight: FontWeight.w500,
                        color: colors.ink,
                      ),
                    ),
                    VbSelect<int>(
                      value:
                          const [
                            0,
                            7,
                            30,
                            90,
                          ].contains(state.settings.audioRetentionDays)
                          ? state.settings.audioRetentionDays
                          : 0,
                      options: [
                        VbSelectOption(
                          value: 0,
                          label: isZh ? '永久保留' : 'Keep forever',
                        ),
                        VbSelectOption(
                          value: 7,
                          label: isZh ? '保留 7 天' : '7 days',
                        ),
                        VbSelectOption(
                          value: 30,
                          label: isZh ? '保留 30 天' : '30 days',
                        ),
                        VbSelectOption(
                          value: 90,
                          label: isZh ? '保留 90 天' : '90 days',
                        ),
                      ],
                      onChanged: (days) {
                        state.settingsController.updateSettings(
                          state.settings.copyWith(audioRetentionDays: days),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Selected session WAV inspector
        _DiagCard(
          title: isZh ? '会话录音检查与对照转写' : 'Session WAV Inspector & Re-transcribe',
          trailing: selected != null
              ? VbButton(
                  label: isZh ? '重新检测' : 'Re-inspect',
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.xs,
                  loading: _inspectingWav,
                  onPressed: _inspectingWav
                      ? null
                      : () => _refreshWavInspection(selected.id),
                )
              : null,
          child: availableSessions.isEmpty
              ? Text(
                  isZh ? '暂无会话记录。' : 'No sessions yet.',
                  style: TextStyle(
                    fontSize: VbFont.body,
                    color: colors.inkMuted,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          isZh ? '选择会话：' : 'Session:',
                          style: TextStyle(
                            fontSize: VbFont.label,
                            fontWeight: FontWeight.w600,
                            color: colors.inkSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: VbSelect<String>(
                            value: selected!.id,
                            options: [
                              for (final s in availableSessions.take(30))
                                VbSelectOption<String>(
                                  value: s.id,
                                  label:
                                      '${s.title.trim().isEmpty ? (isZh ? '未命名会议' : 'Untitled') : s.title.trim()}${(s.audioFilePath?.isNotEmpty ?? false) ? ' · WAV' : ''}',
                                ),
                            ],
                            onChanged: (id) {
                              setState(() {
                                _selectedSessionId = id;
                                _wavInspection = null;
                              });
                              _refreshWavInspection(id);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_inspectingWav)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else if (inspection == null || !inspection.exists)
                      _AlertStrip(
                        tone: VbTone.neutral,
                        message: isZh
                            ? '此会话暂无本地 WAV 文件（可能尚未录音，或当时关闭了“保留本地录音”）。'
                            : 'No saved WAV file for this session (either not recorded yet or local retention was off).',
                      )
                    else ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          VbStatusBadge(
                            label: inspection.hasAudibleSignal
                                ? (isZh
                                      ? '检测到有效音频信号'
                                      : 'Audible signal present')
                                : (isZh ? '音频接近静音' : 'Near-silent audio'),
                            tone: inspection.hasAudibleSignal
                                ? VbTone.success
                                : VbTone.warning,
                            compact: true,
                          ),
                          VbStatusBadge(
                            label: inspection.humanSize,
                            compact: true,
                          ),
                          VbStatusBadge(
                            label: txf('{0}s · {1} Hz · {2} ch', [
                              inspection.durationSeconds.toStringAsFixed(1),
                              inspection.sampleRate,
                              inspection.channels,
                            ]),
                            compact: true,
                          ),
                          VbStatusBadge(
                            label: txf('RMS avg {0} · peak {1}', [
                              inspection.avgRms.toStringAsFixed(4),
                              inspection.peakRms.toStringAsFixed(4),
                            ]),
                            compact: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        inspection.path,
                        style: VoxbarTypography.mono(
                          fontSize: 11,
                          color: colors.inkMuted,
                        ),
                      ),
                      if (inspection.error != null) ...[
                        const SizedBox(height: 8),
                        _AlertStrip(
                          tone: VbTone.danger,
                          message: inspection.error!,
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          VbButton(
                            label: isPlayingThis
                                ? (isZh ? '暂停回放' : 'Pause WAV')
                                : (isZh ? '播放录音' : 'Play WAV'),
                            icon: isPlayingThis
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            variant: VbButtonVariant.primary,
                            size: VbButtonSize.sm,
                            onPressed: () =>
                                state.recording.toggleAudioPlayback(selected),
                          ),
                          VbButton(
                            label: isZh ? '用当前模型重新转写' : 'Re-transcribe WAV',
                            icon: Icons.refresh_rounded,
                            variant: VbButtonVariant.secondary,
                            size: VbButtonSize.sm,
                            loading: _retranscribing,
                            onPressed: _retranscribing
                                ? null
                                : () => _handleRetranscribe(
                                    selected,
                                    replaceExisting: turns.isEmpty,
                                    isZh: isZh,
                                  ),
                          ),
                          VbButton(
                            label: isZh ? '定位文件' : 'Show in Folder',
                            icon: Icons.folder_open_rounded,
                            variant: VbButtonVariant.ghost,
                            size: VbButtonSize.sm,
                            onPressed: () => state.recording
                                .openRecordingsFolder(sessionId: selected.id),
                          ),
                        ],
                      ),
                      if (pb.audioPath == selected.audioFilePath &&
                          pb.durationMs > 0) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Text(
                              _formatMs(pb.positionMs),
                              style: VoxbarTypography.mono(
                                fontSize: 11,
                                color: colors.inkSecondary,
                              ),
                            ),
                            Expanded(
                              child: Slider(
                                value: pb.progress,
                                onChanged: (ratio) {
                                  final sec = ((pb.durationMs * ratio) / 1000)
                                      .round();
                                  state.recording.seekAudioPlaybackSeconds(sec);
                                },
                              ),
                            ),
                            Text(
                              _formatMs(pb.durationMs),
                              style: VoxbarTypography.mono(
                                fontSize: 11,
                                color: colors.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                    const SizedBox(height: 12),
                    Divider(height: 1, color: colors.border),
                    const SizedBox(height: 10),
                    Text(
                      isZh
                          ? '当前会话逐字稿对照（共 ${turns.length} 条）'
                          : 'Transcript comparison (${turns.length} turn(s))',
                      style: TextStyle(
                        fontSize: VbFont.label,
                        fontWeight: FontWeight.w600,
                        color: colors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (turns.isEmpty)
                      Text(
                        isZh
                            ? '暂无转写文本。如果上方“检测到有效音频信号”，点击“用当前模型重新转写”即可验证是采集问题还是转写模型/端点问题。'
                            : 'No transcript turns yet. If the WAV has an audible signal above, click "Re-transcribe WAV" to isolate capture vs STT.',
                        style: TextStyle(
                          fontSize: VbFont.small,
                          height: 1.45,
                          color: colors.inkMuted,
                        ),
                      )
                    else
                      for (final turn in turns.take(6))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '[${_formatMs(turn.startSeconds * 1000)}] ${turn.speakerName}: ${turn.text}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: VbFont.label,
                              color: colors.inkSecondary,
                            ),
                          ),
                        ),
                  ],
                ),
        ),
      ],
    );
  }

  /// What the user's recent operations did (cloud requests, downloads,
  /// imports, sync…), newest first, with the reference support needs.
  Widget _buildOperationsTab(BuildContext context, bool isZh) {
    final colors = context.vox;
    final spans = OpTrace.recent.reversed.toList();
    if (spans.isEmpty) {
      return Center(
        child: VbEmptyState(
          icon: Icons.timeline_rounded,
          title: tx('No operations yet'),
          subtitle: tx(
            'Cloud AI requests, downloads, imports, exports and syncs appear here with how they went.',
          ),
        ),
      );
    }
    String clock(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      itemCount: spans.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: colors.border),
      itemBuilder: (context, i) {
        final span = spans[i];
        final ref = span.requestId;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(
                  clock(span.start),
                  style: VoxbarTypography.mono(
                    fontSize: VbFont.caption,
                    color: colors.inkMuted,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  '${span.area} · ${span.name}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: VbFont.body, color: colors.ink),
                ),
              ),
              VbStatusBadge(
                label: span.failed
                    ? (span.error ?? tx('Failed'))
                    : '${span.duration.inMilliseconds} ms',
                tone: span.failed ? VbTone.danger : VbTone.success,
                compact: true,
              ),
              if (ref != null) ...[
                const SizedBox(width: 6),
                VbIconButton(
                  icon: Icons.content_copy_rounded,
                  tooltip: txf('Copy reference {0}', [ref]),
                  onPressed: () => Clipboard.setData(ClipboardData(text: ref)),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildLogsTab(
    BuildContext context,
    DiagnosticsService diag,
    bool isZh,
  ) {
    final colors = context.vox;
    final all = diag.entries;
    final q = _logSearch.trim().toLowerCase();
    final filtered = all
        .where((e) {
          if (_levelFilter != null && e.level != _levelFilter) return false;
          if (_categoryFilter != 'all' && e.category != _categoryFilter) {
            return false;
          }
          if (q.isNotEmpty) {
            final line = e.formatLine().toLowerCase();
            if (!line.contains(q)) return false;
          }
          return true;
        })
        .toList(growable: false);

    final categories = <String>[
      'all',
      'audio',
      'vad',
      'stt',
      'ffi',
      'stop',
      'diagnostics',
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: VbInput(
                      controller: _logSearchController,
                      onChanged: (v) => setState(() => _logSearch = v),
                      hint: isZh ? '搜索日志关键字…' : 'Search logs…',
                      prefixIcon: Icons.search_rounded,
                      showClear: true,
                      onClear: () => setState(() => _logSearch = ''),
                    ),
                  ),
                  const SizedBox(width: 8),
                  VbButton(
                    label: isZh ? '清空' : 'Clear',
                    icon: Icons.delete_sweep_outlined,
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.sm,
                    onPressed: () => diag.clearLogs(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _FilterChipButton(
                    label: isZh ? '全部级别' : 'All Levels',
                    selected: _levelFilter == null,
                    onTap: () => setState(() => _levelFilter = null),
                  ),
                  for (final level in DiagLevel.values)
                    _FilterChipButton(
                      label: level.tag,
                      selected: _levelFilter == level,
                      onTap: () => setState(() => _levelFilter = level),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cat in categories)
                    _FilterChipButton(
                      label: cat == 'all' ? (isZh ? '全部分类' : 'all') : cat,
                      selected: _categoryFilter == cat,
                      onTap: () => setState(() => _categoryFilter = cat),
                    ),
                ],
              ),
            ],
          ),
        ),
        Divider(height: 1, color: colors.border),
        Expanded(
          child: filtered.isEmpty
              ? VbEmptyState(
                  icon: Icons.terminal_rounded,
                  title: isZh ? '暂无匹配的日志条目' : 'No matching log entries',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    // Newest first so latest issues are immediately visible.
                    final entry = filtered[filtered.length - 1 - index];
                    final tone = switch (entry.level) {
                      DiagLevel.error => VbTone.danger,
                      DiagLevel.warn => VbTone.warning,
                      DiagLevel.info => VbTone.info,
                      DiagLevel.debug => VbTone.neutral,
                    };
                    final line = entry.formatLine();
                    return InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: line));
                        VbToast.show(
                          context,
                          isZh ? '已复制该条日志' : 'Copied log entry',
                        );
                      },
                      borderRadius: BorderRadius.circular(VbRadius.xs),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.canvas,
                          borderRadius: BorderRadius.circular(VbRadius.xs),
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            VbStatusBadge(
                              label: entry.level.tag,
                              tone: tone,
                              compact: true,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: SelectableText(
                                line,
                                style: VoxbarTypography.mono(
                                  fontSize: 11.2,
                                  height: 1.4,
                                  color: colors.ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static String _formatMs(int ms) {
    final totalSeconds = (ms / 1000).floor().clamp(0, 86400);
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _DiagCard extends StatelessWidget {
  const _DiagCard({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: VbFont.bodyStrong,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _KvItem {
  const _KvItem(this.label, this.value, {this.tone = VbTone.neutral});

  final String label;
  final String value;
  final VbTone tone;
}

class _KvGrid extends StatelessWidget {
  const _KvGrid({required this.items});

  final List<_KvItem> items;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final item in items)
          SizedBox(
            width: 340,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.inkMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: VoxbarTypography.mono(
                    fontSize: VbFont.small,
                    fontWeight: FontWeight.w500,
                    color: item.tone == VbTone.neutral
                        ? colors.ink
                        : vbTonePalette(colors, item.tone).fg,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _RmsBar extends StatelessWidget {
  const _RmsBar({
    required this.label,
    required this.current,
    required this.peak,
    required this.threshold,
  });

  final String label;
  final double current;
  final double peak;
  final double threshold;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final norm = (current * 8.0).clamp(0.0, 1.0);
    final aboveGate = current >= threshold;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: VbFont.caption,
                  color: colors.inkSecondary,
                ),
              ),
            ),
            Text(
              txf('now {0} · peak {1}', [
                current.toStringAsFixed(4),
                peak.toStringAsFixed(4),
              ]),
              style: VoxbarTypography.mono(
                fontSize: 11,
                color: aboveGate ? colors.decisionGreen : colors.inkMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: norm,
            minHeight: 6,
            backgroundColor: colors.elevated,
            valueColor: AlwaysStoppedAnimation<Color>(
              aboveGate ? colors.decisionGreen : colors.olive,
            ),
          ),
        ),
      ],
    );
  }
}

class _AlertStrip extends StatelessWidget {
  const _AlertStrip({required this.tone, required this.message, this.trailing});

  final VbTone tone;
  final String message;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final p = vbTonePalette(colors, tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.bg,
        borderRadius: BorderRadius.circular(VbRadius.sm),
        border: Border.all(color: p.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: SelectableText(
              message,
              style: TextStyle(
                fontSize: VbFont.small,
                color: p.fg,
                height: 1.4,
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? colors.olive : colors.elevated,
          borderRadius: BorderRadius.circular(VbRadius.pill),
          border: Border.all(color: selected ? colors.olive : colors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: VbFont.caption,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.onAccent : colors.inkSecondary,
          ),
        ),
      ),
    );
  }
}

/// Compact inline WAV playback & troubleshooting strip embedded directly in
/// a meeting note whenever a local WAV recording is retained on disk.
class WorkspaceSessionAudioStrip extends StatefulWidget {
  const WorkspaceSessionAudioStrip({
    super.key,
    required this.state,
    required this.session,
    required this.isZh,
    required this.onOpenDiagnostics,
  });

  final AppState state;
  final SessionRecord session;
  final bool isZh;
  final VoidCallback onOpenDiagnostics;

  @override
  State<WorkspaceSessionAudioStrip> createState() =>
      _WorkspaceSessionAudioStripState();
}

class _WorkspaceSessionAudioStripState
    extends State<WorkspaceSessionAudioStrip> {
  bool _retranscribing = false;
  bool _fileExists = false;
  int _fileBytes = 0;

  @override
  void initState() {
    super.initState();
    _checkFile();
  }

  @override
  void didUpdateWidget(covariant WorkspaceSessionAudioStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.audioFilePath != widget.session.audioFilePath ||
        oldWidget.session.status != widget.session.status) {
      _checkFile();
    }
  }

  Future<void> _checkFile() async {
    final path = widget.session.audioFilePath;
    if (path == null || path.isEmpty) {
      if (mounted) {
        setState(() {
          _fileExists = false;
          _fileBytes = 0;
        });
      }
      return;
    }
    try {
      final f = File(path);
      final exists = await f.exists();
      final size = exists ? await f.length() : 0;
      if (mounted) {
        setState(() {
          _fileExists = exists;
          _fileBytes = size;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!_fileExists) return const SizedBox.shrink();
    final colors = context.vox;
    final state = widget.state;
    final session = widget.session;
    final isZh = widget.isZh;
    final pb = state.live.playback.value;
    final isThisAudio =
        session.audioFilePath != null && pb.audioPath == session.audioFilePath;
    final isPlaying = isThisAudio && pb.isPlaying;
    final turns = state.meetings.visibleTurnsForSession(session.id);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.canvas,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              VbIconButton(
                icon: isPlaying
                    ? Icons.pause_circle_filled_rounded
                    : Icons.play_circle_fill_rounded,
                tooltip: isPlaying
                    ? (isZh ? '暂停录音回放' : 'Pause recording')
                    : (isZh ? '播放本地录音 WAV' : 'Play local WAV recording'),
                onPressed: () => state.recording.toggleAudioPlayback(session),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isZh ? '本地录音' : 'Recording',
                    style: TextStyle(
                      fontSize: VbFont.label,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  Text(
                    '${_WorkspaceDiagnosticsSheetState._formatBytes(_fileBytes)}'
                    '${session.durationSeconds > 0 ? ' · ${_WorkspaceDiagnosticsSheetState._formatMs(session.durationSeconds * 1000)}' : ''}',
                    style: VoxbarTypography.mono(
                      fontSize: 11,
                      color: colors.inkMuted,
                    ),
                  ),
                ],
              ),
              VbButton(
                label: isZh ? '重新转写' : 'Re-transcribe',
                icon: Icons.refresh_rounded,
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.xs,
                loading: _retranscribing,
                onPressed: _retranscribing
                    ? null
                    : () async {
                        if (turns.isNotEmpty) {
                          final ok = await VbNative.confirm(
                            context,
                            title: isZh
                                ? '重新转写这段录音？'
                                : 'Re-transcribe the recording?',
                            message: isZh
                                ? '用当前语音模型重新转写，替换现有的 ${turns.length} 段文字。'
                                : 'The current speech model transcribes it again and replaces the ${turns.length} transcript line(s).',
                            confirmLabel: isZh ? '重新转写' : 'Re-transcribe',
                          );
                          if (ok != true || !context.mounted) return;
                        }
                        setState(() => _retranscribing = true);
                        try {
                          final count = await state.recording
                              .retranscribeSessionAudio(
                                session.id,
                                replaceExisting: true,
                              );
                          if (!context.mounted) return;
                          VbToast.show(
                            context,
                            count > 0
                                ? (isZh
                                      ? '已从录音 WAV 转写出 $count 段文字'
                                      : 'Transcribed $count segment(s) from WAV')
                                : (isZh
                                      ? '未识别到语音段落，可打开诊断面板检查 RMS'
                                      : 'No speech detected — open Diagnostics to inspect RMS'),
                            tone: count > 0 ? VbTone.success : VbTone.warning,
                          );
                        } finally {
                          if (mounted) setState(() => _retranscribing = false);
                        }
                      },
              ),
              // Troubleshooting and file folders: computer tools.
              if (DeviceKind.isComputer) ...[
                VbButton(
                  label: isZh ? '检查/排错' : 'Inspect',
                  icon: Icons.bug_report_outlined,
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.xs,
                  onPressed: widget.onOpenDiagnostics,
                ),
                VbIconButton(
                  icon: Icons.folder_open_rounded,
                  tooltip: isZh ? '在文件夹中显示 WAV' : 'Show WAV in folder',
                  onPressed: () => state.recording.openRecordingsFolder(
                    sessionId: session.id,
                  ),
                ),
              ],
              VbIconButton(
                icon: Icons.delete_outline_rounded,
                tooltip: isZh ? '仅删除本地音频文件' : 'Delete local WAV only',
                onPressed: () async {
                  final ok = await VbNative.confirm(
                    context,
                    title: isZh ? '删除这段录音？' : 'Delete the recording?',
                    message: isZh ? '只删除音频文件，笔记和转写会保留。删除后无法回放或重新转写。' : 'Only the audio file is deleted; the notes and transcript stay. You can no longer play or re-transcribe it.',
                    confirmLabel: isZh ? '删除' : 'Delete',
                    destructive: true,
                  );
                  if (ok != true) return;
                  await state.recording.deleteSessionAudio(session.id);
                  await _checkFile();
                  if (!context.mounted) return;
                  VbToast.show(
                    context,
                    isZh ? '已删除此会话的本地 WAV 音频' : 'Deleted local WAV audio',
                  );
                },
              ),
            ],
          ),
          if (isThisAudio && pb.durationMs > 0) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  _WorkspaceDiagnosticsSheetState._formatMs(pb.positionMs),
                  style: VoxbarTypography.mono(
                    fontSize: VbFont.micro,
                    color: colors.inkSecondary,
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: pb.progress,
                    onChanged: (ratio) {
                      final sec = ((pb.durationMs * ratio) / 1000).round();
                      state.recording.seekAudioPlaybackSeconds(sec);
                    },
                  ),
                ),
                Text(
                  _WorkspaceDiagnosticsSheetState._formatMs(pb.durationMs),
                  style: VoxbarTypography.mono(
                    fontSize: VbFont.micro,
                    color: colors.inkSecondary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
