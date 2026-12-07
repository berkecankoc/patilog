import 'dart:io';
import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:patilog/core/widgets/app_error_feedback.dart';
import 'package:patilog/core/widgets/app_feedback_area.dart';
import 'package:patilog/l10n/generated/app_localizations.dart';

/// Longest side of a cropped pet photo; avatars render far smaller.
const petPhotoMaxSide = 1024;

/// Whether [bytes] use a format the cropper can decode. The cropper never
/// finishes loading undecodable data (such as HEIC), so check first.
bool canCropPetPhoto(Uint8List bytes) =>
    img.findFormatForData(bytes) != img.ImageFormat.invalid;

/// Opens a full-screen square cropper with a circular guide. Returns the
/// cropped JPEG, or null when the user cancels.
Future<Uint8List?> showPetPhotoCropper(BuildContext context, Uint8List bytes) =>
    showDialog<Uint8List>(
      context: context,
      useSafeArea: false,
      builder: (_) => Dialog.fullscreen(child: PetPhotoCropper(image: bytes)),
    );

/// Writes a cropped photo to a uniquely named temporary file for the form
/// draft; saving the pet copies it into photo storage.
Future<String> writeCroppedPetPhoto(Uint8List bytes) async {
  final directory = await getTemporaryDirectory();
  final file = File(
    p.join(
      directory.path,
      'pet_crop_${DateTime.now().microsecondsSinceEpoch}.jpg',
    ),
  );
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

class PetPhotoCropper extends StatefulWidget {
  final Uint8List image;
  const PetPhotoCropper({super.key, required this.image});

  @override
  State<PetPhotoCropper> createState() => _PetPhotoCropperState();
}

class _PetPhotoCropperState extends State<PetPhotoCropper> {
  final _controller = CropController();
  var _status = CropStatus.nothing;
  var _failed = false;

  void _crop() {
    if (_status != CropStatus.ready) return;
    setState(() => _failed = false);
    _controller.crop();
  }

  void _cropped(CropResult result) {
    if (!mounted) return;
    switch (result) {
      case CropSuccess(:final croppedImage):
        Navigator.of(context).pop(croppedImage);
      case CropFailure():
        setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final ready = _status == CropStatus.ready;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: strings.cancel,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        title: Text(strings.cropPhoto),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppFeedbackArea(
            children: [
              if (_failed)
                AppErrorFeedback(
                  message: strings.photoCropFailed,
                  onRetry: _crop,
                ),
            ],
          ),
          Expanded(
            child: ColoredBox(
              color: Colors.black,
              child: Crop(
                image: widget.image,
                controller: _controller,
                onCropped: _cropped,
                onStatusChanged: (status) {
                  if (mounted) setState(() => _status = status);
                },
                withCircleUi: true,
                interactive: true,
                fixCropRect: true,
                // The photo scales to cover the viewport; the guide spans
                // most of its shorter side.
                initialRectBuilder: InitialRectBuilder.withBuilder((
                  viewport,
                  _,
                ) {
                  final side = viewport.shortestSide * 0.85;
                  return Rect.fromCenter(
                    center: viewport.center,
                    width: side,
                    height: side,
                  );
                }),
                // The guide is fixed, so resize handles would mislead.
                cornerDotBuilder: (_, _) => const SizedBox.shrink(),
                baseColor: Colors.black,
                maskColor: Colors.black54,
                imageCropper: const _PetPhotoImageCropper(),
                progressIndicator: Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: strings.cropPhoto,
                  ),
                ),
              ),
            ),
          ),
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(strings.cropPhotoHint, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: ready ? _crop : null,
                    child: Text(strings.usePhoto),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Crops to a downscaled JPEG; runs in the cropper's background isolate.
final class _PetPhotoImageCropper extends ImageCropper<img.Image> {
  const _PetPhotoImageCropper();

  @override
  RectCropper<img.Image> get rectCropper => _cropRect;

  @override
  CircleCropper<img.Image> get circleCropper =>
      defaultImageCropper.circleCropper;

  @override
  RectValidator<img.Image> get rectValidator => defaultRectValidator;
}

Uint8List _cropRect(
  img.Image original, {
  required Offset topLeft,
  required Size size,
  required ImageFormat? outputFormat,
}) {
  var cropped = img.copyCrop(
    original,
    x: topLeft.dx.toInt(),
    y: topLeft.dy.toInt(),
    width: size.width.toInt(),
    height: size.height.toInt(),
  );
  if (cropped.width > petPhotoMaxSide || cropped.height > petPhotoMaxSide) {
    cropped = img.copyResize(
      cropped,
      width: cropped.width >= cropped.height ? petPhotoMaxSide : null,
      height: cropped.height > cropped.width ? petPhotoMaxSide : null,
      interpolation: img.Interpolation.average,
    );
  }
  return img.encodeJpg(cropped, quality: 85);
}
