// Generates the puzzle sounds, assets/sounds/solved.ogg and failed.ogg.
// Needs ffmpeg on the path.
//
//   dart run scripts/build_puzzle_sounds.dart
//
// Each is two struck notes: rising and bright for a solved puzzle, falling
// and dull for a wrong move.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const _rate = 44100;

/// One struck note: a tone with a few overtones, each dying away on its own.
class _Note {
  const _Note({
    required this.at,
    required this.hertz,
    required this.decay,
    required this.overtones,
    this.gain = 1,
  });

  /// When it starts and how fast it dies away, in seconds.
  final double at;
  final double decay;
  final double hertz;
  final double gain;

  /// Multiple of [hertz], loudness, and how much faster it dies.
  final List<(double, double, double)> overtones;

  double sample(double time) {
    final t = time - at;
    if (t < 0) return 0;
    // A few milliseconds of rise, so the note does not click.
    final attack = math.min(1, t / 0.004);
    var sum = 0.0;
    for (final (multiple, loudness, faster) in overtones) {
      sum +=
          loudness *
          math.exp(-t * faster / decay) *
          math.sin(2 * math.pi * hertz * multiple * t);
    }
    return gain * attack * sum;
  }
}

// A wooden bar: the fourth harmonic, short.
const _bar = [(1.0, 1.0, 1.0), (2.0, 0.12, 1.6), (4.0, 0.3, 3.0)];

// A muted one: low harmonics only, which phone speakers can still play.
const _muted = [(1.0, 1.0, 1.0), (2.0, 0.5, 1.5), (3.0, 0.2, 2.5)];

const _solved = [
  _Note(at: 0, hertz: 783.99, decay: 0.12, overtones: _bar, gain: 0.8),
  _Note(at: 0.1, hertz: 1046.5, decay: 0.16, overtones: _bar),
];

const _failed = [
  _Note(at: 0, hertz: 329.63, decay: 0.07, overtones: _muted, gain: 0.9),
  _Note(at: 0.11, hertz: 246.94, decay: 0.1, overtones: _muted),
];

void main() {
  _write('solved', _solved, seconds: 0.75, peak: 0.6);
  _write('failed', _failed, seconds: 0.55, peak: 0.6);
}

void _write(
  String name,
  List<_Note> notes, {
  required double seconds,
  required double peak,
}) {
  final count = (seconds * _rate).round();
  final samples = [
    for (var i = 0; i < count; i++)
      // Faded to silence over the last 50 ms.
      notes.fold(0.0, (sum, note) => sum + note.sample(i / _rate)) *
          math.min(1, (count - i) / (0.05 * _rate)),
  ];
  final loudest = samples.fold(0.0, (m, s) => math.max(m, s.abs()));
  final pcm = Int16List.fromList([
    for (final s in samples) (s / loudest * peak * 32767).round(),
  ]);
  final raw = File('${Directory.systemTemp.path}/$name.pcm')
    ..writeAsBytesSync(pcm.buffer.asUint8List());
  final result = Process.runSync('ffmpeg', [
    ...['-v', 'error', '-y', '-f', 's16le', '-ar', '$_rate', '-ac', '1'],
    ...['-i', raw.path, '-c:a', 'libvorbis', '-q:a', '4'],
    'assets/sounds/$name.ogg',
  ]);
  raw.deleteSync();
  if (result.exitCode != 0) {
    stderr.writeln(result.stderr);
    exit(1);
  }
}
