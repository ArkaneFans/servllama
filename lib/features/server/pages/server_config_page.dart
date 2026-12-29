import 'package:servllama/shared/widgets/app_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:servllama/core/models/inference_engine.dart';
import 'package:servllama/core/models/server_launch_settings.dart';
import 'package:provider/provider.dart';
import 'package:servllama/core/providers/server_config_provider.dart';
import 'package:servllama/core/providers/engine_runtime_provider.dart';
import 'package:servllama/core/services/server_custom_args_parser.dart';
import 'package:servllama/core/services/server_environment_parser.dart';
import 'package:servllama/features/server/widgets/llama_cpp_backend_settings.dart';
import 'package:servllama/features/server/widgets/mnn_backend_settings.dart';
import 'package:servllama/shared/l10n/runtime_labels.dart';
import 'package:servllama/shared/widgets/app_message.dart';
import 'package:servllama/shared/widgets/async_action.dart';
import 'package:servllama/shared/widgets/outlined_text_setting.dart';
import 'package:servllama/shared/widgets/segmented_setting.dart';
import 'package:servllama/shared/widgets/settings_section.dart';
import 'package:servllama/shared/widgets/settings_tile_list.dart';
import 'package:servllama/shared/widgets/slider_number_setting.dart';
import 'package:servllama/shared/widgets/switch_setting_tile.dart';
import 'package:servllama/shared/widgets/engine_badge.dart';
import 'package:servllama/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

class ServerConfigPage extends StatelessWidget {
  const ServerConfigPage({super.key, this.provider});

  final ServerConfigProvider? provider;

  @override
  Widget build(BuildContext context) {
    final provider = this.provider;
    if (provider != null) {
      return ChangeNotifierProvider<ServerConfigProvider>.value(
        value: provider,
        child: const _ServerConfigView(),
      );
    }

    if (context.read<ServerConfigProvider?>() != null) {
      return const _ServerConfigView();
    }

    return ChangeNotifierProvider<ServerConfigProvider>(
      create: (_) => ServerConfigProvider(),
      child: const _ServerConfigView(),
    );
  }
}

class _ServerConfigView extends StatefulWidget {
  const _ServerConfigView();

  @override
  State<_ServerConfigView> createState() => _ServerConfigViewState();
}

