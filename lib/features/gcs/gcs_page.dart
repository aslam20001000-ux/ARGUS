import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../core/app_state.dart';
import '../../core/gcs.dart';
import '../../core/responsive.dart';
import '../../core/widgets/ui.dart';

/// One answer of a GCS section: its score and its description.
typedef _Option = (int score, String en, String ar);

const List<_Option> _eyeOptions = [
  (4, 'Spontaneous', 'يفتح عينيه تلقائيًا'),
  (3, 'To sound', 'يفتح عند الكلام'),
  (2, 'To pressure', 'يفتح عند الضغط/الألم'),
  (1, 'None', 'لا يفتح'),
];

const List<_Option> _verbalOptions = [
  (5, 'Oriented', 'واعٍ ومدرك للزمان والمكان'),
  (4, 'Confused', 'مشوش'),
  (3, 'Words', 'كلمات غير مناسبة'),
  (2, 'Sounds', 'أصوات غير مفهومة'),
  (1, 'None', 'لا يوجد'),
];

const List<_Option> _motorOptions = [
  (6, 'Obeys commands', 'ينفذ الأوامر'),
  (5, 'Localising', 'يحدد مكان الألم'),
  (4, 'Normal flexion (withdraws)', 'يسحب طرفه من الألم'),
  (3, 'Abnormal flexion', 'انثناء غير طبيعي'),
  (2, 'Extension', 'بسط (تمدد) غير طبيعي'),
  (1, 'None', 'لا يوجد'),
];

Color gcsSeverityColor(GcsSeverity s) => switch (s) {
  GcsSeverity.mild => AppColors.green,
  GcsSeverity.moderate => AppColors.amber,
  GcsSeverity.severe => AppColors.red,
};

String gcsSeverityLabel(Gcs g) => g.alert
    ? tr('Fully alert', 'واعٍ تمامًا')
    : switch (g.severity) {
        GcsSeverity.mild => tr('Mild', 'خفيف'),
        GcsSeverity.moderate => tr('Moderate', 'متوسط'),
        GcsSeverity.severe => tr('Severe', 'شديد'),
      };

/// "just now", "12 min ago", "3 h ago", or the date.
String gcsTimeAgo(DateTime time, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inMinutes < 1) return tr('just now', 'الآن');
  if (d.inHours < 1) {
    return tr('${d.inMinutes} min ago', 'منذ ${d.inMinutes} دقيقة');
  }
  if (d.inDays < 1) return tr('${d.inHours} h ago', 'منذ ${d.inHours} ساعة');
  String two(int n) => n.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

/// Glasgow Coma Scale: the nurse or doctor picks the best eye, verbal and
/// motor response. The last assessment is used for consciousness in the
/// early warning score for [Gcs.validFor].
class GcsPage extends StatefulWidget {
  const GcsPage({super.key});

  @override
  State<GcsPage> createState() => _GcsPageState();
}

class _GcsPageState extends State<GcsPage> {
  int? _eye;
  int? _verbal;
  int? _motor;
  bool _saving = false;

  bool get _complete => _eye != null && _verbal != null && _motor != null;

