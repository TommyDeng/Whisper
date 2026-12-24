/// 「安全码」对话框：聊天标题栏和联系人的右键菜单都从这里打开。
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../contact/contact.dart';
import 'app_theme.dart';
import 'busy_action.dart';

/// 公钥的前 4 个字节，写成十六进制，前面带 `0x`。只是帮人认出是哪一把钥匙，不是安全码。
String contactFingerprint(Contact contact) {
  final key = contact.x25519PublicKeyBase64;
  try {
    final bytes = base64.decode(base64.normalize(key));
    if (bytes.length >= 4) {
      final hex = bytes
          .take(4)
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      return '0x$hex';
    }
  } on FormatException {
    // 不是合法的 Base64（旧数据），退回原样显示。
  }
  return key.length > 8 ? key.substring(0, 8) : key;
}

/// 显示 [contact] 的安全码，可以标成已验证或取消标记。
///
/// 改了标记返回新的值，没改返回 null。[save] 存下新的标记，失败时抛异常。
Future<bool?> showSafetyCodeDialog(
  BuildContext context,
  Contact contact, {
  required Future<void> Function(bool verified) save,
}) {
  final verified = contact.isVerified;
  return showTermDialog<bool>(
    context: context,
    builder: (context) => TermDialog(
      title: '安全码',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('通过电话或当面，和“${contact.name}”核对这串安全码。两边一致，说明没有人冒充对方。'),
          const SizedBox(height: 16),
          SafetyCodeBox(code: contact.safetyCode, verified: verified),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              text: '对方公钥指纹 ',
              children: [
                TextSpan(
                  text: contactFingerprint(contact),
                  style: AppTheme.mono(color: context.colors.text2),
                ),
              ],
            ),
            style: TextStyle(color: context.colors.text2, fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => closeTermDialog(context),
          child: const Text('关闭'),
        ),
        BusyAction(
          onRun: () async {
            try {
              await save(!verified);
            } catch (_) {
              if (context.mounted) {
                showToast(context, '没有保存成功，请再试一次。', error: true);
              }
              return;
            }
            if (context.mounted) closeTermDialog(context, !verified);
          },
          builder: (context, onPressed, busy) => verified
              ? OutlinedButton(
                  onPressed: onPressed,
                  child: BusyLabel('取消已验证标记', busy: busy),
                )
              : FilledButton(
                  onPressed: onPressed,
                  child: BusyLabel('已核对一致', busy: busy),
                ),
        ),
      ],
    ),
  );
}

/// 每行 4 组，两边屏幕上的排法一样，念的时候不会串行。
String formatSafetyCode(String code) {
  final groups = code.split(' ');
  return [
    for (var i = 0; i < groups.length; i += 4)
      groups.sublist(i, math.min(i + 4, groups.length)).join(' '),
  ].join('\n');
}

/// 安全码那一块等宽大字：待核对是黄色，核对过是正文色。
class SafetyCodeBox extends StatelessWidget {
  const SafetyCodeBox({super.key, required this.code, required this.verified});

  final String code;
  final bool verified;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.colors.field,
        borderRadius: AppTheme.corners,
      ),
      child: SelectableText(
        formatSafetyCode(code),
        textAlign: TextAlign.center,
        style: AppTheme.mono(
          color: verified ? context.colors.text : context.colors.amber,
          size: 15,
          weight: FontWeight.w600,
          letterSpacing: 1.5,
          height: 1.6,
        ),
      ),
    );
  }
}