class _ServerConfigViewState extends State<_ServerConfigView> {
  bool _previewingCommand = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final configProvider = context.read<ServerConfigProvider>();
      if (!configProvider.hasCompletedInitialLoad) {
        await configProvider.load();
      }
      if (!mounted) {
        return;
      }
      await _syncEndpoint(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<ServerConfigProvider>(
      builder: (context, provider, _) {
        final l10n = context.l10n;
        final customArgsError = provider.customArgsError;
        final customEnvironmentError = provider.customEnvironmentError;
        final activeEngine = context
            .select<EngineRuntimeProvider, InferenceEngine>(
              (runtime) => runtime.activeEngine,
            );
        return AppScaffold(
          appBar: AppBar(title: Text(l10n.serverConfigTitle)),
          body: !provider.hasCompletedInitialLoad
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: EngineBadge(engine: activeEngine),
                                ),
                                if (provider.listenMode ==
                                        ServerListenMode.allInterfaces &&
                                    provider.apiKey.trim().isEmpty) ...[
                                  const SizedBox(height: 10),
                                  NoticeBanner(
                                    key: const Key(
                                      'server_config_open_access_warning',
                                    ),
                                    tone: StatusTone.warning,
                                    icon: Icons.security_rounded,
                                    message: l10n.serverOpenAccessWarning,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (activeEngine == InferenceEngine.mnn) ...[
                            const MnnBackendSettings(),
                            const SizedBox(height: 18),
                          ],
                          if (activeEngine == InferenceEngine.llamaCpp) ...[
                            const LlamaCppBackendSettings(),
                            const SizedBox(height: 18),
                          ],
                          SettingsSection(
                            title: l10n.serverConfigSectionNetwork,
                            child: SettingsTileList(
                              children: [
                                SegmentedSetting<ServerListenMode>(
                                  label: l10n.serverConfigListenMode,
                                  description:
                                      l10n.serverConfigListenModeDescription,
                                  value: provider.listenMode,
                                  options: [
                                    SegmentedSettingOption(
                                      value: ServerListenMode.localhost,
                                      label: l10n.serverConfigListenLocalhost,
                                    ),
                                    SegmentedSettingOption(
                                      value: ServerListenMode.allInterfaces,
                                      label:
                                          l10n.serverConfigListenAllInterfaces,
                                    ),
                                  ],
                                  onChanged: (value) async {
                                    await provider.updateListenMode(value);
                                    if (!context.mounted) {
                                      return;
                                    }
                                    await _syncEndpoint(context);
                                  },
                                ),
                                OutlinedTextSetting(
                                  label: l10n.serverConfigPort,
                                  description: l10n.serverConfigPortDescription,
                                  hintText: '8080',
                                  value: '${provider.port}',
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  onChanged: (value) async {
                                    final parsedValue = int.tryParse(value);
                                    if (parsedValue != null) {
                                      await provider.updatePort(parsedValue);
                                      if (!context.mounted) {
                                        return;
                                      }
                                      await _syncEndpoint(context);
                                    }
                                  },
                                ),
                                OutlinedTextSetting(
                                  label: l10n.serverConfigApiKey,
                                  description:
                                      l10n.serverConfigApiKeyDescription,
                                  hintText: l10n.commonOptional,
                                  value: provider.apiKey,
                                  onChanged: (value) async {
                                    await provider.updateApiKey(value);
                                    if (context.mounted) {
                                      await _syncEndpoint(context);
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (activeEngine == InferenceEngine.mnn) ...[
                            const SizedBox(height: 18),
                            const MnnRuntimeSettings(),
                          ],
                          if (activeEngine == InferenceEngine.llamaCpp) ...[
                            const SizedBox(height: 18),
                            SettingsSection(
                              title: l10n.serverConfigSectionInference,
                              child: SettingsTileList(
                                children: [
                                  SliderNumberSetting(
                                    label: l10n.serverConfigContextSize,
                                    description:
                                        l10n.serverConfigContextSizeDescription,
                                    value: provider.contextSize,
                                    min: ServerLaunchSettings.minContextSize,
                                    max: ServerLaunchSettings.maxContextSize,
                                    divisions: _contextSizeDivisions,
                                    onChanged: (value) =>
                                        provider.updateContextSize(
                                          _roundToStep(value, _contextSizeStep),
                                        ),
                                  ),
                                  SliderNumberSetting(
                                    label: l10n.serverConfigBatchSize,
                                    description:
                                        l10n.serverConfigBatchSizeDescription,
                                    value: provider.batchSize,
                                    min: 32,
                                    max: 4096,
                                    divisions: 127,
                                    onChanged: (value) =>
                                        provider.updateBatchSize(
                                          _roundToStep(value, 32),
                                        ),
                                  ),
                                  SliderNumberSetting(
                                    label: l10n.serverConfigImageMaxTokens,
                                    description: l10n
                                        .serverConfigImageMaxTokensDescription,
                                    value: provider.imageMaxTokens,
                                    min: 128,
                                    max: 4096,
                                    divisions: 31,
                                    onChanged: (value) =>
                                        provider.updateImageMaxTokens(
                                          _roundToStep(value, 128),
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            SettingsSection(
                              title: l10n.serverConfigSectionPerformance,
                              child: SettingsTileList(
                                children: [
                                  SliderNumberSetting(
                                    label: l10n.serverConfigCpuThreads,
                                    description:
                                        l10n.serverConfigCpuThreadsDescription,
                                    value: provider.cpuThreads,
                                    min: 1,
                                    max: 8,
                                    divisions: 7,
                                    onChanged: provider.updateCpuThreads,
                                  ),
                                  SliderNumberSetting(
                                    label: l10n.serverConfigParallelSlots,
                                    description: l10n
                                        .serverConfigParallelSlotsDescription,
                                    value: provider.parallelSlots,
                                    min: 1,
                                    max: 8,
                                    divisions: 7,
                                    onChanged: provider.updateParallelSlots,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            SettingsSection(
                              title: l10n.serverConfigSectionAdvanced,
                              child: SettingsTileList(
                                children: [
                                  SegmentedSetting<FlashAttentionMode>(
                                    label: l10n.serverConfigFlashAttention,
                                    description: l10n
                                        .serverConfigFlashAttentionDescription,
                                    value: provider.flashAttentionMode,
                                    options: [
                                      SegmentedSettingOption(
                                        value: FlashAttentionMode.auto,
                                        label: l10n.commonAuto,
                                      ),
                                      SegmentedSettingOption(
                                        value: FlashAttentionMode.enabled,
                                        label: l10n.commonEnable,
                                      ),
                                      SegmentedSettingOption(
                                        value: FlashAttentionMode.disabled,
                                        label: l10n.commonDisable,
                                      ),
                                    ],
                                    onChanged:
                                        provider.updateFlashAttentionMode,
                                  ),
                                  _ServerDropdownSetting<KvCacheType>(
                                    key: const Key(
                                      'server_config_cache_type_k',
                                    ),
                                    label: l10n.serverConfigCacheTypeK,
                                    description:
                                        l10n.serverConfigCacheTypeKDescription,
                                    value: provider.cacheTypeK,
                                    items: [
                                      for (final type in KvCacheType.values)
                                        DropdownMenuItem(
                                          value: type,
                                          child: Text(type.cliValue),
                                        ),
                                    ],
                                    onChanged: provider.updateCacheTypeK,
                                  ),
                                  _ServerDropdownSetting<KvCacheType>(
                                    key: const Key(
                                      'server_config_cache_type_v',
                                    ),
                                    label: l10n.serverConfigCacheTypeV,
                                    description:
                                        l10n.serverConfigCacheTypeVDescription,
                                    value: provider.cacheTypeV,
                                    items: [
                                      for (final type in KvCacheType.values)
                                        DropdownMenuItem(
                                          value: type,
                                          child: Text(type.cliValue),
                                        ),
                                    ],
                                    onChanged: provider.updateCacheTypeV,
                                  ),
                                  SwitchSettingTile(
                                    title: l10n.serverConfigUseMmap,
                                    subtitle: l10n.serverConfigUseMmapSubtitle,
                                    value: provider.useMmap,
                                    onChanged: provider.updateUseMmap,
                                  ),
                                  if (provider.useMmap)
                                    SegmentedSetting<LlamaLazyMode>(
                                      label: l10n.serverConfigLazyMode,
                                      description:
                                          l10n.serverConfigLazyModeDescription,
                                      value: provider.lazyMode,
                                      options: [
                                        SegmentedSettingOption(
                                          value: LlamaLazyMode.auto,
                                          label: l10n.commonAuto,
                                        ),
                                        SegmentedSettingOption(
                                          value: LlamaLazyMode.on,
                                          label: l10n.commonEnable,
                                        ),
                                        SegmentedSettingOption(
                                          value: LlamaLazyMode.off,
                                          label: l10n.commonDisable,
                                        ),
                                      ],
                                      onChanged: provider.updateLazyMode,
                                    ),
                                  SwitchSettingTile(
                                    key: const Key(
                                      'server_config_embedding_mode',
                                    ),
                                    title: l10n.serverConfigEmbeddingMode,
                                    subtitle: l10n
                                        .serverConfigEmbeddingModeDescription,
                                    value: provider.embeddingMode,
                                    onChanged: provider.updateEmbeddingMode,
                                  ),
                                  if (provider.embeddingMode)
                                    _ServerDropdownSetting<EmbeddingPooling>(
                                      key: const Key(
                                        'server_config_embedding_pooling',
                                      ),
                                      label: l10n.serverConfigEmbeddingPooling,
                                      description: l10n
                                          .serverConfigEmbeddingPoolingDescription,
                                      value: provider.embeddingPooling,
                                      items: [
                                        for (final pooling
                                            in EmbeddingPooling.values)
                                          DropdownMenuItem(
                                            value: pooling,
                                            child: Text(
                                              pooling == EmbeddingPooling.auto
                                                  ? l10n.serverConfigEmbeddingPoolingAuto
                                                  : pooling.name,
                                            ),
                                          ),
                                      ],
                                      onChanged:
                                          provider.updateEmbeddingPooling,
                                    ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          SettingsSection(
                            title: l10n.serverConfigSectionLogging,
                            child: SettingsTileList(
                              children: [
                                SwitchSettingTile(
                                  title: l10n.serverConfigLogEnabled,
                                  subtitle: l10n.serverConfigLogEnabledSubtitle,
                                  value: provider.logEnabled,
                                  onChanged: provider.updateLogEnabled,
                                ),
                                SegmentedSetting<ServerLogLevel>(
                                  label: l10n.serverConfigLogLevel,
                                  description:
                                      l10n.serverConfigLogLevelDescription,
                                  value: provider.logLevel,
                                  options: [
                                    SegmentedSettingOption(
                                      value: ServerLogLevel.error,
                                      label: l10n.serverConfigLogLevelError,
                                    ),
                                    SegmentedSettingOption(
                                      value: ServerLogLevel.warning,
                                      label: l10n.serverConfigLogLevelWarning,
                                    ),
                                    SegmentedSettingOption(
                                      value: ServerLogLevel.info,
                                      label: l10n.serverConfigLogLevelInfo,
                                    ),
                                    SegmentedSettingOption(
                                      value: ServerLogLevel.debug,
                                      label: l10n.serverConfigLogLevelDebug,
                                    ),
                                  ],
                                  onChanged: provider.updateLogLevel,
                                ),
                              ],
                            ),
                          ),
                          if (activeEngine == InferenceEngine.llamaCpp) ...[
                            const SizedBox(height: 18),
                            SettingsSection(
                              title: l10n.serverConfigSectionStartup,
                              child: SettingsTileList(
                                children: [
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      OutlinedTextSetting(
                                        key: const Key(
                                          'server_config_custom_environment',
                                        ),
                                        label:
                                            l10n.serverConfigCustomEnvironment,
                                        descriptionWidget: Text(
                                          l10n.serverConfigCustomEnvironmentDescription,
                                        ),
                                        hintText: l10n
                                            .serverConfigCustomEnvironmentHint,
                                        value: provider.customEnvironment,
                                        keyboardType: TextInputType.multiline,
                                        minLines: 3,
                                        maxLines: 6,
                                        autocorrect: false,
                                        errorText:
                                            customEnvironmentError == null
                                            ? null
                                            : l10n.serverConfigCustomEnvironmentInvalidLine(
                                                customEnvironmentError.line,
                                              ),
                                        onChanged:
                                            provider.updateCustomEnvironment,
                                      ),
                                      const SizedBox(height: 16),
                                      OutlinedTextSetting(
                                        key: const Key(
                                          'server_config_custom_args',
                                        ),
                                        label: l10n.serverConfigCustomArgs,
                                        description: l10n
                                            .serverConfigCustomArgsDescription,
                                        hintText:
                                            l10n.serverConfigCustomArgsHint,
                                        value: provider.customArgs,
                                        keyboardType: TextInputType.multiline,
                                        minLines: 3,
                                        maxLines: 6,
                                        autocorrect: false,
                                        errorText: customArgsError == null
                                            ? null
                                            : RuntimeLabels.serverCustomArgsError(
                                                l10n,
                                                customArgsError,
                                              ),
                                        onChanged: provider.updateCustomArgs,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        l10n.serverConfigStartupDocsDescription,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                              height: 1.35,
                                            ),
                                      ),
                                      TextButton.icon(
                                        key: const Key(
                                          'server_config_custom_args_docs',
                                        ),
                                        style: TextButton.styleFrom(
                                          padding: EdgeInsets.zero,
                                          alignment: Alignment.centerLeft,
                                          textStyle: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                        onPressed: _openServerDocs,
                                        icon: const Icon(
                                          Icons.open_in_new,
                                          size: 16,
                                        ),
                                        label: Text(
                                          l10n.serverConfigCustomArgsDocs,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      OutlinedButton.icon(
                                        key: const Key(
                                          'server_config_preview_command',
                                        ),
                                        onPressed: _previewingCommand
                                            ? null
                                            : _showLaunchCommand,
                                        icon: _previewingCommand
                                            ? const SizedBox.square(
                                                dimension: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(Icons.terminal),
                                        label: Text(
                                          l10n.serverConfigPreviewCommand,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          SettingsSection(
                            title: l10n.serverConfigSectionReset,
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.restore_outlined),
                              title: Text(l10n.serverConfigResetTitle),
                              subtitle: Text(l10n.serverConfigResetSubtitle),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: provider.isLoading
                                  ? null
                                  : () => _confirmResetToDefaults(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Future<void> _confirmResetToDefaults(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final l10n = dialogContext.l10n;
        return AlertDialog(
          title: Text(l10n.serverConfigResetDialogTitle),
          content: Text(l10n.serverConfigResetDialogContent),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.serverConfigResetAction),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !context.mounted) {
      return;
    }

    final configProvider = context.read<ServerConfigProvider>();
    await configProvider.resetToDefaults();
    if (!context.mounted) {
      return;
    }
    await _syncEndpoint(context);
  }

  Future<void> _showLaunchCommand() async {
    final provider = context.read<ServerConfigProvider>();
    final modelId = context.read<EngineRuntimeProvider>().selectedModelId;
    setState(() => _previewingCommand = true);
    try {
      final command = await provider.buildLlamaCppCommandPreview(modelId);
      if (!mounted) return;
      setState(() => _previewingCommand = false);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final l10n = dialogContext.l10n;
          return AlertDialog(
            key: const Key('server_config_command_dialog'),
            title: Text(l10n.serverConfigCommandTitle),
            scrollable: true,
            content: SizedBox(
              width: 560,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.serverConfigCommandDescription),
                  const SizedBox(height: 16),
                  SelectableText(
                    command,
                    key: const Key('server_config_command_text'),
                    style: Theme.of(
                      dialogContext,
                    ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(l10n.commonClose),
              ),
              FilledButton.icon(
                key: const Key('server_config_copy_command'),
                onPressed: () => runUiAction(dialogContext, () async {
                  await Clipboard.setData(ClipboardData(text: command));
                  if (dialogContext.mounted) {
                    AppMessage.show(
                      dialogContext,
                      l10n.serverConfigCommandCopied,
                    );
                  }
                }),
                icon: const Icon(Icons.copy_outlined),
                label: Text(l10n.serverConfigCopyCommand),
              ),
            ],
          );
        },
      );
    } on ServerCustomArgsException catch (error) {
      if (mounted) {
        AppMessage.show(
          context,
          RuntimeLabels.serverCustomArgsError(context.l10n, error),
          tone: AppMessageTone.error,
        );
      }
    } on ServerEnvironmentException catch (error) {
      if (mounted) {
        AppMessage.show(
          context,
          context.l10n.serverConfigCustomEnvironmentInvalidLine(error.line),
          tone: AppMessageTone.error,
        );
      }
    } catch (_) {
      if (mounted) {
        AppMessage.show(
          context,
          context.l10n.serverConfigCommandPreviewFailed,
          tone: AppMessageTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _previewingCommand = false);
    }
  }

  Future<void> _openServerDocs() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(
          'https://github.com/ggml-org/llama.cpp/tree/master/tools/server',
        ),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // A browser may not be available on the device.
    }
    if (!opened && mounted) {
      AppMessage.show(
        context,
        context.l10n.serverConfigCustomArgsDocsOpenFailed,
        tone: AppMessageTone.error,
      );
    }
  }

  Future<void> _syncEndpoint(BuildContext context) async {
    final configProvider = context.read<ServerConfigProvider>();
    final runtime = context.read<EngineRuntimeProvider>();
    await runtime.ensureRestored();
    if (!context.mounted) {
      return;
    }
    runtime.setEndpoint(
      host: configProvider.host,
      port: configProvider.port,
      apiKey: configProvider.apiKey,
    );
  }

  static const int _contextSizeStep = 512;

  static int get _contextSizeDivisions =>
      (ServerLaunchSettings.maxContextSize -
          ServerLaunchSettings.minContextSize) ~/
      _contextSizeStep;

  static int _roundToStep(int value, int step) {
    final roundedValue = (value / step).round() * step;
    return roundedValue < step ? step : roundedValue;
  }
}

class _ServerDropdownSetting<T> extends StatelessWidget {
  const _ServerDropdownSetting({
    super.key,
    required this.label,
    required this.description,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String description;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          description,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<T>(
          key: ValueKey(value),
          initialValue: value,
          isExpanded: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          items: items,
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ],
    );
  }
}
