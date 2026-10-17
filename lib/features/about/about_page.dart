import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/update_provider.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/common.dart';

/// 关于我们（requirement.md §5.12）：logo/版本/slogan/检查更新/简介/联系我们。
class AboutPage extends ConsumerStatefulWidget {
  const AboutPage({super.key});

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final version = ref.watch(appVersionProvider);
    return SubPage(
      title: '关于我们',
      body: ListView(
        padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.pagePadding, vertical: 10),
        children: [
          const SizedBox(height: 16),
          Center(child: Text('🧺', style: const TextStyle(fontSize: 52))),
          const SizedBox(height: 12),
          const Center(
            child: Text('暖仓 WarmPantry',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(height: 6),
          Center(
            child: version.when(
              data: (v) => Text('v$v',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: c.inkFaint)),
              loading: () => Text('…',
                  style: TextStyle(fontSize: 12, color: c.inkFaint)),
              error: (_, __) => const SizedBox.shrink(),
            ),
          ),
          const SizedBox(height: 12),
          _buildUpdateCard(context, ref, scheme, c),
          const SizedBox(height: 12),
          Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('🧺 把日子过得清清楚楚',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: scheme.onPrimaryContainer)),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '为家庭打造的轻量物品管家：盯好保质期，记清每一笔消耗。'
            '囤货再多也心里有数，少一点过期浪费，多一点心中有数。',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13, height: 1.7, fontWeight: FontWeight.w600, color: c.inkFaint),
          ),
          const SizedBox(height: 26),
          Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: InkWell(
              onTap: () async {
                await Clipboard.setData(const ClipboardData(text: 'itzhangyunpeng@163.com'));
                if (context.mounted) showToast(context, '邮箱已复制 📋');
              },
              borderRadius: BorderRadius.circular(24),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                child: Row(
                  children: [
                    const Text('💬', style: TextStyle(fontSize: 17)),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text('联系我们',
                          style: TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w800)),
                    ),
                    Text('邮件反馈',
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.inkFaint)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '· 数据仅保存在本机，无网络传输\n'
              '· 国产手机若通知不准，可在系统设置中允许暖仓自启动与后台运行',
              style: TextStyle(
                  fontSize: 11, height: 1.8, fontWeight: FontWeight.w600, color: c.inkFaint),
            ),
          ),
        ],
      ),
    );
  }

  /// 检查更新卡（DES-UPDATE-001 四态：idle / checking / upToDate / failed / available）。
  Widget _buildUpdateCard(
      BuildContext context, WidgetRef ref, ColorScheme scheme, AppColors c) {
    final state = ref.watch(updateCheckProvider);
    final controller = ref.read(updateCheckProvider.notifier);

    // 各态右侧文案与动作
    String trailing;
    VoidCallback? onTap;
    Widget? leading;
    Color? highlight;
    switch (state) {
      case UpdateChecking _:
        trailing = '正在检查…';
        leading = SizedBox(
          width: 17,
          height: 17,
          child: CircularProgressIndicator(
              strokeWidth: 2, color: scheme.primary));
        onTap = null; // 检查中禁重复触发
      case UpdateUpToDate _:
        trailing = '已是最新 ✅';
      case UpdateFailed(:final message):
        trailing = message;
        onTap = controller.check;
      case UpdateAvailable(:final latestVersion, :final releaseUrl):
        trailing = '发现新版本 v$latestVersion，去下载';
        highlight = scheme.primaryContainer;
        onTap = () => _openInBrowser(context, releaseUrl);
      case UpdateIdle _:
        trailing = '检查并安装新版本';
        onTap = controller.check;
    }

    return Container(
      decoration: BoxDecoration(
        color: highlight ?? scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: highlight != null
                ? scheme.primary.withValues(alpha: 0.5)
                : scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              leading ?? const Text('🔄', style: TextStyle(fontSize: 17)),
              const SizedBox(width: 10),
              Expanded(
                child: Text('检查更新',
                    style: TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w800)),
              ),
              Flexible(
                child: Text(trailing,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: highlight != null
                            ? scheme.onPrimaryContainer
                            : c.inkFaint)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 跳系统浏览器打开 Release 页（externalApplication 确保不落 App 内 WebView）。
  Future<void> _openInBrowser(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      showToast(context, '无法打开浏览器 😥');
    }
  }
}
