import 'package:flutter/material.dart';
import 'package:tangram/app_version.dart';

import 'app_config.dart';
import 'flows/sidebar/settings_config.dart';
import 'flows/chat/chat_experience_config.dart';
import 'flows/sidebar/sidebar_config.dart';
import 'flows/workspace/workspace_sections.dart';
import 'providers/ai_provider.dart';
import 'providers/local_voice_provider.dart';
import 'providers/openai_compatible_voice_provider.dart';
import 'providers/speech_voice_provider.dart';
import 'providers/storage_provider.dart';
import 'providers/tangram_auth_provider.dart';
import 'providers/voice_credentials.dart';
import 'providers/voice_provider.dart';
import 'providers/voice_provider_registry.dart';
import '../services/secret_vault.dart';
import 'widgets/tangram_surfaces.dart';

AppScaffoldConfig buildTangramConfig({
  required AiProvider aiProvider,
  required StorageProvider storageProvider,

  List<ModelOption> availableModels = const <ModelOption>[],

  List<String>? visibleNavKeys,

  String? kokoroBaseUrl,
  String kokoroTtsVoice = OpenAiCompatibleVoiceProvider.kokoroDefaultVoice,
  String kokoroTtsModel = OpenAiCompatibleVoiceProvider.kokoroDefaultModel,
  VoiceCredentials? voiceCredentials,
  VoiceProviderKind preferredVoiceBackend = VoiceProviderKind.local,
}) => AppScaffoldConfig(
  authProvider: TangramLocalAuthProvider(),
  aiProvider: aiProvider,
  storageProvider: storageProvider,

  voiceProvider: _resolveVoiceProvider(
    kokoroBaseUrl: kokoroBaseUrl,
    kokoroTtsVoice: kokoroTtsVoice,
    kokoroTtsModel: kokoroTtsModel,
    voiceCredentials: voiceCredentials,
    preferredVoiceBackend: preferredVoiceBackend,
  ),

  appTitle: 'TGA',
  showSplash: false,
  onboardingConfig: null,
  chatExperienceConfig: ChatExperienceConfig(
    assistantName: '我的 Agent',

    greeting: '你好，有什么我能帮你的吗？',
    greetingSubtitle: '',
    composerPlaceholder: '输入消息，/ 查看指令',
    enableGhostMode: true,
    enablePerMessageModelSwitch: true,
    availableModels: availableModels,
  ),
  settingsConfig: const SettingsConfig(
    drawerHeightRatio: 0.62,
    appVersion: kAppVersion,
    sections: <SettingsSection>[
      SettingsSection(
        title: '外观',
        rows: <SettingsRow>[
          InfoRow(label: '主题', value: '在「设置 · 语言与主题」中配置'),
          InfoRow(label: '正文', value: '跟随应用主题'),
        ],
      ),
      SettingsSection(
        title: '关于',
        rows: <SettingsRow>[
          InfoRow(label: '产品', value: 'tangram-agent'),
          InfoRow(label: '内核', value: 'agent = model + harness'),
          InfoRow(label: '版本', value: kAppVersion),
          InfoRow(label: '能力', value: '工作蒸馏 · 产出私人模型'),
        ],
      ),
    ],
  ),
  sidebarConfig: SidebarConfig(
    appName: 'TGA',
    appLogo: const BrandMark(size: 36),

    navItems: buildPrimaryNavItems(visibleKeys: visibleNavKeys),
    commandItems: buildCommandNavItems(visibleKeys: visibleNavKeys),
    enableSearch: true,

    topNavActions: const <Widget>[],
  ),
);

VoiceProvider _resolveVoiceProvider({
  String? kokoroBaseUrl,
  required String kokoroTtsVoice,
  required String kokoroTtsModel,
  VoiceCredentials? voiceCredentials,
  required VoiceProviderKind preferredVoiceBackend,
}) {
  final VoiceProvider local = LocalVoiceProvider(
    stt: SpeechToTextVoiceProvider(),
  );
  final String kokoroUrl = (kokoroBaseUrl ?? '').trim();
  if (kokoroUrl.isEmpty) return local;
  final VoiceProviderRegistry voiceRegistry = VoiceProviderRegistry();
  voiceRegistry.register(local);
  final OpenAiCompatibleVoiceProvider kokoro =
      voiceRegistry.registerKokoro(
    credentials:
        voiceCredentials ?? VoiceCredentials(const FlutterSecretVault()),
    baseUrl: kokoroUrl,
    ttsModel: kokoroTtsModel,
    ttsVoice: kokoroTtsVoice,
  );
  if (preferredVoiceBackend == VoiceProviderKind.openAiCompatible) {
    return kokoro;
  }
  return local;
}
