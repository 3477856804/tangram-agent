import 'package:flutter/material.dart';

import '../../../core/theme/flai_theme.dart';
import '../auth_controller.dart';
import '../../../../design/tga_glass_controls.dart';

class FlaiForgotPassword extends StatelessWidget {
  const FlaiForgotPassword({super.key, required this.controller});

  final AuthController controller;

  @override
  Widget build(BuildContext context) {
    final theme = FlaiTheme.of(context);
    final config = controller.config;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: theme.spacing.lg),
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: theme.spacing.md),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TgaIconButton(
                          onPressed: controller.goBack,
                          icon: Icon(
                            Icons.arrow_back,
                            color: theme.colors.foreground,
                          ),
                        ),
                        if (config.appLogo != null)
                          config.appLogo!
                        else
                          const SizedBox(width: 24),
                        TgaIconButton(
                          onPressed: () =>
                              controller.goTo(AuthScreen.loginLanding),
                          icon: Icon(
                            Icons.close,
                            color: theme.colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),

                  SizedBox(height: theme.spacing.xl),

                  Text(
                    'Reset password',
                    style: theme.typography.lg.copyWith(
                      color: theme.colors.foreground,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  SizedBox(height: theme.spacing.sm),

                  Text(
                    '继续后为 ${controller.email} 生成本机离线验证码，'
                    '用于重置保存在这台设备上的口令（本应用不发送邮件）',
                    style: theme.typography.sm.copyWith(
                      color: theme.colors.mutedForeground,
                    ),
                    textAlign: TextAlign.center,
                  ),

                  SizedBox(height: theme.spacing.lg),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: TgaGlassButton(
                      kind: TgaGlassButtonKind.text,
                      onPressed: controller.isLoading
                          ? null
                          : controller.sendResetEmail,
                      style: TextButton.styleFrom(
                        backgroundColor: theme.colors.foreground,
                        foregroundColor: theme.colors.background,
                        disabledBackgroundColor: theme.colors.muted,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            theme.radius.full,
                          ),
                        ),
                      ),
                      child: controller.isLoading
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.colors.background,
                              ),
                            )
                          : Text('继续', style: theme.typography.base),
                    ),
                  ),

                  if (controller.errorMessage != null) ...[
                    SizedBox(height: theme.spacing.md),
                    Text(
                      controller.errorMessage!,
                      style: theme.typography.sm.copyWith(
                        color: theme.colors.destructive,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
