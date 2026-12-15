import 'dart:async';
import 'dart:io';

import 'package:noir/noir.dart';

/// A driven app that records its own disposal in the file [arguments] names.
///
/// It never quits by itself, except after a generous limit so a regression
/// cannot leave it running for good.
void main(List<String> arguments) {
  Timer(const Duration(seconds: 30), () => exit(3));
  runTuiApp(_Probe(File(arguments.single)));
}

class _Probe extends StatefulWidget {
  const _Probe(this.marker);

  final File marker;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void dispose() {
    // Publish the marker only after its contents are ready to read.
    final temporaryMarker = File('${widget.marker.path}.tmp');
    temporaryMarker.writeAsStringSync('disposed');
    temporaryMarker.renameSync(widget.marker.path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('ORPHAN PROBE');
}
