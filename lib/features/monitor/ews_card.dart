import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../core/ews.dart';
import '../../core/gcs.dart';
import '../../core/page_route.dart';
import '../../core/vitals_store.dart';
import '../gcs/gcs_page.dart';

Color get _green => AppColors.green;
Color get _amber => AppColors.amber;
Color get _red => AppColors.red;

/// Ring showing the early-warning score of the current readings.
class EwsCard extends StatelessWidget {
  final VitalsData vitals;
  const EwsCard({super.key, required this.vitals});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: GcsStore.instance,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final r = Ews.compute(vitals, gcs: GcsStore.instance.latest);
    final color = r.noData
        ? AppColors.text.withValues(alpha: .4)
        : switch (r.risk) {
            EwsRisk.low => _green,
            EwsRisk.medium => _amber,
            EwsRisk.high => _red,
          };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: r.risk == EwsRisk.high ? AppColors.alarmCard : AppColors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: r.risk == EwsRisk.low
              ? AppColors.border
              : color.withValues(alpha: .6),
        ),
        boxShadow: AppColors.cardShadow,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 104,
            height: 104,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: r.score / r.maxScore),
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, _) => CustomPaint(
                      painter: _RingPainter(
                        fraction: value,
                        color: color,
                        track: AppColors.text.withValues(alpha: .09),
                      ),
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      r.noData ? '--' : '${r.score}',
                      style: TextStyle(
                        fontSize: 32,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                    Text(
                      '/ ${r.maxScore}',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.text.withValues(alpha: .45),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'EARLY WARNING SCORE',
                  style: TextStyle(
                    fontSize: 10.5,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w800,
                    color: AppColors.text.withValues(alpha: .5),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  r.label,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in r.parts)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _partColor(p.points).withValues(alpha: .14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          p.valueText == '--'
                              ? '${p.label} --'
                              : '${p.label} +${p.points}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: _partColor(p.points),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                _GcsLink(gcs: r.gcs),
                const SizedBox(height: 4),
                Text(
                  r.gcs == null
                      ? 'Estimate from 4 readings. Not a clinical decision.'
                      : 'Estimate from 4 readings + GCS. '
                            'Not a clinical decision.',
                  style: TextStyle(
                    fontSize: 9.5,
                    color: AppColors.text.withValues(alpha: .35),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Color _partColor(int points) => switch (points) {
    0 => _green,
    1 => _amber,
    2 => AppColors.orange,
    _ => _red,
  };
}

/// "Assess GCS" when no recent assessment is used, otherwise the GCS in use.
/// Opens the GCS page.
class _GcsLink extends StatelessWidget {
  final Gcs? gcs;
  const _GcsLink({required this.gcs});

  @override
  Widget build(BuildContext context) {
    final g = gcs;
    final color = g == null ? AppColors.blue : gcsSeverityColor(g.severity);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.push(context, appRoute<void>(const GcsPage())),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.psychology_alt_rounded, size: 15, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                g == null
                    ? 'Assess consciousness (GCS)'
                    : 'GCS ${g.total} (${g.breakdown}) • ${gcsTimeAgo(g.time)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;
  final Color color;
  final Color track;

  _RingPainter({
    required this.fraction,
    required this.color,
    required this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    // 270° gauge that starts at the bottom-left.
    const start = 3 * pi / 4;
    const sweep = 3 * pi / 2;

    canvas.drawArc(
      rect,
      start,
      sweep,
      false,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
    if (fraction > 0) {
      canvas.drawArc(
        rect,
        start,
        sweep * fraction.clamp(0.0, 1.0),
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track;
}
