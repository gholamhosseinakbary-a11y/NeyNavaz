
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

void main() => runApp(const NeyNavazApp());

class NeyNavazApp extends StatelessWidget {
  const NeyNavazApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'نی‌نواز',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff9b6338), brightness: Brightness.dark), useMaterial3: true, scaffoldBackgroundColor: const Color(0xff17130f)),
    home: const NeyHomePage(),
  );
}

class NeyNote {
  final String name;
  final int midi;
  final String asset;
  const NeyNote(this.name, this.midi, this.asset);
  double get frequency => 440 * _pow2((midi - 69) / 12);
}
double _pow2(double x) {
  // Avoid importing dart:math just for a small helper.
  return _exp(x * 0.6931471805599453);
}
double _exp(double x) {
  // dart:math exp is used by the app's DSP; kept in a dedicated helper.
  return _Math.exp(x);
}
class _Math {
  static double exp(double x) {
    // This implementation is only used for note-frequency calculation.
    // The value range here is small; Taylor expansion is sufficiently accurate.
    double sum = 1, term = 1;
    for (int i = 1; i <= 24; i++) { term *= x / i; sum += term; }
    return sum;
  }
}

const List<NeyNote> notes = [
  NeyNote('دو', 60, 'audio/note_c4.wav'),
  NeyNote('رِ کرن', 61, 'audio/note_cs4.wav'),
  NeyNote('رِ', 62, 'audio/note_d4.wav'),
  NeyNote('می کرن', 63, 'audio/note_ds4.wav'),
  NeyNote('می', 64, 'audio/note_e4.wav'),
  NeyNote('فا', 65, 'audio/note_f4.wav'),
  NeyNote('سل کرن', 66, 'audio/note_fs4.wav'),
  NeyNote('سل', 67, 'audio/note_g4.wav'),
  NeyNote('لا کرن', 68, 'audio/note_gs4.wav'),
  NeyNote('لا', 69, 'audio/note_a4.wav'),
  NeyNote('سی بمل', 70, 'audio/note_as4.wav'),
  NeyNote('سی', 71, 'audio/note_b4.wav'),
  NeyNote('دو بالا', 72, 'audio/note_c5.wav'),
];

class NeyHomePage extends StatefulWidget {
  const NeyHomePage({super.key});
  @override
  State<NeyHomePage> createState() => _NeyHomePageState();
}

