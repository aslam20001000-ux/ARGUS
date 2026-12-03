import 'package:flutter/material.dart';

import '../../core/ai/ecg_ai_service.dart';
import '../../core/ai/ecg_recorder.dart';
import '../../core/app_colors.dart';
import '../../core/app_state.dart';
import '../../core/device_service.dart';
import '../../core/vitals_store.dart';

/// Result of the ECG rhythm model (decision support, never an alarm), plus
/// a button to record 30 s of real ECG for testing the model.
class EcgAiCard extends StatefulWidget {
  const EcgAiCard({super.key});

  @override
  State<EcgAiCard> createState() => _EcgAiCardState();
}

class _EcgAiCardState extends State<EcgAiCard> {
  @override
  void initState() {
    super.initState();
    EcgAiService.instance.start();
  }

  static String _title(String label) => switch (label) {
    'Normal' => tr('Normal rhythm', 'إيقاع طبيعي'),
    'AF' => tr('Possible AF', 'رجفان أذيني محتمل'),
    'Other' => tr('Other rhythm', 'إيقاع آخر'),
    'Noisy' => tr('Noisy signal', 'إشارة مشوّشة'),
    _ => label,
  };

  static Color _color(String label) => switch (label) {
    'Normal' => AppColors.green,
    'AF' => AppColors.orange,
    'Other' => AppColors.amber,
    _ => AppColors.text.withValues(alpha: .5),
  };

  @override
  Widget build(BuildContext context) {
    final ai = EcgAiService.instance;
    final recorder = EcgRecorder.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        ai,
        recorder,
        isArabic,
        DeviceService.instance,
      ]),
      builder: (context, _) {
        final r = ai.result;
        final muted = AppColors.text.withValues(alpha: .5);
        final config = ai.config;
        final window = config?.windowSeconds.round() ?? 8;

        final String headline;
        final Color color;
        if (ai.state == EcgAiState.ready && r != null) {
          headline = r.confident
              ? _title(r.label)
              : tr('Uncertain', 'غير مؤكد');
          color = r.confident ? _color(r.label) : muted;
        } else if (ai.state == EcgAiState.waiting && ai.collecting) {
          headline = tr(
            'Collecting ECG… ${ai.collectedSeconds.floor()} / $window s',
            'جارٍ جمع ECG… ${ai.collectedSeconds.floor()} / $window ث',
          );
          color = muted;
        } else {
          headline = ai.message.isEmpty ? '--' : ai.message;
          color = muted;
        }

        final challenge = config?.metrics['challenge_score'];
        final footer = [
          tr(
            'AI estimate from the last $window s of ECG. Not a diagnosis.',
            'تقدير بالذكاء الاصطناعي من آخر $window ث من ECG. ليس تشخيصًا.',
          ),
          if (challenge is num)
            tr(
              'Test F1 ${challenge.toStringAsFixed(2)}.',
              'F1 في الاختبار ${challenge.toStringAsFixed(2)}.',
            ),
        ].join(' ');

        final live =
            VitalsStore.instance.usingDevice &&
            DeviceService.instance.connected;

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.border),
            boxShadow: AppColors.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 15, color: muted),
                  const SizedBox(width: 6),
                  Text(
                    tr('ECG RHYTHM  •  AI', 'إيقاع القلب  •  ذكاء اصطناعي'),
                    style: TextStyle(
                      fontSize: 10.5,
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w800,
                      color: muted,
                    ),
                  ),
                  const Spacer(),
                  if (config?.quickTest == true)
                    Text(
                      tr('TEST MODEL', 'نموذج تجريبي'),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: AppColors.red,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                headline,
                style: TextStyle(
                  fontSize: ai.state == EcgAiState.ready ? 18 : 13.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              if (ai.state == EcgAiState.ready && r != null) ...[
                const SizedBox(height: 10),
                for (var i = 0; i < r.labels.length; i++)
                  _bar(
                    _title(r.labels[i]),
                    r.probabilities[i],
                    i == r.index && r.confident
                        ? _color(r.labels[i])
                        : AppColors.text.withValues(alpha: .3),
                  ),
              ],
              if (EcgRecorder.supported &&
                  (live ||
                      recorder.recording ||
                      recorder.saving ||
                      recorder.lastSavedPath != null ||
                      recorder.error != null)) ...[
                const SizedBox(height: 8),
                _recorderRow(recorder, live, muted),
              ],
              const SizedBox(height: 8),
              Text(
                footer,
                style: TextStyle(
                  fontSize: 9.5,
                  color: AppColors.text.withValues(alpha: .35),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _recorderRow(EcgRecorder rec, bool live, Color muted) {
    final small = TextStyle(fontSize: 11, color: muted);
    if (rec.recording) {
      return Row(
        children: [
          Icon(Icons.fiber_manual_record, size: 12, color: AppColors.red),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              tr(
                'Recording ECG ${rec.recordedSeconds.floor()} / ${EcgRecorder.seconds} s',
                'جارٍ تسجيل ECG ${rec.recordedSeconds.floor()} / ${EcgRecorder.seconds} ث',
              ),
              style: small,
            ),
          ),
          TextButton(onPressed: rec.cancel, child: Text(tr('Cancel', 'إلغاء'))),
        ],
      );
    }
    if (rec.saving) {
      return Text(tr('Saving recording…', 'جارٍ حفظ التسجيل…'), style: small);
    }
    final status = rec.error != null
        ? rec.error!
        : rec.lastSavedPath != null
        ? tr('Saved: ${rec.lastSavedPath}', 'تم الحفظ: ${rec.lastSavedPath}')
        : tr(
            'Record ${EcgRecorder.seconds} s of ECG to test the model.',
            'سجّل ${EcgRecorder.seconds} ث من ECG لاختبار النموذج.',
          );
    return Row(
      children: [
        Expanded(
          child: Text(
            status,
            style: small,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (live)
          TextButton.icon(
            onPressed: rec.start,
            icon: const Icon(Icons.fiber_manual_record, size: 14),
            label: Text(tr('Record', 'تسجيل')),
          ),
      ],
    );
  }

  Widget _bar(String name, double p, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Row(
      children: [
        SizedBox(
          width: 110,
          child: Text(
            name,
            style: TextStyle(
              fontSize: 11,
              color: AppColors.text.withValues(alpha: .7),
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: p.clamp(0.0, 1.0),
              minHeight: 6,
              color: color,
              backgroundColor: AppColors.text.withValues(alpha: .08),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 36,
          child: Text(
            '${(p * 100).round()}%',
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.text.withValues(alpha: .7),
            ),
          ),
        ),
      ],
    ),
  );
}
