import 'package:servllama/features/assistants/models/assistant.dart';
import 'package:servllama/features/search/models/search_service_config.dart';

class ChatRunConfig {
  const ChatRunConfig({
    required this.assistant,
    required this.connection,
    required this.key,
    required this.modelId,
    required this.isLocal,
    this.target,
    this.search,
  });
  final Assistant assistant;
  final AiConnection connection;
  final String key, modelId;
  final bool isLocal;
  final ChatTarget? target;
  final SearchExecutionConfig? search;

  ModelCapabilities get capabilities => connection.capabilitiesFor(modelId);

  /// Ordinary edits apply on the next Run. Revoked capabilities and a
  /// changed credential domain invalidate requests that have not started.
  bool authorizedBy(Assistant? current, AiConnection? currentConnection) {
    if (current == null ||
        current.id != assistant.id ||
        !current.tools.toSet().containsAll(assistant.tools) ||
        !current.skillIds.toSet().containsAll(assistant.skillIds) ||
        !current.mcpServerIds.toSet().containsAll(assistant.mcpServerIds) ||
        (assistant.searchEnabled && !current.searchEnabled)) {
      return false;
    }
    return isLocal ||
        (currentConnection != null &&
            currentConnection.hasModel(modelId) &&
            currentConnection.id == connection.id &&
            currentConnection.baseUrl == connection.baseUrl &&
            currentConnection.protocol == connection.protocol &&
            currentConnection.credentialRevision ==
                connection.credentialRevision &&
            (!capabilities.supportsTools ||
                currentConnection.capabilitiesFor(modelId).supportsTools) &&
            (!capabilities.supportsImages ||
                currentConnection.capabilitiesFor(modelId).supportsImages));
  }

  String get system => assistant.instructions;
  Map<String, dynamic> snapshot() => {
    // Avatars belong to display settings, never to generation inputs/history.
    'assistant': assistant.toJson()
      ..remove('avatar')
      ..remove('chatTarget'),
    'connection': connection.toJson()
      ..remove('apiKey')
      ..remove('sortOrder')
      ..remove('modelNames')
      ..['models'] = [modelId]
      ..['modelCapabilities'] = {modelId: capabilities.toJson()},
    'modelId': modelId,
    'local': isLocal,
    if (target != null) 'target': target!.toJson(),
  };
}
