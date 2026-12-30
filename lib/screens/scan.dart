import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n.dart';
import '../ai.dart';
import '../imaging.dart';
import '../main.dart';
import '../models.dart';
import '../queue.dart';
import 'review.dart';

/// Camera → preview → OK → straight back to the camera. "Send" is always at the top right.
class ScanScreen extends StatefulWidget {
  const ScanScreen(this.queue, {super.key});
  final JobQueue queue;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  String? _error;
  bool _torch = false, _busy = false, _opening = false;
  int _n = 0;
  final List<File> _pages = [];
  File? _raw, _shot;
  Directory? _tmp;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _openCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera?.dispose();
    _tmp?.delete(recursive: true).ignore();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final c = _camera;
      setState(() => _camera = null);
      c?.dispose();
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      _openCamera();
    }
  }

  Future<void> _openCamera() async {
    if (_opening) return;
    _opening = true;
    try {
      _tmp ??= await (await getTemporaryDirectory()).createTemp('scan');
      final all = await availableCameras();
      if (all.isEmpty) throw AppError(tr('No camera found.'));
      final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? all.first;
      final c = CameraController(back, ResolutionPreset.max, enableAudio: false);
      await c.initialize();
      await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
      await c.setFlashMode(_torch ? FlashMode.torch : FlashMode.off);
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _camera = c;
        _error = null;
      });
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.code.contains('Denied')
            ? tr(
                'The app may not use the camera. Allow it in the Android settings under Apps → Digitize → Permissions.',
              )
            : tr('The camera does not start: {0}', [e.description]),
      );
    } on AppError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      _opening = false;
    }
  }

  Future<void> _take() async {
    if (_busy) return;
    if (_pages.length >= maxPages) {
      return showError(context, AppError(tr('{0} pages is the maximum. Please send them first.', [maxPages])));
    }
    setState(() => _busy = true);
    try {
      final x = await _camera!.takePicture();
      setState(() => _raw = File(x.path));
      final out = File(p.join(_tmp!.path, '${_n++}.jpg'));
      await processPhoto(x.path, out.path);
      if (mounted) setState(() => _shot = out);
    } catch (e) {
      _raw = null;
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _finishShot({required bool keep}) {
    _raw?.delete().ignore();
    setState(() {
      if (keep) _pages.add(_shot!);
      _raw = _shot = null;
    });
  }

  Future<void> _send() async {
    final sent = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ReviewScreen(widget.queue, images: _pages)),
    );
    if (!mounted) return;
    if (sent == true) {
      Navigator.pop(context);
    } else {
      setState(() {});
    }
  }

  Future<void> _leave() async {
    if (_raw != null) {
      if (!_busy) _finishShot(keep: false);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(_pages.length == 1 ? tr('Discard page?') : tr('Discard {0} pages?', [_pages.length])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep scanning'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Discard'))),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _pages.isEmpty && _raw == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: Theme(
        data: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff1f6f5c), brightness: Brightness.dark),
        ),
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            leading: IconButton(
              tooltip: tr('Close'),
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.maybePop(context),
            ),
            actions: [
              if (_raw == null)
                IconButton(
                  tooltip: tr('Light'),
                  icon: Icon(_torch ? Icons.flashlight_on : Icons.flashlight_off_outlined),
                  onPressed: () async {
                    setState(() => _torch = !_torch);
                    try {
                      await _camera?.setFlashMode(_torch ? FlashMode.torch : FlashMode.off);
                    } catch (_) {}
                  },
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: FilledButton(
                  onPressed: _pages.isEmpty || _raw != null ? null : _send,
                  child: Text(_pages.isEmpty ? tr('Send') : tr('Send ({0})', [_pages.length])),
                ),
              ),
            ],
          ),
          body: SafeArea(child: _raw == null ? _cameraView() : _preview()),
        ),
      ),
    );
  }

  Widget _cameraView() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
    final c = _camera;
    return Column(
      children: [
        Expanded(child: Center(child: c == null ? const CircularProgressIndicator() : CameraPreview(c))),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Semantics(
            button: true,
            label: tr('Take photo'),
            child: InkResponse(
              onTap: c == null || _busy ? null : _take,
              radius: 48,
              child: Container(
                width: 76,
                height: 76,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 4),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: _busy ? Colors.grey : Colors.white),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _preview() {
    return Column(
      children: [
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: InteractiveViewer(maxScale: 5, child: Image.file(_shot ?? _raw!, fit: BoxFit.contain)),
              ),
              if (_busy) const CircularProgressIndicator(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(60)),
                  onPressed: _busy ? null : () => _finishShot(keep: false),
                  child: Text(tr('Retake')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(60)),
                  onPressed: _busy || _shot == null ? null : () => _finishShot(keep: true),
                  child: const Text('OK'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