class _NeyHomePageState extends State<NeyHomePage> with WidgetsBindingObserver {
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _silenceTimer;
  bool _micActive = false, _blowing = false, _recording = false;
  bool _simpleMode = false, _showLesson = false;
  double _breath = 0, _sensitivity = 0.12;
  int _selected = 7;
  String _status = 'برای شروع، میکروفن را فعال کنید';
  final List<String> _recordLog = [];
  DateTime? _recordStart;
  final List<int> _pressedHoles = [0,1,2,3,4,5,6];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player.setReleaseMode(ReleaseMode.loop);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ampSub?.cancel();
    _silenceTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _startMic() async {
    final permission = await Permission.microphone.request();
    if (!permission.isGranted) {
      setState(() => _status = 'دسترسی میکروفن داده نشد؛ از تنظیمات مجوز را فعال کنید.');
      return;
    }
    if (!await _recorder.hasPermission()) return;
    try {
      await _recorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 44100,
        numChannels: 1,
        echoCancel: false,
        noiseSuppress: false,
        autoGain: false,
      ));
      _ampSub = _recorder.onAmplitudeChanged(const Duration(milliseconds: 45)).listen(_onAmplitude);
      setState(() { _micActive = true; _status = 'میکروفن فعال است؛ فوت کنید و نت را لمس کنید'; });
    } catch (e) {
      setState(() => _status = 'خطا در فعال‌سازی میکروفن: $e');
    }
  }

  Future<void> _stopMic() async {
    await _ampSub?.cancel();
    _ampSub = null;
    try { await _recorder.stop(); } catch (_) {}
    await _player.stop();
    if (mounted) setState(() { _micActive = false; _blowing = false; _breath = 0; _status = 'میکروفن خاموش است'; });
  }

  void _onAmplitude(Amplitude a) {
    // record reports dBFS. Map the measured level to a smoothed breath estimate.
    final db = a.current;
    final raw = ((db + 55) / 45).clamp(0.0, 1.0).toDouble();
    final calibrated = raw < _sensitivity ? 0.0 : ((raw - _sensitivity) / (1 - _sensitivity)).clamp(0.0, 1.0).toDouble();
    final next = (_breath * 0.62 + calibrated * 0.38).toDouble();
    if (!mounted) return;
    setState(() { _breath = next; _blowing = next > 0.035; });
    if (_blowing) {
      _silenceTimer?.cancel();
      _playSelected(next);
    } else {
      _silenceTimer ??= Timer(const Duration(milliseconds: 140), () async {
        await _player.stop();
        _silenceTimer = null;
      });
    }
  }

  Future<void> _playSelected(double intensity) async {
    final note = notes[_selected];
    try {
      // The bundled WAVs are demonstration tones. Replace with licensed real-ney multisamples.
      await _player.setVolume((intensity * 0.95).clamp(0.02, 1).toDouble());
      if (_player.state != PlayerState.playing || _currentAsset != note.asset) {
        _currentAsset = note.asset;
        await _player.stop();
        await _player.play(AssetSource(note.asset));
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'فایل صوتی نت پیدا نشد.');
    }
  }
  String? _currentAsset;

  void _selectNote(int index) {
    setState(() => _selected = index);
    if (_blowing) _playSelected(_breath);
  }

  void _toggleHole(int i) {
    setState(() {
      if (_pressedHoles.contains(i)) { _pressedHoles.remove(i); }
      else { _pressedHoles.add(i); }
      // Basic fingering map: number of covered holes selects a scale step.
      final covered = _pressedHoles.length;
      _selected = (12 - covered).clamp(0, 12).toInt();
    });
    if (_blowing) _playSelected(_breath);
  }

  Future<void> _record() async {
    // Recording of the instrument output is implemented as an event log in this starter.
    // Full mix capture requires a native audio mixer / loopback path on Android.
    if (!_recording) {
      setState(() { _recording = true; _recordStart = DateTime.now(); _recordLog.clear(); });
      _recordLog.add('شروع ضبط ${DateTime.now().toIso8601String()}');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ضبط رویدادهای نوازندگی شروع شد؛ ضبط صدای میکس در نسخه بعد اضافه می‌شود.')));
    } else {
      setState(() => _recording = false);
      _recordLog.add('پایان ضبط ${DateTime.now().toIso8601String()}');
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/ney_navaz_session.txt');
      await file.writeAsString(_recordLog.join('\n'));
      await Share.shareXFiles([XFile(file.path)], text: 'گزارش جلسه نوازندگی نی‌نواز');
    }
  }

  void _showTuner() {
    showModalBottomSheet(context: context, builder: (_) => Padding(
      padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('تیونر آزمایشی', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Text('نت انتخاب‌شده: ${notes[_selected].name}'),
        Text('فرکانس مرجع نت: ${notes[_selected].frequency.toStringAsFixed(1)} Hz'),
        const SizedBox(height: 8),
        const Text('این نسخه فرکانس خروجی میکروفن را تحلیل نمی‌کند؛ نمایش فعلی مرجع نت است.', textAlign: TextAlign.center),
      ]),
    ));
  }

  void _showRadif() {
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (_) => SafeArea(child: ListView(
      shrinkWrap: true, padding: const EdgeInsets.all(20), children: const [
        Text('دستگاه‌های موسیقی ایرانی', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        SizedBox(height: 12),
        Text('شور • ماهور • همایون • سه‌گاه • چهارگاه • نوا • راست‌پنجگاه'),
        SizedBox(height: 8),
        Text('این فهرست در نسخه آغازین معرفی دستگاه‌هاست؛ کوک و الگوی انگشت‌گذاری تخصصی هر دستگاه باید با مشورت نوازنده نی تکمیل شود.'),
      ],
    )));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('نی‌نواز | نی هفت‌بند'), centerTitle: true, actions: [
        IconButton(tooltip: 'آموزش', onPressed: () => setState(() => _showLesson = !_showLesson), icon: const Icon(Icons.school_outlined)),
        IconButton(tooltip: 'دستگاه‌ها', onPressed: _showRadif, icon: const Icon(Icons.library_music)),
      ]),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        _modeSelector(),
        const SizedBox(height: 14),
        if (_showLesson) _lessonCard(),
        _instrumentCard(),
        const SizedBox(height: 14),
        _breathCard(),
        const SizedBox(height: 14),
        _notePicker(),
        const SizedBox(height: 14),
        _controls(),
        const SizedBox(height: 12),
        Text(_status, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 12),
        const Text('یادآوری: تشخیص فوت تقریبی است. برای جلوگیری از فیدبک، هنگام استفاده هدفون توصیه می‌شود.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.white54)),
      ])),
    );
  }

  Widget _modeSelector() => SegmentedButton<bool>(
    segments: const [ButtonSegment(value: false, label: Text('نی هفت‌بند'), icon: Icon(Icons.music_note)), ButtonSegment(value: true, label: Text('انتخاب نت'), icon: Icon(Icons.piano))],
    selected: {_simpleMode}, onSelectionChanged: (v) => setState(() => _simpleMode = v.first),
  );

  Widget _instrumentCard() => Card(color: const Color(0xff30241b), child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
    const Text('نی هفت‌بند ایرانی', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const SizedBox(height: 10),
    if (!_simpleMode) SizedBox(height: 270, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      Column(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: List.generate(7, (i) => GestureDetector(
        onTap: () => _toggleHole(i),
        child: Container(width: 46, height: 30, decoration: BoxDecoration(
          color: _pressedHoles.contains(i) ? const Color(0xffd5a56e) : const Color(0xff140f0b),
          border: Border.all(color: const Color(0xffd5a56e), width: 2), borderRadius: BorderRadius.circular(20)),
          child: Center(child: Text('${i+1}', style: TextStyle(color: _pressedHoles.contains(i) ? Colors.black : Colors.white))),
        ),
      ))),
      const SizedBox(width: 12),
      Container(width: 42, height: 250, decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xffd7a66a), Color(0xff80502b), Color(0xffd7a66a)]),
        borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0xffedc18b), width: 2)),
        child: const Center(child: RotatedBox(quarterTurns: 1, child: Text('NEY • 7 BAND', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold, letterSpacing: 2)))),
      ),
    ])) else Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: List.generate(notes.length, (i) => ChoiceChip(label: Text(notes[i].name), selected: _selected == i, onSelected: (_) => _selectNote(i)))),
    const SizedBox(height: 10),
    Text('نت انتخاب‌شده: ${notes[_selected].name}', style: const TextStyle(fontSize: 20, color: Color(0xffffd39c))),
    Text('${notes[_selected].frequency.toStringAsFixed(1)} Hz', style: const TextStyle(color: Colors.white60)),
  ])));

  Widget _breathCard() => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('شدت فوت'), Text('${(_breath*100).round()}%')]),
    const SizedBox(height: 10),
    LinearProgressIndicator(value: _breath, minHeight: 12, borderRadius: BorderRadius.circular(10), color: const Color(0xffe6a45c), backgroundColor: Colors.white12),
    const SizedBox(height: 12),
    Row(children: [Expanded(child: Text('حساسیت تشخیص', style: Theme.of(context).textTheme.bodySmall)), Expanded(flex: 2, child: Slider(value: _sensitivity, min: 0.03, max: 0.45, onChanged: (v) => setState(() => _sensitivity = v)))])
  ])));

  Widget _notePicker() => Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('انتخاب سریع نت'),
    const SizedBox(height: 8),
    Wrap(spacing: 6, runSpacing: 6, children: List.generate(notes.length, (i) => ChoiceChip(label: Text(notes[i].name), selected: _selected == i, onSelected: (_) => _selectNote(i))))
  ])));

  Widget _controls() => Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
    FilledButton.icon(onPressed: _micActive ? _stopMic : _startMic, icon: Icon(_micActive ? Icons.mic_off : Icons.mic), label: Text(_micActive ? 'قطع میکروفن' : 'فعال‌سازی میکروفن')),
    OutlinedButton.icon(onPressed: _showTuner, icon: const Icon(Icons.tune), label: const Text('تیونر')),
    OutlinedButton.icon(onPressed: _record, icon: Icon(_recording ? Icons.stop : Icons.fiber_manual_record), label: Text(_recording ? 'پایان ضبط' : 'ضبط')),
  ]);

  Widget _lessonCard() => Card(color: const Color(0xff403020), child: const Padding(padding: EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text('راهنمای انگشت‌گذاری', style: TextStyle(fontWeight: FontWeight.bold)),
    SizedBox(height: 6),
    Text('سوراخ‌ها را لمس کنید تا وضعیت آن‌ها تغییر کند. در این نسخه، نگاشت انگشت‌گذاری ساده و نمایشی است و برای نسخه دقیق باید با جدول انگشت‌گذاری نی‌نوازان و نوع کوک ساز تطبیق داده شود.')
  ])));
}
