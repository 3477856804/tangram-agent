
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:tangram/flai/core/theme/tangram_palette.dart';
import 'package:tangram/flai/widgets/tangram_surfaces.dart';

class SocialGateway {
  SocialGateway({this.onOpenId});

  final void Function(String openid)? onOpenId;

  Future<void> share(String payload) async {
    if (payload.trim().isEmpty) {
      throw const SocialNotReady('分享内容为空。');
    }
    await Share.share(payload);
  }

  Future<bool> openWechatOAuth(String appId, String redirectUri) =>
      _launch('https://open.weixin.qq.com/connect/app/qrconnect'
          '?appid=$appId&redirect_uri=${Uri.encodeComponent(redirectUri)}'
          '&response_type=code&scope=snsapi_userinfo&state=tga#wechat_redirect');

  Future<bool> openQqOAuth(String appId, String redirectUri) =>
      _launch('https://graph.qq.com/oauth2.0/authorize'
          '?response_type=code&client_id=$appId'
          '&redirect_uri=${Uri.encodeComponent(redirectUri)}'
          '&state=tga&scope=get_user_info');

  Future<bool> _launch(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

class SocialNotReady implements Exception {
  const SocialNotReady(this.message);
  final String message;
  @override
  String toString() => message;
}

class SocialShareSection extends StatelessWidget {
  const SocialShareSection({super.key, this.gateway});

  final SocialGateway? gateway;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SectionTitle(
          title: '社交与分享',
          subtitle: '系统分享 · 开放平台接入说明',
          icon: Icons.share_outlined,
          accent: TangramColors.gold,
        ),
        GlassCard(
          padding: const EdgeInsets.all(TangramSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                '微信 / QQ 消息从上方网关接入。'
                '官方账号登录需先在开放平台注册应用。',
                style: TextStyle(
                  color: TangramColors.textSecondary,
                  fontSize: 12,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: TangramSpacing.md),
              Wrap(
                spacing: TangramSpacing.md,
                runSpacing: TangramSpacing.sm,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () async {
                      final gw = gateway ?? SocialGateway();
                      try {
                        await gw.share('来自 TGA · 檀阁瑞木 的分享');
                      } on SocialNotReady catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.ios_share, size: 16),
                    label: const Text('系统分享'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _launchDocs(context),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('开放平台文档'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _launchDocs(BuildContext context) async {
    final uri = Uri.parse('https://open.weixin.qq.com/');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('打不开浏览器，请检查网络')),
      );
    }
  }
}
