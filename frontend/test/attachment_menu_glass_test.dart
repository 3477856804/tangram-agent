import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';
import 'package:tangram/flai/flows/chat/chat_experience_config.dart';
import 'package:tangram/flai/flows/chat/widgets/attachment_menu.dart';

void main() {
  testWidgets('附件菜单使用统一液态玻璃且真实点击回调', (tester) async {
    var tapped = '';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => FlaiTheme(
          data: FlaiThemeData.light(),
          child: child ?? const SizedBox.shrink(),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showAttachmentMenu(
                context: context,
                config: ComposerConfig(
                  attachmentSections: <AttachmentSection>[
                    AttachSection(items: <AttachItem>[
                      AttachItem.camera(onTap: () => tapped = 'camera'),
                      AttachItem.photos(onTap: () => tapped = 'photos'),
                      AttachItem.files(onTap: () => tapped = 'file'),
                    ]),
                  ],
                ),
                onCall: () => tapped = 'call',
              ),
              child: const Text('attach'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('attach'));
    await tester.pumpAndSettle();

    expect(find.byType(TgaLiquidGlass), findsOneWidget);
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);

    await tester.tap(find.text('拍照'));
    await tester.pumpAndSettle();
    expect(tapped, 'camera');
    expect(find.byType(TgaLiquidGlass), findsNothing);
  });
}
