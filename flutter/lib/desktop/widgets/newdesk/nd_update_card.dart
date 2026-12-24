// NewDesk desktop home: 「有新版本」卡片（侧栏底部，服务状态上方）。见 models/nd_update_model.dart。

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/nd_update_model.dart';
import 'package:get/get.dart';

import 'nd_style.dart';

class NdUpdateCard extends StatelessWidget {
  const NdUpdateCard({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (NdUpdate.latestBuild.value <= 0) return const SizedBox.shrink();
      final c = NdPalette.of(context);
      final phase = NdUpdate.phase.value;
      final String detail;
      switch (phase) {
        case NdUpdatePhase.running:
          detail = '正在下载并安装，完成后 NewDesk 会自动重新打开。系统授权和登录状态都会保留。';
          break;
        case NdUpdatePhase.failed:
          detail = '更新没能开始：${NdUpdate.error.value}';
          break;
        default:
          detail = '当前 ${NdUpdate.currentBuild > 0 ? '构建 ${NdUpdate.currentBuild}' : '版本'}，'
              '更新约需 1 分钟，系统授权和登录状态都会保留。';
      }
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(
          color: c.ps,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.p.withOpacity(0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.system_update_alt_rounded, size: 15, color: c.pt),
              const SizedBox(width: 6),
              Expanded(
                child: Text('有新版本 ${NdUpdate.latestLabel}',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.pt)),
              ),
            ]),
            const SizedBox(height: 6),
            Text(detail,
                style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: phase == NdUpdatePhase.failed ? c.danger : c.t2)),
            if (phase != NdUpdatePhase.running) ...[
              const SizedBox(height: 10),
              NdButton.small(
                text: phase == NdUpdatePhase.failed ? '重试' : '更新',
                kind: NdButtonKind.primary,
                busy: phase == NdUpdatePhase.preparing,
                onPressed: phase == NdUpdatePhase.preparing
                    ? null
                    : () => NdUpdate.apply(),
              ),
            ],
          ],
        ),
      );
    });
  }
}