  Future<void> _save() async {
    if (!_complete || _saving) return;
    setState(() => _saving = true);
    final gcs = Gcs(
      eye: _eye!,
      verbal: _verbal!,
      motor: _motor!,
      time: DateTime.now(),
    );
    await GcsStore.instance.add(gcs);
    if (!mounted) return;
    setState(() {
      _eye = _verbal = _motor = null;
      _saving = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(
            'GCS ${gcs.total} (${gcs.breakdown}) saved',
            'تم حفظ GCS ${gcs.total} (${gcs.breakdown})',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        elevation: 0,
        title: Text(
          tr('Glasgow Coma Scale', 'مقياس جلاسكو للغيبوبة'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: ContentFrame(
          maxWidth: 820,
          child: ListenableBuilder(
            listenable: GcsStore.instance,
            builder: (context, _) {
              final store = GcsStore.instance;
              return ListView(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
                children: [
                  _LatestCard(gcs: store.latest),
                  const SizedBox(height: 16),
                  _Section(
                    letter: 'E',
                    title: tr('Eye opening', 'فتح العين'),
                    options: _eyeOptions,
                    selected: _eye,
                    onSelect: (v) => setState(() => _eye = v),
                  ),
                  const SizedBox(height: 12),
                  _Section(
                    letter: 'V',
                    title: tr('Verbal response', 'الاستجابة الكلامية'),
                    options: _verbalOptions,
                    selected: _verbal,
                    onSelect: (v) => setState(() => _verbal = v),
                  ),
                  const SizedBox(height: 12),
                  _Section(
                    letter: 'M',
                    title: tr('Motor response', 'الاستجابة الحركية'),
                    options: _motorOptions,
                    selected: _motor,
                    onSelect: (v) => setState(() => _motor = v),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _complete && !_saving ? _save : null,
                    icon: const Icon(Icons.save_rounded),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    label: Text(
                      _complete
                          ? tr(
                              'Save GCS ${_eye! + _verbal! + _motor!}  '
                                  '(E$_eye V$_verbal M$_motor)',
                              'حفظ GCS ${_eye! + _verbal! + _motor!}  '
                                  '(E$_eye V$_verbal M$_motor)',
                            )
                          : tr(
                              'Choose E, V and M to save',
                              'اختر E و V و M للحفظ',
                            ),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr(
                      'Score the best response. GCS below 15 adds 3 points '
                          '(not alert) to the early warning score for 4 hours.',
                      'سجّل أفضل استجابة. أي GCS أقل من 15 يضيف 3 نقاط '
                          '(غير واعٍ تمامًا) لمؤشر الإنذار المبكر لمدة 4 ساعات.',
                    ),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.text.withValues(alpha: .5),
                    ),
                  ),
                  if (store.history.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _HistoryCard(history: store.history),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _LatestCard extends StatelessWidget {
  final Gcs? gcs;
  const _LatestCard({required this.gcs});

  @override
  Widget build(BuildContext context) {
    final g = gcs;
    if (g == null) {
      return AppCard(
        child: CardTitle(
          icon: Icons.psychology_alt_rounded,
          color: AppColors.violet,
          title: tr('Not assessed yet', 'لم يتم التقييم بعد'),
          subtitle: tr(
            'Choose the responses below and save.',
            'اختر الاستجابات بالأسفل ثم احفظ.',
          ),
        ),
      );
    }
    final stale = g.isStaleAt(DateTime.now());
    final color = gcsSeverityColor(g.severity);
    return AppCard(
      borderColor: color.withValues(alpha: .5),
      child: Row(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${g.total}',
                style: TextStyle(
                  fontSize: 40,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
              Text(
                '/ ${Gcs.maxTotal}',
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.text.withValues(alpha: .45),
                ),
              ),
            ],
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('LAST ASSESSMENT', 'آخر تقييم'),
                  style: TextStyle(
                    fontSize: 10.5,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w800,
                    color: AppColors.text.withValues(alpha: .5),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${gcsSeverityLabel(g)}  •  ${g.breakdown}',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  stale
                      ? tr(
                          '${gcsTimeAgo(g.time)} — too old, not used in the '
                              'early warning score. Please reassess.',
                          '${gcsTimeAgo(g.time)} — قديم ولا يُحسب في مؤشر '
                              'الإنذار المبكر. برجاء إعادة التقييم.',
                        )
                      : gcsTimeAgo(g.time),
                  style: TextStyle(
                    fontSize: 12,
                    color: stale
                        ? AppColors.amber
                        : AppColors.text.withValues(alpha: .55),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String letter;
  final String title;
  final List<_Option> options;
  final int? selected;
  final ValueChanged<int> onSelect;

  const _Section({
    required this.letter,
    required this.title,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.blue;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  letter,
                  style: TextStyle(fontWeight: FontWeight.w900, color: accent),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                selected == null ? '–' : '$letter$selected',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: selected == null
                      ? AppColors.text.withValues(alpha: .3)
                      : accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final (score, en, ar) in options)
            _OptionTile(
              score: score,
              text: tr(en, ar),
              selected: selected == score,
              color: accent,
              onTap: () => onSelect(score),
            ),
        ],
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  final int score;
  final String text;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _OptionTile({
    required this.score,
    required this.text,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? color.withValues(alpha: .12) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: selected
                      ? color
                      : AppColors.text.withValues(alpha: .35),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  '$score',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: selected
                        ? color
                        : AppColors.text.withValues(alpha: .45),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  final List<Gcs> history;
  const _HistoryCard({required this.history});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardTitle(
            icon: Icons.history_rounded,
            color: AppColors.violet,
            title: tr('Previous assessments', 'التقييمات السابقة'),
          ),
          const SizedBox(height: 8),
          for (final g in history.take(15))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 34,
                    child: Text(
                      '${g.total}',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: gcsSeverityColor(g.severity),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${g.breakdown}  •  ${gcsSeverityLabel(g)}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    gcsTimeAgo(g.time),
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.text.withValues(alpha: .5),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
